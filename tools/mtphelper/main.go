// mtphelper: a small command-line MTP client used by Phone Photo Backup's "Direct MTP" connection.
//
// It talks MTP to the phone over USB itself (through libusb), the way OpenMTP does, with no
// FUSE, GVFS or libmtp involved. It is built on the "mtp" package of go-mtpfs
// (github.com/hanwen/go-mtpfs, New BSD License, Copyright 2012 Google Inc.), the same engine
// OpenMTP's go-mtpx library is based on. Works on Linux and macOS.
//
// Usage:
//
//	mtphelper info                    phone name, then one line per storage area
//	mtphelper list <storage> <folder> every file below folder: size|unix mtime|folder/relative/path
//	                                  folder '' lists the whole phone except Android/ and hidden top-level folders
//	mtphelper dirs <storage>          folders two levels deep, for picking folders to back up
//	mtphelper pull <storage>          copy files; stdin lines: phonePath<TAB>localFile
//	                                  output per file: START|phonePath, then OK|phonePath|bytes or ERR|phonePath|message
//	mtphelper verify <storage>        compare phone files with local copies, byte for byte; stdin as for pull
//	                                  output per file: START|phonePath, then SAME|phonePath, DIFF|phonePath|why or ERR|phonePath|message
//	mtphelper check <storage>         does a JPEG on the phone look cut short? stdin lines: phonePath
//	                                  output per file: CUT|phonePath, FINE|phonePath or ERR|phonePath|message
//	                                  (reads only the first and last 64 KB; same test as FolderMerge)
//	mtphelper free <storage>          FREE|free bytes|capacity bytes
//	mtphelper push <storage>          copy files TO the phone; stdin lines: localFile<TAB>phonePath (folder/name on the phone)
//	                                  missing folders are created; nothing on the phone is ever replaced or deleted.
//	                                  output per file: START|phonePath, then
//	                                  OK|phonePath|bytes|unix mtime as the phone reports it, EXISTS|phonePath|bytes (already
//	                                  there, not touched) or ERR|phonePath|message
//	mtphelper rename <storage>        rename files on the phone; stdin lines: phonePath<TAB>newName (a name, not a path)
//	                                  output per file: OK|phonePath|newName, EXISTS|phonePath|newName (newName already
//	                                  taken, nothing renamed) or ERR|phonePath|message
//
// push sends each file under a hidden temporary name (".name.pbtmp") and renames it to its real name
// only after the phone reports the full size, so a drop-out never leaves a half-written photo under
// the real name. The phone is asked to keep the local file's modification date.
//
// Exit codes: 0 done (pull/verify/push/rename: see per-file lines), 1 error, 2 usage, 3 the phone stopped responding.
package main

import (
	"bufio"
	"bytes"
	"fmt"
	"io"
	"log"
	"os"
	"sort"
	"strings"
	"time"
	"unicode/utf16"

	"github.com/hanwen/go-mtpfs/mtp"
)

const rootParent = 0xFFFFFFFF // "objects at the root of a storage" in MTP

// current is the phone path being worked on, for the ERR line if the connection breaks with a panic.
var current string

// partialLocal is a local file pull is writing; removed if the connection breaks with a panic.
var partialLocal string

type entry struct {
	handle uint32
	name   string
	isDir  bool
	size   int64
	mtime  time.Time
}

type phone struct {
	dev      *mtp.Device
	android  bool
	name     string
	serial   string
	storages map[string]uint32
	order    []string
	cache    map[[2]uint32][]entry
	slowList bool // the phone refused GetObjPropList: list one object at a time
}

func fail(code int, format string, args ...any) {
	fmt.Fprintf(os.Stderr, format+"\n", args...)
	os.Exit(code)
}

func openPhone() *phone {
	dev, err := mtp.SelectDevice(os.Getenv("MTPHELPER_DEVICE"))
	if err != nil {
		fail(1, "no phone found over MTP: %v (is it unlocked and in 'File transfer' mode, and not in use by another program?)", err)
	}
	dev.Timeout = 10000
	if os.Getenv("MTPHELPER_DEBUG") != "" {
		dev.MTPDebug = true // log every MTP request (to stderr)
		log.SetFlags(log.Ltime | log.Lmicroseconds)
	}
	if err := dev.Configure(); err != nil {
		dev.Close()
		fail(1, "could not open an MTP session with the phone: %v", err)
	}
	p := &phone{dev: dev, storages: map[string]uint32{}, cache: map[[2]uint32][]entry{}}

	var di mtp.DeviceInfo
	if err := dev.GetDeviceInfo(&di); err == nil {
		p.android = strings.Contains(di.MTPExtension, "android.com")
		p.name = strings.TrimSpace(di.Manufacturer + " " + di.Model)
		p.serial = di.SerialNumber
	}

	var sids mtp.Uint32Array
	if err := dev.GetStorageIDs(&sids); err != nil {
		p.close()
		fail(3, "could not read the phone's storage list: %v", err)
	}
	for _, sid := range sids.Values {
		var si mtp.StorageInfo
		if err := dev.GetStorageInfo(sid, &si); err != nil || !si.IsHierarchical() {
			continue
		}
		p.storages[si.StorageDescription] = sid
		p.order = append(p.order, si.StorageDescription)
	}
	if len(p.order) == 0 {
		p.close()
		fail(1, "the phone shows no storage: unlock it and allow access to its files")
	}
	return p
}

func (p *phone) close() {
	p.dev.Close()
}

func (p *phone) storage(name string) uint32 {
	sid, ok := p.storages[name]
	if !ok {
		p.close()
		fail(1, "storage %q not found on the phone (it has: %s)", name, strings.Join(p.order, ", "))
	}
	return sid
}

// children lists the objects in one folder (cached for the rest of the run).
func (p *phone) children(sid, parent uint32) ([]entry, error) {
	key := [2]uint32{sid, parent}
	if e, ok := p.cache[key]; ok {
		return e, nil
	}
	if !p.slowList && os.Getenv("MTPHELPER_SLOWLIST") == "" {
		out, err := p.childrenFast(sid, parent)
		if err == nil {
			sort.Slice(out, func(i, j int) bool { return out[i].name < out[j].name })
			p.cache[key] = out
			return out, nil
		}
		if _, gone := err.(usbGone); gone {
			return nil, err
		}
		p.slowList = true // e.g. not supported by this phone: use the slow way from now on
	}
	var hs mtp.Uint32Array
	if err := p.dev.GetObjectHandles(sid, 0, parent, &hs); err != nil {
		return nil, err
	}
	var out []entry
	for _, h := range hs.Values {
		var oi mtp.ObjectInfo
		if err := p.dev.GetObjectInfo(h, &oi); err != nil {
			return nil, fmt.Errorf("reading details of object %d: %v", h, err)
		}
		if oi.Filename == "" {
			continue
		}
		size := int64(oi.CompressedSize)
		if oi.CompressedSize == 0xFFFFFFFF { // files over 4 GB report their real size separately
			var v mtp.Uint64Value
			if err := p.dev.GetObjectPropValue(h, mtp.OPC_ObjectSize, &v); err == nil {
				size = int64(v.Value)
			}
		}
		out = append(out, entry{h, oi.Filename, oi.ObjectFormat == mtp.OFC_Association, size, oi.ModificationDate})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].name < out[j].name })
	p.cache[key] = out
	return out, nil
}

// usbGone marks an error after which the phone is no longer there (no point trying another way).
type usbGone struct{ error }

// childrenFast lists one folder with a few GetObjPropList requests (MTP 0x9805, depth 1), one per
// detail (name, type, size, date), instead of one GetObjectInfo request per object. On the test phone that is
// about 2 s for 1,800 objects instead of about 22 s. (Asking for all details at once is no faster.)
func (p *phone) childrenFast(sid, parent uint32) ([]entry, error) {
	h := parent
	if parent == rootParent {
		h = 0 // "the root" for GetObjPropList
	}
	props := []uint16{mtp.OPC_ObjectFileName, mtp.OPC_ObjectFormat, mtp.OPC_ObjectSize, mtp.OPC_DateModified}
	if parent == rootParent {
		props = append(props, mtp.OPC_StorageID) // the root request covers every storage area
	}
	type obj struct {
		e       entry
		storage uint32
		has     map[uint16]bool
	}
	objs := map[uint32]*obj{}
	var order []uint32
	for _, prop := range props {
		var req, rep mtp.Container
		req.Code = mtp.OC_MTP_GetObjPropList
		req.Param = []uint32{h, 0, uint32(prop), 0, 1} // all formats, one property, depth 1
		var buf bytes.Buffer
		if err := p.dev.RunTransaction(&req, &rep, &buf, nil, 0); err != nil {
			if strings.Contains(err.Error(), "LIBUSB_ERROR_NO_DEVICE") || strings.Contains(err.Error(), "not open") {
				return nil, usbGone{err}
			}
			return nil, err
		}
		elems, err := decodePropList(buf.Bytes())
		if err != nil {
			return nil, err
		}
		for _, el := range elems {
			if el.handle == parent || el.code != prop {
				continue // the folder itself, or something we did not ask for
			}
			o := objs[el.handle]
			if o == nil {
				o = &obj{e: entry{handle: el.handle}, has: map[uint16]bool{}}
				objs[el.handle] = o
				order = append(order, el.handle)
			}
			o.has[prop] = true
			switch prop {
			case mtp.OPC_ObjectFileName:
				o.e.name = el.s
			case mtp.OPC_ObjectSize:
				o.e.size = int64(el.u)
			case mtp.OPC_ObjectFormat:
				o.e.isDir = uint16(el.u) == mtp.OFC_Association
			case mtp.OPC_DateModified:
				o.e.mtime = parseMTPTime(el.s)
			case mtp.OPC_StorageID:
				o.storage = uint32(el.u)
			}
		}
	}
	var out []entry
	for _, hd := range order {
		o := objs[hd]
		if parent == rootParent && o.has[mtp.OPC_StorageID] && o.storage != sid {
			continue
		}
		if !o.has[mtp.OPC_ObjectFileName] || !o.has[mtp.OPC_ObjectFormat] || !o.has[mtp.OPC_ObjectSize] || !o.has[mtp.OPC_DateModified] {
			// an incomplete answer for this object: ask for it on its own
			var oi mtp.ObjectInfo
			if err := p.dev.GetObjectInfo(hd, &oi); err != nil {
				return nil, fmt.Errorf("reading details of object %d: %v", hd, err)
			}
			if parent == rootParent && oi.StorageID != sid {
				continue
			}
			size := int64(oi.CompressedSize)
			if oi.CompressedSize == 0xFFFFFFFF {
				var v mtp.Uint64Value
				if err := p.dev.GetObjectPropValue(hd, mtp.OPC_ObjectSize, &v); err == nil {
					size = int64(v.Value)
				}
			}
			o.e = entry{hd, oi.Filename, oi.ObjectFormat == mtp.OFC_Association, size, oi.ModificationDate}
		}
		if o.e.name == "" {
			continue
		}
		out = append(out, o.e)
	}
	return out, nil
}

type propElem struct {
	handle uint32
	code   uint16
	u      uint64
	s      string
}

type byteReader struct {
	b   []byte
	err error
}

func (r *byteReader) take(n int) []byte {
	if r.err != nil || n < 0 || len(r.b) < n {
		if r.err == nil {
			r.err = fmt.Errorf("GetObjPropList answer ends early")
		}
		return make([]byte, max(n, 0))
	}
	v := r.b[:n]
	r.b = r.b[n:]
	return v
}

func (r *byteReader) uint(n int) uint64 {
	var v uint64
	for i, c := range r.take(n) {
		if i < 8 {
			v |= uint64(c) << (8 * i)
		}
	}
	return v
}

// decodePropList reads an MTP ObjectPropList dataset: a count, then handle, property, type and value.
func decodePropList(b []byte) ([]propElem, error) {
	r := &byteReader{b: b}
	n := int(r.uint(4))
	scalar := func(dt uint16) int {
		switch dt {
		case 1, 2:
			return 1
		case 3, 4:
			return 2
		case 5, 6:
			return 4
		case 7, 8:
			return 8
		case 9, 10:
			return 16
		}
		return 0
	}
	out := make([]propElem, 0, n)
	for i := 0; i < n && r.err == nil; i++ {
		e := propElem{handle: uint32(r.uint(4)), code: uint16(r.uint(2))}
		dt := uint16(r.uint(2))
		switch {
		case dt == 0xFFFF:
			chars := int(r.uint(1))
			raw := r.take(chars * 2)
			u := make([]uint16, 0, chars)
			for k := 0; k+1 < len(raw); k += 2 {
				c := uint16(raw[k]) | uint16(raw[k+1])<<8
				if c == 0 {
					break
				}
				u = append(u, c)
			}
			e.s = string(utf16.Decode(u))
		case scalar(dt) > 0:
			e.u = r.uint(scalar(dt))
		case dt&0x4000 != 0 && scalar(dt&^0x4000) > 0:
			r.take(int(r.uint(4)) * scalar(dt&^0x4000))
		default:
			return nil, fmt.Errorf("GetObjPropList: unknown data type 0x%04x", dt)
		}
		out = append(out, e)
	}
	return out, r.err
}

// parseMTPTime reads an MTP date such as 20241128T195219 (or with tenths, a zone or trailing dots),
// as the library does: the phone's own clock time, which is this computer's local time.
func parseMTPTime(s string) time.Time {
	s = strings.TrimRight(s, ".Z")
	if len(s) < 15 {
		return time.Time{}
	}
	t, err := time.ParseInLocation("20060102T150405", s[:15], time.Local)
	if err != nil {
		return time.Time{}
	}
	return t
}

// resolve finds the object for a "/"-separated path inside a storage.
func (p *phone) resolve(sid uint32, path string) (entry, bool, error) {
	cur := entry{handle: rootParent, isDir: true}
	for _, part := range strings.Split(strings.Trim(path, "/"), "/") {
		if part == "" {
			continue
		}
		kids, err := p.children(sid, cur.handle)
		if err != nil {
			return entry{}, false, err
		}
		found := false
		for _, k := range kids {
			if k.name == part {
				cur, found = k, true
				break
			}
		}
		if !found {
			return entry{}, false, nil
		}
	}
	return cur, true, nil
}

func unixTime(t time.Time) int64 {
	if t.IsZero() || t.Year() < 1971 {
		return 0
	}
	return t.Unix()
}

func cmdInfo() {
	p := openPhone()
	defer p.close()
	fmt.Printf("DEVICE|%s|%s\n", p.name, p.serial)
	for _, s := range p.order {
		fmt.Printf("STORAGE|%s\n", s)
	}
}

func cmdList(storage, folder string) {
	p := openPhone()
	defer p.close()
	sid := p.storage(storage)
	folder = strings.Trim(folder, "/")
	top, ok, err := p.resolve(sid, folder)
	if err != nil {
		p.close()
		fail(3, "listing %s: %v", folder, err)
	}
	if !ok || !top.isDir {
		fmt.Println("NO_SUCH_FOLDER")
		return
	}
	out := bufio.NewWriter(os.Stdout)
	defer out.Flush()
	var walk func(handle uint32, rel string) error
	walk = func(handle uint32, rel string) error {
		kids, err := p.children(sid, handle)
		if err != nil {
			return err
		}
		for _, k := range kids {
			if folder == "" && rel == "" && (k.name == "Android" || strings.HasPrefix(k.name, ".")) {
				continue // whole-phone listing: skip app data and hidden folders at the top
			}
			path := rel + "/" + k.name
			if rel == "" {
				path = k.name
			}
			if k.isDir {
				if err := walk(k.handle, path); err != nil {
					return err
				}
				continue
			}
			fmt.Fprintf(out, "%d|%d|%s\n", k.size, unixTime(k.mtime), path)
		}
		return nil
	}
	if err := walk(top.handle, folder); err != nil {
		out.Flush()
		p.close()
		fail(3, "listing %s: %v", folder, err)
	}
}

func cmdDirs(storage string) {
	p := openPhone()
	defer p.close()
	sid := p.storage(storage)
	kids, err := p.children(sid, rootParent)
	if err != nil {
		p.close()
		fail(3, "reading folders: %v", err)
	}
	for _, k := range kids {
		if !k.isDir || strings.HasPrefix(k.name, ".") {
			continue
		}
		fmt.Println(k.name)
		subs, err := p.children(sid, k.handle)
		if err != nil {
			continue
		}
		for _, s := range subs {
			if s.isDir && !strings.HasPrefix(s.name, ".") {
				fmt.Println(k.name + "/" + s.name)
			}
		}
	}
}

// cmdBrowse lists what is directly inside one folder (” = the top level), for the folder window:
// d|0|0|name for a folder, f|size|unix mtime|name for a file. Hidden entries, and Android/ (app data)
// at the top, are left out.
func cmdBrowse(storage, folder string) {
	p := openPhone()
	defer p.close()
	sid := p.storage(storage)
	folder = strings.Trim(folder, "/")
	top, ok, err := p.resolve(sid, folder)
	var kids []entry
	if err == nil && ok && top.isDir {
		kids, err = p.children(sid, top.handle)
	}
	if err != nil {
		p.close()
		fail(3, "reading %q: %v", folder, err)
	}
	if !ok || !top.isDir {
		fmt.Println("NO_SUCH_FOLDER")
		return
	}
	out := bufio.NewWriter(os.Stdout)
	defer out.Flush()
	for _, k := range kids {
		if strings.HasPrefix(k.name, ".") || (folder == "" && k.name == "Android") {
			continue
		}
		if k.isDir {
			fmt.Fprintf(out, "d|0|0|%s\n", k.name)
		} else {
			fmt.Fprintf(out, "f|%d|%d|%s\n", k.size, unixTime(k.mtime), k.name)
		}
	}
}

// fetch streams one phone file into w.
func (p *phone) fetch(e entry, w io.Writer) error {
	if p.android {
		// Android's 64-bit partial reads: works for files of any size, in 8 MB pieces.
		const chunk = 8 << 20
		for off := int64(0); off < e.size; off += chunk {
			n := e.size - off
			if n > chunk {
				n = chunk
			}
			if err := p.dev.AndroidGetPartialObject64(e.handle, w, off, uint32(n)); err != nil {
				return err
			}
		}
		return nil
	}
	return p.dev.GetObject(e.handle, w)
}

// comparer is a Writer that checks everything written to it against a local file.
type comparer struct {
	f        *os.File
	buf      []byte
	offset   int64
	firstBad int64
}

func (c *comparer) Write(b []byte) (int, error) {
	if c.firstBad < 0 {
		if cap(c.buf) < len(b) {
			c.buf = make([]byte, len(b))
		}
		got := c.buf[:len(b)]
		n, _ := io.ReadFull(c.f, got)
		if n != len(b) || !bytes.Equal(got, b) {
			k := 0
			for k < n && got[k] == b[k] {
				k++
			}
			c.firstBad = c.offset + int64(k) + 1 // counted from 1, like cmp
		}
	}
	c.offset += int64(len(b))
	return len(b), nil // keep reading to the end so the MTP session stays in step
}

func (p *phone) compare(e entry, local string) (string, error) {
	f, err := os.Open(local)
	if err != nil {
		return "backup copy missing or unreadable", nil
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil {
		return "", err
	}
	if st.Size() != e.size {
		return fmt.Sprintf("size differs: backup %d bytes, phone %d bytes", st.Size(), e.size), nil
	}
	c := &comparer{f: f, firstBad: -1}
	if err := p.fetch(e, c); err != nil {
		return "", err
	}
	if c.offset != e.size {
		return "", fmt.Errorf("read %d bytes from the phone, expected %d", c.offset, e.size)
	}
	if c.firstBad >= 0 {
		return fmt.Sprintf("contents differ from byte %d", c.firstBad), nil
	}
	return "", nil
}

func (p *phone) download(e entry, local string) error {
	f, err := os.Create(local)
	if err != nil {
		return err
	}
	err = p.fetch(e, f)
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	if err != nil {
		return err
	}
	st, err := os.Stat(local)
	if err != nil {
		return err
	}
	if st.Size() != e.size {
		return fmt.Errorf("copied %d bytes, expected %d", st.Size(), e.size)
	}
	if t := unixTime(e.mtime); t > 0 {
		mt := time.Unix(t, 0)
		_ = os.Chtimes(local, mt, mt)
	}
	return nil
}

func cmdPull(storage string) {
	p := openPhone()
	defer p.close()
	sid := p.storage(storage)
	in := bufio.NewScanner(os.Stdin)
	in.Buffer(make([]byte, 1<<20), 1<<20)
	failuresInARow := 0
	for in.Scan() {
		line := in.Text()
		tab := strings.IndexByte(line, '\t')
		if tab < 0 {
			continue
		}
		phonePath, local := line[:tab], line[tab+1:]
		current = phonePath
		e, ok, err := p.resolve(sid, phonePath)
		if err == nil && ok && !e.isDir {
			fmt.Printf("START|%s\n", phonePath)
		}
		switch {
		case err != nil:
		case !ok || e.isDir:
			err = fmt.Errorf("not found on the phone")
		default:
			partialLocal = local
			err = p.download(e, local)
			partialLocal = ""
		}
		if err != nil {
			os.Remove(local)
			fmt.Printf("ERR|%s|%v\n", phonePath, err)
			failuresInARow++
			if failuresInARow >= 5 {
				p.close()
				fail(3, "the phone stopped responding: %v", err)
			}
			continue
		}
		failuresInARow = 0
		fmt.Printf("OK|%s|%d\n", phonePath, e.size)
	}
}

func cmdVerify(storage string) {
	p := openPhone()
	defer p.close()
	sid := p.storage(storage)
	in := bufio.NewScanner(os.Stdin)
	in.Buffer(make([]byte, 1<<20), 1<<20)
	failuresInARow := 0
	for in.Scan() {
		line := in.Text()
		tab := strings.IndexByte(line, '\t')
		if tab < 0 {
			continue
		}
		phonePath, local := line[:tab], line[tab+1:]
		current = phonePath
		e, ok, err := p.resolve(sid, phonePath)
		why := ""
		switch {
		case err != nil:
		case !ok || e.isDir:
			err = fmt.Errorf("not found on the phone")
		default:
			fmt.Printf("START|%s\n", phonePath)
			why, err = p.compare(e, local)
		}
		if err != nil {
			fmt.Printf("ERR|%s|%v\n", phonePath, err)
			failuresInARow++
			if failuresInARow >= 5 {
				p.close()
				fail(3, "the phone stopped responding: %v", err)
			}
			continue
		}
		failuresInARow = 0
		if why != "" {
			fmt.Printf("DIFF|%s|%s\n", phonePath, why)
		} else {
			fmt.Printf("SAME|%s\n", phonePath)
		}
	}
}

// readRange reads n bytes at offset off of a phone file.
func (p *phone) readRange(e entry, off, n int64) ([]byte, error) {
	var buf bytes.Buffer
	if n <= 0 {
		return nil, nil
	}
	if p.android {
		err := p.dev.AndroidGetPartialObject64(e.handle, &buf, off, uint32(n))
		return buf.Bytes(), err
	}
	if off+n > 0xFFFFFFFF {
		return nil, fmt.Errorf("file too large for a partial read on this phone")
	}
	err := p.dev.GetPartialObject(e.handle, &buf, uint32(off), uint32(n))
	return buf.Bytes(), err
}

// looksCutShort is FolderMerge's test: a complete JPEG has its end marker (FF D9) in its last 64 KB,
// unless the phone added data after it (Samsung ends with "SEFT"; motion photos append a video, and say
// so with a MotionPhoto / MicroVideo marker near the start).
func looksCutShort(head, tail []byte) bool {
	if bytes.Contains(tail, []byte{0xFF, 0xD9}) || bytes.HasSuffix(tail, []byte("SEFT")) {
		return false
	}
	if bytes.Contains(head, []byte("MotionPhoto")) || bytes.Contains(head, []byte("MicroVideo")) {
		return false // can't tell
	}
	return true
}

func cmdCheck(storage string) {
	p := openPhone()
	defer p.close()
	sid := p.storage(storage)
	in := bufio.NewScanner(os.Stdin)
	in.Buffer(make([]byte, 1<<20), 1<<20)
	failuresInARow := 0
	for in.Scan() {
		phonePath := strings.Trim(in.Text(), "/")
		if phonePath == "" {
			continue
		}
		current = phonePath
		e, ok, err := p.resolve(sid, phonePath)
		cut := false
		switch {
		case err != nil:
		case !ok || e.isDir:
			err = fmt.Errorf("not found on the phone")
		default:
			const window = 64 << 10
			n := int64(window)
			if e.size < n {
				n = e.size
			}
			var head, tail []byte
			if tail, err = p.readRange(e, e.size-n, n); err == nil {
				if !bytes.Contains(tail, []byte{0xFF, 0xD9}) && !bytes.HasSuffix(tail, []byte("SEFT")) {
					head, err = p.readRange(e, 0, n)
				}
			}
			if err == nil {
				cut = looksCutShort(head, tail)
			}
		}
		if err != nil {
			fmt.Printf("ERR|%s|%v\n", phonePath, err)
			failuresInARow++
			if failuresInARow >= 5 {
				p.close()
				fail(3, "the phone stopped responding: %v", err)
			}
			continue
		}
		failuresInARow = 0
		if cut {
			fmt.Printf("CUT|%s\n", phonePath)
		} else {
			fmt.Printf("FINE|%s\n", phonePath)
		}
	}
}

func cmdFree(storage string) {
	p := openPhone()
	defer p.close()
	sid := p.storage(storage)
	var si mtp.StorageInfo
	if err := p.dev.GetStorageInfo(sid, &si); err != nil {
		p.close()
		fail(3, "reading free space: %v", err)
	}
	fmt.Printf("FREE|%d|%d\n", si.FreeSpaceInBytes, si.MaxCapability)
}

// forget drops the cached listing of one folder, after something in it changed.
func (p *phone) forget(sid, parent uint32) {
	delete(p.cache, [2]uint32{sid, parent})
}

// find looks for a name in one folder.
func (p *phone) find(sid, parent uint32, name string) (entry, bool, error) {
	kids, err := p.children(sid, parent)
	if err != nil {
		return entry{}, false, err
	}
	for _, k := range kids {
		if k.name == name {
			return k, true, nil
		}
	}
	return entry{}, false, nil
}

// ensureFolder returns the handle of a "/"-separated folder path, creating missing folders.
func (p *phone) ensureFolder(sid uint32, path string) (uint32, error) {
	cur := uint32(rootParent)
	for _, part := range strings.Split(strings.Trim(path, "/"), "/") {
		if part == "" {
			continue
		}
		e, ok, err := p.find(sid, cur, part)
		if err != nil {
			return 0, err
		}
		if ok {
			if !e.isDir {
				return 0, fmt.Errorf("%q on the phone is a file, not a folder", part)
			}
			cur = e.handle
			continue
		}
		info := mtp.ObjectInfo{
			StorageID:        sid,
			ObjectFormat:     mtp.OFC_Association,
			ParentObject:     cur,
			AssociationType:  1, // generic folder
			Filename:         part,
			ModificationDate: time.Now(),
		}
		_, _, h, err := p.dev.SendObjectInfo(sid, cur, &info)
		if err != nil {
			return 0, fmt.Errorf("creating folder %q: %v", part, err)
		}
		p.forget(sid, cur)
		cur = h
	}
	return cur, nil
}

// objectFormat picks the MTP format code for a file name; the phone works out the rest itself.
func objectFormat(name string) uint16 {
	ext := strings.ToLower(name)
	if i := strings.LastIndexByte(ext, '.'); i >= 0 {
		ext = ext[i+1:]
	} else {
		ext = ""
	}
	switch ext {
	case "jpg", "jpeg":
		return mtp.OFC_EXIF_JPEG
	case "png":
		return 0x380B
	case "gif":
		return 0x3807
	case "mp4", "3gp", "mov":
		return 0xB982 // MP4 container
	}
	return mtp.OFC_Undefined
}

// rename renames one phone object; the caller has checked the new name is free.
func (p *phone) rename(sid, parent, handle uint32, newName string) error {
	v := mtp.StringValue{Value: newName}
	if err := p.dev.SetObjectPropValue(handle, mtp.OPC_ObjectFileName, &v); err != nil {
		return err
	}
	p.forget(sid, parent)
	return nil
}

// upload sends one local file to the phone as folder/name, through a hidden temporary name.
func (p *phone) upload(sid uint32, local, phonePath string) (entry, error) {
	f, err := os.Open(local)
	if err != nil {
		return entry{}, err
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil {
		return entry{}, err
	}
	if !st.Mode().IsRegular() {
		return entry{}, fmt.Errorf("%s is not a regular file", local)
	}
	phonePath = strings.Trim(phonePath, "/")
	folder, name := "", phonePath
	if i := strings.LastIndexByte(phonePath, '/'); i >= 0 {
		folder, name = phonePath[:i], phonePath[i+1:]
	}
	parent, err := p.ensureFolder(sid, folder)
	if err != nil {
		return entry{}, err
	}
	tmp := "." + name + ".pbtmp"
	if old, ok, err := p.find(sid, parent, tmp); err != nil {
		return entry{}, err
	} else if ok && !old.isDir {
		// our own leftover from an earlier run that dropped out: it was never given the real name
		_ = p.dev.DeleteObject(old.handle)
		p.forget(sid, parent)
	}

	size := st.Size()
	info := mtp.ObjectInfo{
		StorageID:        sid,
		ObjectFormat:     objectFormat(name),
		ParentObject:     parent,
		Filename:         tmp,
		CompressedSize:   uint32(size),
		ModificationDate: st.ModTime().Local(), // the phone reads it as local time
	}
	if size >= 0xFFFFFFFF {
		info.CompressedSize = 0xFFFFFFFF
	}
	_, _, h, err := p.dev.SendObjectInfo(sid, parent, &info)
	if err != nil {
		return entry{}, fmt.Errorf("the phone refused the file: %v", err)
	}
	p.forget(sid, parent)
	cleanup := func() { _ = p.dev.DeleteObject(h); p.forget(sid, parent) }
	if err := p.dev.SendObject(f, size); err != nil {
		cleanup()
		return entry{}, err
	}

	// check what the phone now holds before giving it the real name
	var oi mtp.ObjectInfo
	if err := p.dev.GetObjectInfo(h, &oi); err != nil {
		cleanup()
		return entry{}, fmt.Errorf("checking the copy: %v", err)
	}
	got := int64(oi.CompressedSize)
	if oi.CompressedSize == 0xFFFFFFFF {
		var v mtp.Uint64Value
		if err := p.dev.GetObjectPropValue(h, mtp.OPC_ObjectSize, &v); err == nil {
			got = int64(v.Value)
		}
	}
	if got != size {
		cleanup()
		return entry{}, fmt.Errorf("the phone holds %d bytes, expected %d", got, size)
	}
	if _, ok, err := p.find(sid, parent, name); err != nil || ok {
		cleanup()
		if err == nil {
			err = fmt.Errorf("%s appeared on the phone while copying; nothing replaced", name)
		}
		return entry{}, err
	}
	if err := p.rename(sid, parent, h, name); err != nil {
		cleanup()
		return entry{}, fmt.Errorf("giving the copy its real name: %v", err)
	}
	return entry{h, name, false, got, oi.ModificationDate}, nil
}

func cmdPush(storage string) {
	p := openPhone()
	defer p.close()
	sid := p.storage(storage)
	in := bufio.NewScanner(os.Stdin)
	in.Buffer(make([]byte, 1<<20), 1<<20)
	failuresInARow := 0
	for in.Scan() {
		line := in.Text()
		tab := strings.IndexByte(line, '\t')
		if tab < 0 {
			continue
		}
		local, phonePath := line[:tab], strings.Trim(line[tab+1:], "/")
		current = phonePath
		if phonePath == "" {
			fmt.Printf("ERR|%s|no phone path given\n", local)
			continue
		}
		fmt.Printf("START|%s\n", phonePath)
		e, ok, err := p.resolve(sid, phonePath)
		if err == nil && ok {
			fmt.Printf("EXISTS|%s|%d\n", phonePath, e.size)
			failuresInARow = 0
			continue
		}
		if err == nil {
			e, err = p.upload(sid, local, phonePath)
		}
		if err != nil {
			fmt.Printf("ERR|%s|%v\n", phonePath, err)
			failuresInARow++
			if failuresInARow >= 5 {
				p.close()
				fail(3, "the phone stopped responding: %v", err)
			}
			continue
		}
		failuresInARow = 0
		fmt.Printf("OK|%s|%d|%d\n", phonePath, e.size, unixTime(e.mtime))
	}
}

func cmdRename(storage string) {
	p := openPhone()
	defer p.close()
	sid := p.storage(storage)
	in := bufio.NewScanner(os.Stdin)
	in.Buffer(make([]byte, 1<<20), 1<<20)
	for in.Scan() {
		line := in.Text()
		tab := strings.IndexByte(line, '\t')
		if tab < 0 {
			continue
		}
		phonePath, newName := strings.Trim(line[:tab], "/"), line[tab+1:]
		current = phonePath
		if newName == "" || strings.ContainsRune(newName, '/') {
			fmt.Printf("ERR|%s|the new name must be a plain file name\n", phonePath)
			continue
		}
		folder := ""
		if i := strings.LastIndexByte(phonePath, '/'); i >= 0 {
			folder = phonePath[:i]
		}
		dir, okDir, err := p.resolve(sid, folder)
		var e entry
		ok := false
		if err == nil && okDir {
			e, ok, err = p.resolve(sid, phonePath)
		}
		switch {
		case err != nil:
		case !okDir || !ok || e.isDir:
			err = fmt.Errorf("not found on the phone")
		}
		if err == nil {
			if _, taken, ferr := p.find(sid, dir.handle, newName); ferr != nil {
				err = ferr
			} else if taken {
				fmt.Printf("EXISTS|%s|%s\n", phonePath, newName)
				continue
			} else {
				err = p.rename(sid, dir.handle, e.handle, newName)
			}
		}
		if err != nil {
			fmt.Printf("ERR|%s|%v\n", phonePath, err)
			continue
		}
		fmt.Printf("OK|%s|%s\n", phonePath, newName)
	}
}

// cmdMove moves files to another folder on the same storage, using the phone's own MTP MoveObject: the
// file is not copied or deleted, and keeps its date. stdin lines: phonePath<TAB>destFolder (created if
// missing). Output: OK|phonePath|newPath, EXISTS|phonePath|newPath (the name is taken there: not moved),
// or ERR|phonePath|message.
func cmdMove(storage string) {
	p := openPhone()
	defer p.close()
	sid := p.storage(storage)
	in := bufio.NewScanner(os.Stdin)
	in.Buffer(make([]byte, 1<<20), 1<<20)
	for in.Scan() {
		line := in.Text()
		tab := strings.IndexByte(line, '\t')
		if tab < 0 {
			continue
		}
		phonePath, dest := strings.Trim(line[:tab], "/"), strings.Trim(line[tab+1:], "/")
		current = phonePath
		name, folder := phonePath, ""
		if i := strings.LastIndexByte(phonePath, '/'); i >= 0 {
			folder, name = phonePath[:i], phonePath[i+1:]
		}
		newPath := name
		if dest != "" {
			newPath = dest + "/" + name
		}
		e, ok, err := p.resolve(sid, phonePath)
		if err == nil && (!ok || e.isDir) {
			err = fmt.Errorf("not found on the phone")
		}
		var from entry
		if err == nil {
			from, _, err = p.resolve(sid, folder)
		}
		var to uint32
		if err == nil {
			to, err = p.ensureFolder(sid, dest)
		}
		if err == nil {
			if _, taken, ferr := p.find(sid, to, name); ferr != nil {
				err = ferr
			} else if taken {
				fmt.Printf("EXISTS|%s|%s\n", phonePath, newPath)
				continue
			}
		}
		if err == nil {
			var req, rep mtp.Container
			req.Code = mtp.OC_MoveObject
			req.Param = []uint32{e.handle, sid, to}
			err = p.dev.RunTransaction(&req, &rep, nil, nil, 0)
			p.forget(sid, from.handle)
			p.forget(sid, to)
		}
		if err == nil {
			// check it really is in the new folder, with the same size
			if moved, ok2, ferr := p.find(sid, to, name); ferr != nil {
				err = ferr
			} else if !ok2 || moved.size != e.size {
				err = fmt.Errorf("the phone accepted the move, but the file is not in %q with its size", dest)
			}
		}
		if err != nil {
			fmt.Printf("ERR|%s|%v\n", phonePath, err)
			continue
		}
		fmt.Printf("OK|%s|%s\n", phonePath, newPath)
	}
}

func main() {
	args := os.Args[1:]
	if len(args) == 0 {
		fail(2, "usage: mtphelper info | list <storage> <folder> | dirs <storage> | browse <storage> <folder> | pull <storage> | verify <storage> | check <storage> | free <storage> | push <storage> | rename <storage> | move <storage>")
	}
	// The MTP library can panic instead of returning an error when the phone is unplugged mid-call
	// (e.g. "makeslice: len out of range"). Report that as a lost phone, the same as other drop-outs:
	// an ERR line for the file in hand, then exit code 3.
	defer func() {
		if r := recover(); r != nil {
			if current != "" {
				fmt.Printf("ERR|%s|the connection to the phone was lost (%v)\n", current, r)
			}
			if partialLocal != "" {
				os.Remove(partialLocal)
			}
			os.Stdout.Sync()
			fail(3, "the phone stopped responding: the connection was lost (%v)", r)
		}
	}()
	switch {
	case args[0] == "info" && len(args) == 1:
		cmdInfo()
	case args[0] == "list" && len(args) == 3:
		cmdList(args[1], args[2])
	case args[0] == "browse" && len(args) == 3:
		cmdBrowse(args[1], args[2])
	case args[0] == "dirs" && len(args) == 2:
		cmdDirs(args[1])
	case args[0] == "pull" && len(args) == 2:
		cmdPull(args[1])
	case args[0] == "verify" && len(args) == 2:
		cmdVerify(args[1])
	case args[0] == "check" && len(args) == 2:
		cmdCheck(args[1])
	case args[0] == "free" && len(args) == 2:
		cmdFree(args[1])
	case args[0] == "push" && len(args) == 2:
		cmdPush(args[1])
	case args[0] == "rename" && len(args) == 2:
		cmdRename(args[1])
	case args[0] == "move" && len(args) == 2:
		cmdMove(args[1])
	default:
		fail(2, "usage: mtphelper info | list <storage> <folder> | dirs <storage> | browse <storage> <folder> | pull <storage> | verify <storage> | check <storage> | free <storage> | push <storage> | rename <storage> | move <storage>")
	}
}
