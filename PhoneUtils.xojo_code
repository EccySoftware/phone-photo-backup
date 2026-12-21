#tag Module
Protected Module PhoneUtils
	#tag Method, Flags = &h0
		Sub EnsureFolder(f As FolderItem)
		  If f = Nil Or f.Exists Then Return
		  EnsureFolder(f.Parent)
		  f.CreateFolder
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Function FindPhoneStorages() As FolderItem()
		  // Returns every storage area (e.g. "Internal shared storage") of every mounted MTP device.
		  // Listed with "ls" under a time limit: a hung MTP connection must not freeze the window.
		  Var result() As FolderItem
		  Var gv As FolderItem = GvfsRoot
		  If gv = Nil Then Return result
		  Var root As String = gv.NativePath
		  While root.Length > 1 And root.EndsWith("/")
		    root = root.Left(root.Length - 1)
		  Wend
		  For Each host As String In ListNames(root)
		    If Not host.BeginsWith("mtp:") Then Continue
		    For Each storage As String In ListNames(root + "/" + host)
		      result.Add(New FolderItem(root + "/" + host + "/" + storage, FolderItem.PathModes.Native))
		    Next
		  Next
		  Return result
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function ListNames(dirPath As String) As String()
		  // Names in a folder, via "ls" with a 10 second limit; empty if unreadable or too slow.
		  Var names() As String
		  Var sh As New Shell
		  sh.Execute(TimeLimit(10) + "ls -1 -- " + ShellQuote(dirPath))
		  If sh.ExitCode <> 0 Then Return names
		  For Each n As String In sh.Result.DefineEncoding(Encodings.UTF8).ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		    If n <> "" Then names.Add(n)
		  Next
		  Return names
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function TimeLimit(seconds As Integer) As String
		  // Prefix that stops a command after the given time (Linux "timeout"; exit code 124 when it fires).
		  #If TargetLinux Then
		    Return "timeout " + seconds.ToString + " "
		  #Else
		    Return ""
		  #EndIf
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GoMtpfsPath() As String
		  // go-mtpfs program: a copy next to this app first (tools/build.sh puts one there), then the usual places.
		  Var candidates() As String
		  Try
		    candidates.Add(App.ExecutableFile.Parent.NativePath + "/go-mtpfs")
		  Catch err As RuntimeException
		  End Try
		  Var home As FolderItem = SpecialFolder.UserHome
		  If home <> Nil Then candidates.Add(home.NativePath + "/go/bin/go-mtpfs")
		  candidates.Add("/usr/local/bin/go-mtpfs")
		  candidates.Add("/usr/bin/go-mtpfs")
		  For Each c As String In candidates
		    c = c.ReplaceAll("//", "/")
		    Var f As New FolderItem(c, FolderItem.PathModes.Native)
		    If f.Exists Then Return c
		  Next
		  Var sh As New Shell
		  sh.Execute("command -v go-mtpfs")
		  Return sh.Result.Trim
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GoMtpfsMountPoint() As String
		  // Our own mount folder, next to GVFS's: /run/user/<uid>/phonephotobackup-phone
		  Var gv As FolderItem = GvfsRoot
		  Var base As String = gv.NativePath
		  While base.Length > 1 And base.EndsWith("/")
		    base = base.Left(base.Length - 1)
		  Wend
		  Return base.Left(base.Length - 5) + "/phonephotobackup-phone"
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function MountGoMtpfs() As String
		  // Mounts the phone with go-mtpfs (direct USB MTP, like OpenMTP). Returns "" when the phone's
		  // storage is readable, otherwise a message saying what went wrong.
		  Var exe As String = GoMtpfsPath
		  If exe = "" Then Return "go-mtpfs is not installed. Click 'Setup Help...' for the steps."
		  Var mp As String = GoMtpfsMountPoint
		  Var sh As New Shell
		  
		  // Already mounted and answering? Then there is nothing to do.
		  sh.Execute("mountpoint -q " + ShellQuote(mp) + " && [ -n ""$(" + TimeLimit(10) + "ls -A " + ShellQuote(mp) + ")"" ]")
		  If sh.ExitCode = 0 Then Return ""
		  
		  // Clear a dead mount, then let go of the phone in GVFS so go-mtpfs can open it.
		  UnmountGoMtpfs
		  sh.Execute(TimeLimit(15) + "gio mount -li")
		  For Each line As String In sh.Result.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		    Var p As Integer = line.IndexOf("mtp://")
		    If p >= 0 Then
		      Var sh2 As New Shell
		      sh2.Execute(TimeLimit(15) + "gio mount -u " + ShellQuote(line.Middle(p).Trim))
		    End If
		  Next
		  
		  Var logPath As String = mp + ".log"
		  // setsid -f: go-mtpfs runs fully detached, so this shell (and its output pipe) ends at once
		  sh.Execute("mkdir -p " + ShellQuote(mp) + "; setsid -f " + ShellQuote(exe) + " -android=true " + ShellQuote(mp) + _
		  " > " + ShellQuote(logPath) + " 2>&1 < /dev/null")
		  
		  // Wait up to 30 seconds for the phone's storage to appear.
		  sh.Execute("for i in $(seq 1 30); do [ -n ""$(" + TimeLimit(5) + "ls -A " + ShellQuote(mp) + " 2>/dev/null)"" ] && exit 0; " + _
		  "pgrep -f " + ShellQuote("go-mtpfs -android=true " + mp) + " >/dev/null || exit 2; sleep 1; done; exit 1")
		  If sh.ExitCode = 0 Then Return ""
		  
		  Var why As New Shell
		  why.Execute("tail -5 " + ShellQuote(logPath))
		  Var detail As String = why.Result.Trim.ReplaceLineEndings(" ")
		  If sh.ExitCode = 1 Then UnmountGoMtpfs
		  If detail = "" Then detail = "no storage appeared. Is the phone unlocked and set to 'File transfer'?"
		  Return "go-mtpfs could not open the phone: " + detail
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub UnmountGoMtpfs()
		  Var mp As String = GoMtpfsMountPoint
		  Var sh As New Shell
		  sh.Execute("mountpoint -q " + ShellQuote(mp) + " && (fusermount3 -u -z " + ShellQuote(mp) + " 2>/dev/null || fusermount -u -z " + ShellQuote(mp) + " 2>/dev/null); " + _
		  "pkill -f " + ShellQuote("go-mtpfs -android=true " + mp) + " 2>/dev/null; true")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Function FindGoMtpfsStorages() As FolderItem()
		  // Storage areas of a phone mounted with go-mtpfs (top-level folders of our mount point).
		  Var result() As FolderItem
		  Var mp As String = GoMtpfsMountPoint
		  For Each storage As String In ListNames(mp)
		    result.Add(New FolderItem(mp + "/" + storage, FolderItem.PathModes.Native))
		  Next
		  Return result
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function MtpHelperPath() As String
		  // mtphelper (Direct MTP): next to this program first; on macOS also next to the .app bundle.
		  Var candidates() As String
		  Try
		    Var exeDir As FolderItem = App.ExecutableFile.Parent
		    candidates.Add(exeDir.NativePath + "/mtphelper")
		    #If TargetMacOS Then
		      // .../PhonePhotoBackup.app/Contents/MacOS -> folder holding the .app
		      candidates.Add(exeDir.Parent.Parent.Parent.NativePath + "/mtphelper")
		    #EndIf
		  Catch err As RuntimeException
		  End Try
		  candidates.Add("/usr/local/bin/mtphelper")
		  #If TargetMacOS Then
		    candidates.Add("/opt/local/bin/mtphelper") // MacPorts
		    candidates.Add("/opt/homebrew/bin/mtphelper")
		  #EndIf
		  For Each c As String In candidates
		    c = c.ReplaceAll("//", "/")
		    Var f As New FolderItem(c, FolderItem.PathModes.Native)
		    If f.Exists Then Return c
		  Next
		  Return ""
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub ReleasePhoneFromDesktop()
		  // Linux: only one program can hold the phone's MTP connection. Unmount our go-mtpfs mount and
		  // GVFS's MTP mounts so Direct MTP (or go-mtpfs) can open the phone.
		  #If TargetLinux Then
		    UnmountGoMtpfs
		    Var sh As New Shell
		    sh.Execute(TimeLimit(15) + "gio mount -li")
		    For Each line As String In sh.Result.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		      Var p As Integer = line.IndexOf("mtp://")
		      If p >= 0 Then
		        Var sh2 As New Shell
		        sh2.Execute(TimeLimit(15) + "gio mount -u " + ShellQuote(line.Middle(p).Trim))
		      End If
		    Next
		  #EndIf
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Function DirectPhoneInfo(ByRef phoneName As String, ByRef problem As String) As String()
		  // Asks the phone (through mtphelper) for its name and storage areas.
		  Var storages() As String
		  phoneName = ""
		  problem = ""
		  Var exe As String = MtpHelperPath
		  If exe = "" Then
		    problem = "mtphelper was not found next to this program. Click 'Setup Help...'."
		    Return storages
		  End If
		  Var sh As New Shell
		  sh.Execute(TimeLimit(30) + ShellQuote(exe) + " info 2>&1")
		  For Each line As String In sh.Result.DefineEncoding(Encodings.UTF8).ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		    If line.BeginsWith("DEVICE|") Then
		      phoneName = line.NthField("|", 2)
		    ElseIf line.BeginsWith("STORAGE|") Then
		      storages.Add(line.Middle(8))
		    End If
		  Next
		  If storages.Count = 0 Then
		    problem = sh.Result.DefineEncoding(Encodings.UTF8).Trim
		    If sh.ExitCode = 124 Then problem = "The phone did not answer within 30 seconds."
		    If problem = "" Then problem = "No phone found over Direct MTP."
		  End If
		  Return storages
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function FormatBytes(bytes As Double) As String
		  If bytes < 1024 Then Return Format(bytes, "0") + " B"
		  If bytes < 1048576 Then Return Format(bytes / 1024, "0.0") + " KB"
		  If bytes < 1073741824 Then Return Format(bytes / 1048576, "0.0") + " MB"
		  Return Format(bytes / 1073741824, "0.00") + " GB"
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function GvfsRoot() As FolderItem
		  // GVFS exposes MTP devices as ordinary folders under /run/user/<uid>/gvfs
		  Var sh As New Shell
		  sh.Execute("id -u")
		  Var uid As String = sh.Result.Trim
		  If uid = "" Then uid = "1000"
		  Return New FolderItem("/run/user/" + uid + "/gvfs", FolderItem.PathModes.Native)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function SettingsFolder() As FolderItem
		  // Settings and logs. A settings folder from before the program was renamed is renamed to match.
		  Var f As FolderItem = SpecialFolder.ApplicationData.Child("PhonePhotoBackup")
		  Var old As FolderItem = SpecialFolder.ApplicationData.Child("Pixel" + "PhotoBackup")
		  If Not f.Exists And old <> Nil And old.Exists Then
		    Try
		      old.Name = "PhonePhotoBackup"
		    Catch err As IOException
		      Return old // could not be renamed: keep using it
		    End Try
		    f = SpecialFolder.ApplicationData.Child("PhonePhotoBackup")
		  End If
		  Return f
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function MatchesPattern(name As String, pattern As String) As Boolean
		  // True if a file name fits a pattern where "*" stands for anything (Notes_*.db).
		  Var parts() As String = pattern.Split("*")
		  If parts.Count = 1 Then Return name.Compare(pattern, ComparisonOptions.CaseSensitive) = 0
		  If name.Length < pattern.Length - (parts.Count - 1) Then Return False
		  Var first As String = parts(0)
		  Var last As String = parts(parts.LastIndex)
		  If name.Left(first.Length).Compare(first, ComparisonOptions.CaseSensitive) <> 0 Then Return False
		  If name.Right(last.Length).Compare(last, ComparisonOptions.CaseSensitive) <> 0 Then Return False
		  Var middle As String = name.Middle(first.Length, name.Length - first.Length - last.Length)
		  For i As Integer = 1 To parts.LastIndex - 1
		    Var at As Integer = middle.IndexOf(parts(i))
		    If at < 0 Then Return False
		    middle = middle.Middle(at + parts(i).Length)
		  Next
		  Return True
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function IsMediaFile(fileName As String) As Boolean
		  If fileName.IndexOf(".") < 0 Then Return False
		  Var ext As String = fileName.NthField(".", fileName.CountFields(".")).Lowercase
		  // Kept in code: a comma inside a constant's value in the project file ends the value
		  Const kMedia = ",jpg,jpeg,png,heic,heif,webp,avif,dng,raw,gif,bmp,mp4,mov,m4v,3gp,mkv,webm,avi,mts,"
		  Return kMedia.IndexOf("," + ext + ",") >= 0
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function JoinPath(base As FolderItem, rel As String) As FolderItem
		  // Builds a FolderItem from a base folder and a "/"-separated relative path (the target need not exist).
		  Var p As String = base.NativePath
		  While p.Length > 1 And p.EndsWith("/")
		    p = p.Left(p.Length - 1)
		  Wend
		  Return New FolderItem(p + "/" + rel, FolderItem.PathModes.Native)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub MountPhones()
		  // Ask GVFS to mount any MTP device that is plugged in but not mounted yet.
		  Var sh As New Shell
		  sh.Execute(TimeLimit(15) + "gio mount -li")
		  Var uris() As String
		  For Each line As String In sh.Result.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		    Var p As Integer = line.IndexOf("mtp://")
		    If p >= 0 Then
		      Var uri As String = line.Middle(p).Trim
		      If uris.IndexOf(uri) < 0 Then uris.Add(uri)
		    End If
		  Next
		  For Each uri As String In uris
		    MountUri(uri)
		  Next
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub MountUri(uri As String)
		  If uri = "" Then Return
		  Var sh As New Shell
		  sh.Execute(TimeLimit(30) + "gio mount " + ShellQuote(uri))
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Function MountUriFor(storagePath As String) As String
		  // /run/user/1000/gvfs/mtp:host=Maker_Model_XYZ/Internal shared storage  ->  mtp://Maker_Model_XYZ/
		  Var p As Integer = storagePath.IndexOf("mtp:host=")
		  If p < 0 Then Return ""
		  Var rest As String = storagePath.Middle(p + 9)
		  Return "mtp://" + rest.NthField("/", 1) + "/"
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function PhoneDisplayName(storage As FolderItem) As String
		  // "mtp:host=Maker_Model_4A1B2C" + "Internal shared storage"  ->  "Maker Model 4A1B2C  ›  Internal shared storage"
		  If storage = Nil Then Return ""
		  Var hostName As String = ""
		  If storage.Parent <> Nil Then hostName = storage.Parent.Name
		  hostName = hostName.Replace("mtp:host=", "").ReplaceAll("_", " ")
		  hostName = DecodeURLComponent(hostName)
		  Return hostName + "  ›  " + storage.Name
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function ShellQuote(s As String) As String
		  Return "'" + s.ReplaceAll("'", "'\''") + "'"
		End Function
	#tag EndMethod


	#tag Method, Flags = &h0
		Function AdbExePath() As String
		  // Full path of the adb program, or "" if it is not installed.
		  // Apps started from the macOS Finder don't see MacPorts' or Homebrew's PATH, so check the usual places first.
		  Var candidates() As String = Array("/usr/local/bin/adb", "/usr/bin/adb")
		  #If TargetMacOS Then
		    candidates.AddAt(0, "/opt/homebrew/bin/adb")
		    candidates.AddAt(0, "/opt/local/bin/adb") // MacPorts
		  #EndIf
		  Var home As FolderItem = SpecialFolder.UserHome
		  If home <> Nil Then
		    #If TargetMacOS Then
		      candidates.Add(home.NativePath + "/Library/Android/sdk/platform-tools/adb")
		    #EndIf
		    candidates.Add(home.NativePath + "/Android/Sdk/platform-tools/adb")
		  End If
		  For Each c As String In candidates
		    Var f As New FolderItem(c, FolderItem.PathModes.Native)
		    If f.Exists Then Return c
		  Next
		  Var sh As New Shell
		  sh.Execute("command -v adb")
		  Return sh.Result.Trim
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function ListAdbDevices(adbPath As String) As String()
		  // One entry per attached device: "serial|state|model"  (state: device, unauthorized, offline ...)
		  Var result() As String
		  If adbPath = "" Then Return result
		  Var sh As New Shell
		  sh.Execute(TimeLimit(15) + ShellQuote(adbPath) + " devices -l")
		  For Each line As String In sh.Result.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		    line = line.Trim
		    If line = "" Or line.BeginsWith("List of devices") Or line.BeginsWith("*") Then Continue
		    Var words() As String = line.Split(" ")
		    Var serial As String = words(0)
		    Var state As String = ""
		    Var model As String = ""
		    For i As Integer = 1 To words.LastIndex
		      If words(i) = "" Then Continue
		      If state = "" Then
		        state = words(i)
		      ElseIf words(i).BeginsWith("model:") Then
		        model = words(i).Middle(6).ReplaceAll("_", " ")
		      End If
		    Next
		    result.Add(serial + "|" + state + "|" + model)
		  Next
		  Return result
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub ForceReleasePhone()
		  // Stronger than ReleasePhoneFromDesktop, used when the phone will not connect: unmount every GVFS
		  // MTP mount (gio mount -s mtp), stop GVFS's MTP backend (GVFS restarts it by itself when needed),
		  // then give the USB connection a moment to be freed before the caller tries again.
		  #If TargetLinux Then
		    ReleasePhoneFromDesktop
		    Var sh As New Shell
		    sh.Execute(TimeLimit(15) + "gio mount -s mtp; pkill -x gvfsd-mtp; sleep 2; true")
		  #EndIf
		End Sub
	#tag EndMethod


	#tag Property, Flags = &h0
		ReleaseFromDesktop As Boolean = True
	#tag EndProperty


End Module
#tag EndModule
