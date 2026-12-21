#tag Class
Protected Class BackupJob
Inherits Thread
	#tag Event
		Sub Run()
		  mCancel = False
		  mPhoneLost = False
		  mScanErrors = 0
		  mFilesScanned = 0
		  mZoneFixed = 0
		  mSeen = New Dictionary
		  mPlanRel.ResizeTo(-1)
		  mPlanRemote.ResizeTo(-1)
		  mPlanSize.ResizeTo(-1)
		  mPlanTime.ResizeTo(-1)
		  mPlanReason.ResizeTo(-1)
		  mVerifyRel.ResizeTo(-1)
		  mVerifyRemote.ResizeTo(-1)
		  mVerifySize.ResizeTo(-1)
		  mVerifying = False
		  mRunStamp = DateTime.Now.SQLDateTime.ReplaceAll(":", "-").ReplaceAll(" ", "_")
		  
		  Try
		    DoBackup
		  Catch err As RuntimeException
		    If err IsA EndException Or err IsA ThreadEndException Then Raise err
		    Log("ERROR: " + err.Message + " (error " + err.ErrorNumber.ToString + ")")
		    Try
		      If Not DryRun And mManifest <> Nil Then SaveManifest
		    Catch err2 As IOException
		    End Try
		  End Try
		  
		  Post("progress", 0)
		  Post("done", "")
		End Sub
	#tag EndEvent


	#tag Method, Flags = &h0
		Sub Cancel()
		  mCancel = True
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub DoBackup()
		  If CompareOnly Then
		    DoCompare
		    Return
		  End If
		  If BackupRoot = Nil Or Not BackupRoot.Exists Or Not BackupRoot.IsFolder Then
		    Log("The backup folder does not exist.")
		    Return
		  End If
		  
		  If UseDirect Then
		    Log("Connection: Direct MTP (OpenMTP-style), storage '" + DirectStorage + "'")
		    #If TargetLinux Then
		      If ReleaseFromDesktop Then ReleasePhoneFromDesktop // only one program can hold the phone's MTP connection
		    #EndIf
		    If Not WaitForPhone Then
		      Log("The phone is not available over Direct MTP. Unlock it and choose 'File transfer' in its USB notification.")
		      Return
		    End If
		  ElseIf UseAdb Then
		    Log("Connection: ADB (USB debugging), device " + AdbSerial)
		    If Not WaitForPhone Then
		      Log("The phone is not available over ADB. See 'ADB Setup Help'.")
		      Return
		    End If
		  Else
		    If PhoneRoot = Nil Then
		      Log("No phone selected.")
		      Return
		    End If
		    mPhonePath = PhoneRoot.NativePath
		    While mPhonePath.Length > 1 And mPhonePath.EndsWith("/")
		      mPhonePath = mPhonePath.Left(mPhonePath.Length - 1)
		    Wend
		    mMountUri = MountUriFor(mPhonePath)
		    If UseGoMtpfs Then
		      Log("Connection: go-mtpfs (direct USB MTP), " + mPhonePath)
		    Else
		      Log("Connection: MTP (File transfer), " + mPhonePath)
		    End If
		    If Not WaitForPhone Then
		      Log("The phone storage is not available. Unlock the phone and choose 'File transfer' in its USB notification.")
		      Return
		    End If
		  End If
		  
		  If VerifyOnly Then
		    Log("VERIFY MODE: backed-up files are read back from the phone and compared. Nothing is copied or deleted.")
		  ElseIf DryRun Then
		    Log("PREVIEW MODE: nothing will be copied or deleted.")
		  End If
		  mManifest = LoadManifest
		  Log("Backup index: " + mManifest.KeyCount.ToString + " file(s) already backed up.")
		  
		  // ---------- 1. Scan the phone ----------
		  Post("progress", -1)
		  Var okFolders As New Dictionary
		  For Each folderName As String In SourceFolders
		    If mCancel Or mPhoneLost Then Exit
		    Status("Scanning " + folderName + " ...")
		    Var before As Integer = mSeen.KeyCount
		    Var errorsBefore As Integer = mScanErrors
		    Var exists As Boolean
		    exists = ScanPhoneFolder(folderName)
		    If Not exists Then
		      Log("Skipping '" + folderName + "': folder not found on the phone.")
		      Continue
		    End If
		    Var found As Integer = mSeen.KeyCount - before
		    Log("Scanned '" + folderName + "': " + found.ToString + " file(s).")
		    If found > 0 And mScanErrors = errorsBefore Then
		      okFolders.Value(folderName) = True
		    ElseIf found = 0 Then
		      Log("  Note: '" + folderName + "' looked empty, so nothing in its backup will be deleted. (Is the phone unlocked?)")
		    End If
		  Next
		  
		  // Single files on the list: copied whatever their type. They are never in okFolders, so the
		  // deletion step leaves their backup copies alone (older dated copies are kept).
		  Var filesMissing As Integer
		  For Each item As String In SourceFiles
		    If mCancel Or mPhoneLost Then Exit
		    Var n As Integer = item.CountFields("/")
		    If n < 2 Then Continue
		    Var fileName As String = item.NthField("/", n)
		    Var folder As String = item.Left(item.Length - fileName.Length - 1)
		    Status("Looking for " + item + " ...")
		    mMatched = 0
		    Var errorsBefore As Integer = mScanErrors
		    Call ScanPhoneFolder(folder, fileName)
		    If mCancel Or mPhoneLost Then Exit
		    If mMatched > 0 Then
		      Log("Single file '" + item + "': " + mMatched.ToString + " found" + If(IsMediaFile(fileName), ".", " (not a photo or video; copied because it is on your list)."))
		    ElseIf mScanErrors = errorsBefore Then
		      filesMissing = filesMissing + 1
		      Log("NOT FOUND on the phone: single file '" + item + "'. It may have been renamed, moved or deleted.")
		    End If
		  Next
		  
		  If mCancel Then
		    Log("Cancelled.")
		    Return
		  End If
		  If mPhoneLost Then
		    Log("The phone disconnected during the scan and could not be reconnected. Nothing was copied or deleted.")
		    Return
		  End If
		  
		  If mZoneFixed > 0 Then
		    If VerifyOnly Then
		      Log(mZoneFixed.ToString + " file(s) have a backup date out by whole hours (a time-zone difference from older versions); the next backup corrects them.")
		    ElseIf DryRun Then
		      Log(mZoneFixed.ToString + " file(s) already backed up have a date out by whole hours (from older versions): a backup would correct their dates without copying them.")
		    Else
		      Log("Corrected the date of " + mZoneFixed.ToString + " file(s) already backed up (out by whole hours, from older versions). They were not copied again.")
		    End If
		  End If
		  
		  If VerifyOnly Then
		    DoVerify
		    Return
		  End If
		  
		  // ---------- 2. Copy new / changed files ----------
		  Var totalBytes As Int64 = 0
		  For Each s As Int64 In mPlanSize
		    totalBytes = totalBytes + s
		  Next
		  Log(mPlanRel.Count.ToString + " new or changed file(s) to copy (" + FormatBytes(totalBytes) + ").")
		  Status("Found " + mFilesScanned.ToString + " file(s) on the phone; " + mPlanRel.Count.ToString + " to copy (" + FormatBytes(totalBytes) + ").")
		  
		  // Make sure the copies will fit: running a disk out of space can upset the whole computer.
		  Var freeBytes As Int64 = FreeSpace(BackupRoot)
		  If freeBytes >= 0 Then
		    Log("Free space in the backup folder: " + FormatBytes(freeBytes) + ".")
		    If totalBytes > freeBytes - kSpareBytes Then
		      Var msg As String = "Not enough free space: " + FormatBytes(totalBytes) + " is needed, but only " + FormatBytes(freeBytes) + _
		      " is free (keeping " + FormatBytes(kSpareBytes) + " spare). Choose a backup folder on a bigger drive, or fewer phone folders."
		      Log(msg)
		      Status(msg)
		      If Not DryRun Then Return
		    End If
		  End If
		  
		  mBytesTotal = totalBytes
		  mBytesDone = 0
		  Var copied, failed As Integer
		  If UseDirect And Not DryRun And mPlanRel.Count > 0 Then
		    // Direct MTP: one helper run copies everything, so the phone's folders are read only once
		    failed = DirectCopyAll
		    copied = mDirectCopied
		  End If
		  For i As Integer = 0 To mPlanRel.LastIndex
		    If UseDirect And Not DryRun Then Exit
		    If mCancel Or mPhoneLost Then Exit
		    Var rel As String = mPlanRel(i)
		    If DryRun Then
		      Log("Would copy (" + mPlanReason(i) + "): " + rel)
		      Continue
		    End If
		    Status("Copying " + Str(i + 1) + " of " + mPlanRel.Count.ToString + ": " + rel)
		    Var dest As FolderItem = JoinPath(BackupRoot, rel)
		    If CopyWithRetry(i, dest) Then
		      SetModTime(dest, mPlanTime(i))
		      mManifest.Value(KeyFor(rel)) = mPlanSize(i).ToString + Chr(9) + mPlanTime(i).ToString
		      copied = copied + 1
		      Log("Copied (" + mPlanReason(i) + "): " + rel)
		      If copied Mod 20 = 0 Then SaveManifest // so a drop-out never loses much progress
		    Else
		      failed = failed + 1
		    End If
		  Next
		  
		  If Not DryRun Then SaveManifest
		  
		  If mCancel Then
		    Log("Cancelled after copying " + copied.ToString + " file(s). Run again to continue where it stopped.")
		    Return
		  End If
		  If mPhoneLost Then
		    Log("The phone connection was lost after " + copied.ToString + " file(s). Reconnect and run again; finished files will not be copied twice.")
		    Return
		  End If
		  
		  // ---------- 3. Mirror deletions ----------
		  Var removed As Integer
		  If MirrorDeletes Then
		    If mScanErrors > 0 Or failed > 0 Then
		      Log("Deletion step skipped because there were read errors. Nothing was removed from the backup.")
		    Else
		      Var gone() As String
		      For Each entry As DictionaryEntry In mManifest
		        Var key As String = entry.Key
		        If mSeen.HasKey(key) Then Continue
		        Var rel As String = RelFromKey(key)
		        Var owner As String = OwningFolder(rel)
		        If owner = "" Or Not okFolders.HasKey(owner) Then Continue
		        // Files filtered out by "photos and videos only" were not looked for, so never treat them as deleted.
		        If MediaOnly And Not IsMediaFile(rel.NthField("/", rel.CountFields("/"))) Then Continue
		        gone.Add(rel)
		      Next
		      If gone.Count > 0 Then Log(gone.Count.ToString + " file(s) are no longer on the phone.")
		      For Each rel As String In gone
		        If mCancel Then Exit
		        If RemoveFromBackup(rel) Then removed = removed + 1
		      Next
		      If Not DryRun Then SaveManifest
		    End If
		  End If
		  
		  Var summary As String = "Finished. Copied " + copied.ToString + ", failed " + failed.ToString
		  If MirrorDeletes Then summary = summary + ", removed " + removed.ToString
		  If filesMissing > 0 Then summary = summary + ", " + filesMissing.ToString + " single file(s) on your list NOT FOUND on the phone"
		  If DryRun Then summary = "Preview finished. " + mPlanRel.Count.ToString + " file(s) would be copied."
		  Log(summary)
		  Status(summary)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function ScanPhoneFolder(folderName As String, onlyFile As String = "") As Boolean
		  // Lists every file under one phone folder with its size and modification time, using a single
		  // shell command: "find" over the GVFS mount for MTP, or "find | stat" on the phone for ADB.
		  // Returns False if the folder does not exist on the phone.
		  // onlyFile: just the files of that name (or pattern) directly in the folder, whatever their type.
		  Var depth As String = If(onlyFile = "", "", " -maxdepth 1")
		  Var baseDir As String
		  Var cmd As String
		  If UseDirect Then
		    baseDir = folderName
		    cmd = TimeLimit(1800) + ShellQuote(HelperExe) + " list " + ShellQuote(DirectStorage) + " " + ShellQuote(folderName)
		  ElseIf UseAdb Then
		    baseDir = kAdbRoot + "/" + folderName
		    Var remoteCmd As String = "if [ -d " + ShellQuote(baseDir) + " ]; then find " + ShellQuote(baseDir) + _
		    depth + " -type f -exec stat -c '%s|%Y|%n' {} + ; else echo NO_SUCH_FOLDER; fi"
		    cmd = TimeLimit(1800) + AdbCmd + " shell " + ShellQuote(remoteCmd)
		  Else
		    baseDir = mPhonePath + "/" + folderName
		    cmd = "if [ -d " + ShellQuote(baseDir) + " ]; then " + TimeLimit(1800) + "find " + ShellQuote(baseDir) + _
		    depth + " -type f -printf '%s|%T@|%p\n'; else echo NO_SUCH_FOLDER; fi"
		  End If
		  
		  Var output As String
		  Var code As Integer
		  For attempt As Integer = 1 To 3
		    code = RunCmd(cmd, output)
		    If mCancel Then Return True
		    If code = 0 Or output.IndexOf("|") >= 0 Or output.IndexOf("NO_SUCH_FOLDER") >= 0 Then Exit
		    Log("Problem listing '" + folderName + "' (exit code " + code.ToString + If(code = 124, ", timed out", "") + "): " + output.Trim.Left(300))
		    If attempt = 3 Or Not WaitForPhone Then
		      mScanErrors = mScanErrors + 1
		      Return True
		    End If
		  Next
		  
		  If output.IndexOf("NO_SUCH_FOLDER") >= 0 Then Return False
		  If code <> 0 Then
		    // Some entries could not be read; copy what we can but never mirror deletions.
		    mScanErrors = mScanErrors + 1
		    Log("Some items in '" + folderName + "' could not be read (exit code " + code.ToString + ").")
		  End If
		  
		  Var prefix As String = baseDir + "/"
		  Var listed, skipPrefix, skipHidden, skipType As Integer
		  Var firstLine As String
		  For Each line As String In output.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		    If line.IndexOf("|") > 0 Then
		      listed = listed + 1
		      If firstLine = "" Then firstLine = line
		    End If
		    If mCancel Then Return True
		    Var p1 As Integer = line.IndexOf("|")
		    If p1 < 1 Then Continue
		    Var p2 As Integer = line.IndexOf(p1 + 1, "|")
		    If p2 < 0 Then Continue
		    Var fullPath As String = line.Middle(p2 + 1)
		    If fullPath.Left(prefix.Length).Compare(prefix, ComparisonOptions.CaseSensitive) <> 0 Then
		      skipPrefix = skipPrefix + 1
		      Continue
		    End If
		    Var inner As String = fullPath.Middle(prefix.Length)
		    
		    // Skip hidden files and anything inside hidden folders (.thumbnails, .trashed-*, .pending-*)
		    Var hidden As Boolean = False
		    For Each part As String In inner.Split("/")
		      If part.BeginsWith(".") Then
		        hidden = True
		        Exit
		      End If
		    Next
		    If hidden Then
		      skipHidden = skipHidden + 1
		      Continue
		    End If
		    If onlyFile <> "" Then
		      If inner.IndexOf("/") >= 0 Or Not MatchesPattern(inner, onlyFile) Then Continue
		      mMatched = mMatched + 1
		    ElseIf MediaOnly And Not IsMediaFile(inner.NthField("/", inner.CountFields("/"))) Then
		      skipType = skipType + 1
		      Continue
		    End If
		    
		    Var size As Int64 = line.Left(p1).ToInt64
		    Var secs As Int64 = line.Middle(p1 + 1, p2 - p1 - 1).NthField(".", 1).ToInt64
		    ConsiderFile(folderName + "/" + inner, size, secs, fullPath)
		  Next
		  If DebugListing Or listed = 0 Then
		    Log("  [debug] '" + folderName + "': " + output.Bytes.ToString + " bytes, exit " + code.ToString + ", lines " + listed.ToString + _
		    ", skipped: path " + skipPrefix.ToString + ", hidden " + skipHidden.ToString + ", type " + skipType.ToString)
		    Log("  [debug] prefix = [" + prefix + "]")
		    Log("  [debug] first  = [" + firstLine.Left(300) + "]")
		    If listed = 0 Then Log("  [debug] output = [" + output.Trim.Left(300) + "]")
		  End If
		  Return True
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ConsiderFile(rel As String, size As Int64, secs As Int64, phonePath As String)
		  // Decide whether one phone file needs copying, using the backup index.
		  Var key As String = KeyFor(rel)
		  If mSeen.HasKey(key) Then Return // already counted (e.g. the same folder listed twice)
		  mSeen.Value(key) = True
		  mFilesScanned = mFilesScanned + 1
		  If mFilesScanned Mod 100 = 0 Then Status("Scanning ... " + mFilesScanned.ToString + " files found")
		  
		  Var dest As FolderItem = JoinPath(BackupRoot, rel)
		  Var reason As String = ""
		  If mManifest.HasKey(key) Then
		    Var parts() As String = mManifest.Value(key).StringValue.Split(Chr(9))
		    Var oldSize As Int64 = parts(0).ToInt64
		    Var oldSecs As Int64 = 0
		    If parts.Count > 1 Then oldSecs = parts(1).ToInt64
		    If Not dest.Exists Then
		      reason = "missing from backup"
		    ElseIf oldSize = size And dest.Length = size And IsZoneShift(secs - oldSecs) Then
		      // The same file with its time read in another time zone: before 1.1.4, Direct MTP and
		      // go-mtpfs read the phone's clock time as UTC. Correct the index and the backup's date.
		      mZoneFixed = mZoneFixed + 1
		      If Not VerifyOnly Then
		        mManifest.Value(key) = size.ToString + Chr(9) + secs.ToString
		        If Not DryRun Then SetModTime(dest, secs)
		      End If
		    ElseIf oldSize <> size Or Abs(oldSecs - secs) > 2 Then
		      reason = "changed"
		    End If
		  Else
		    If dest.Exists And dest.Length = size Then
		      // Already there from an earlier copy (or another tool): adopt it into the index.
		      mManifest.Value(key) = size.ToString + Chr(9) + secs.ToString
		    Else
		      reason = "new"
		    End If
		  End If
		  
		  If VerifyOnly And reason <> "" Then
		    If reason = "new" And dest.Exists Then
		      Log("DIFFERENT SIZE: " + rel + "  (backup " + dest.Length.ToString + " bytes, phone " + size.ToString + " bytes)")
		    Else
		      Log("NOT IN BACKUP: " + rel + " (" + reason + ")")
		    End If
		  End If
		  If reason = "" And VerifyOnly Then
		    mVerifyRel.Add(rel)
		    mVerifyRemote.Add(phonePath)
		    mVerifySize.Add(size)
		  End If
		  If reason <> "" Then
		    mPlanRel.Add(rel)
		    mPlanRemote.Add(phonePath)
		    mPlanSize.Add(size)
		    mPlanTime.Add(secs)
		    mPlanReason.Add(reason)
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function CopyWithRetry(i As Integer, dest As FolderItem) As Boolean
		  Var rel As String = mPlanRel(i)
		  Var startBytes As Int64 = mBytesDone
		  For attempt As Integer = 1 To 3
		    If mCancel Then Return False
		    Try
		      If CopyFromPhone(mPlanRemote(i), dest, mPlanSize(i)) Then Return True
		      If mCancel Then Return False
		      Log("Copy failed for " + rel + " (attempt " + attempt.ToString + ")")
		    Catch err As RuntimeException
		      If err IsA EndException Or err IsA ThreadEndException Then Raise err
		      Log("Copy problem with " + rel + " (attempt " + attempt.ToString + "): " + err.Message)
		    End Try
		    mBytesDone = startBytes
		    If Not WaitForPhone Then Return False
		  Next
		  Log("FAILED: " + rel)
		  Return False
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function CopyFromPhone(phonePath As String, dest As FolderItem, expectedSize As Int64) As Boolean
		  // Copy into "<name>.partial" (keeping the date), check the size, then rename, so a drop-out
		  // never leaves a half file under the real name.
		  // ADB: "adb pull -a".  MTP: "cp" from the GVFS mount.
		  EnsureFolder(dest.Parent)
		  Var tmp As New FolderItem(dest.NativePath + ".partial", FolderItem.PathModes.Native)
		  If tmp.Exists Then tmp.Remove
		  
		  mWatchFile = tmp
		  mWatchBase = mBytesDone
		  Var output As String
		  // Allow at least 1 MB per second plus two minutes; a stalled connection then fails and is retried.
		  Var limit As String = TimeLimit(120 + CType(expectedSize \ 1048576, Integer))
		  Var cmd As String
		  If UseDirect Then
		    Var listFile As FolderItem = SpecialFolder.Temporary.Child("phonephotobackup-pull-" + Format(System.Microseconds, "0") + ".txt")
		    WriteTextFile(listFile, phonePath + Chr(9) + tmp.NativePath + EndOfLine.UNIX)
		    cmd = limit + ShellQuote(HelperExe) + " pull " + ShellQuote(DirectStorage) + " < " + ShellQuote(listFile.NativePath)
		  ElseIf UseAdb Then
		    cmd = limit + AdbCmd + " pull -a " + ShellQuote(phonePath) + " " + ShellQuote(tmp.NativePath)
		  Else
		    cmd = limit + "cp --preserve=timestamps -- " + ShellQuote(phonePath) + " " + ShellQuote(tmp.NativePath)
		  End If
		  Var code As Integer = RunCmd(cmd, output)
		  mWatchFile = Nil
		  
		  If mCancel Then
		    If tmp.Exists Then tmp.Remove
		    Return False
		  End If
		  If code <> 0 Or Not tmp.Exists Or tmp.Length <> expectedSize Then
		    If code = 124 Then Log("  The copy stalled and was stopped (timed out).")
		    If output.Trim <> "" Then Log("  " + output.Trim.Left(300))
		    If tmp.Exists Then tmp.Remove
		    Return False
		  End If
		  
		  mBytesDone = mWatchBase + expectedSize
		  PostProgress(mBytesDone)
		  If dest.Exists Then dest.Remove
		  tmp.Name = dest.Name
		  Return True
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function RunCmd(cmd As String, ByRef output As String) As Integer
		  // Runs a shell command without freezing the window, reporting copy progress and honouring Stop.
		  // Output goes to a temporary file and the exit code to a second file written last, so the
		  // whole output is read only once the command has really finished.
		  mCmdCounter = mCmdCounter + 1
		  Var stem As String = "phonephotobackup-" + Format(System.Microseconds, "0") + "-" + mCmdCounter.ToString
		  Var outFile As FolderItem = SpecialFolder.Temporary.Child(stem + ".out")
		  Var doneFile As FolderItem = SpecialFolder.Temporary.Child(stem + ".done")
		  
		  Var sh As New Shell
		  sh.ExecuteMode = Shell.ExecuteModes.Asynchronous
		  sh.Execute("( " + cmd + " ) > " + ShellQuote(outFile.NativePath) + " 2>&1; echo $? > " + ShellQuote(doneFile.NativePath))
		  
		  Var lastPost As Double = 0
		  Var lastStream As Double = 0
		  Var lastLen As Int64 = -1
		  Var notRunningSince As Double = 0
		  Do
		    sh.Poll
		    If doneFile.Exists Then Exit
		    If mCancel Then
		      sh.Close
		      If UseDirect Then StopHelper
		      output = ""
		      CleanupTemp(outFile, doneFile)
		      Return -1
		    End If
		    If Not sh.IsRunning Then
		      // The wrapper shell ended but never wrote the exit code: give it a moment, then give up.
		      If notRunningSince = 0 Then notRunningSince = System.Microseconds
		      If System.Microseconds - notRunningSince > 10000000 Then
		        output = "The command did not finish properly: " + cmd
		        CleanupTemp(outFile, doneFile)
		        Return -2
		      End If
		    End If
		    If mWatchFile <> Nil And System.Microseconds - lastPost > 250000 Then
		      lastPost = System.Microseconds
		      If mWatchFile.Exists Then
		        Var curLen As Int64 = mWatchFile.Length
		        If curLen <> lastLen Then
		          lastLen = curLen
		          mLastActivity = System.Microseconds
		        End If
		        PostProgress(mWatchBase + curLen)
		      End If
		    End If
		    If mStreamMode And System.Microseconds - lastStream > 300000 Then
		      // follow mtphelper's output as it arrives
		      lastStream = System.Microseconds
		      Var outLines() As String = ReadTextFile(outFile).ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		      For k As Integer = mStreamLines To outLines.LastIndex - 1 // the last piece may be unfinished
		        DirectLine(outLines(k))
		      Next
		      If outLines.LastIndex > mStreamLines Then mStreamLines = outLines.LastIndex
		      If System.Microseconds - mLastActivity > kStallSeconds * 1000000.0 Then
		        sh.Close
		        StopHelper
		        output = ReadTextFile(outFile)
		        CleanupTemp(outFile, doneFile)
		        Return 124
		      End If
		    End If
		    Me.Sleep(50)
		  Loop
		  Me.Sleep(50) // let the exit-code line finish being written
		  
		  output = ReadTextFile(outFile)
		  Var codeText As String = ReadTextFile(doneFile).Trim
		  CleanupTemp(outFile, doneFile)
		  If codeText = "" Then Return -2
		  Return codeText.ToInteger
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function DirectCopyAll() As Integer
		  // Direct MTP: copy every planned file in one mtphelper run (one MTP session), following its
		  // output live. Files that did not arrive are tried again after reconnecting (3 rounds in all).
		  // Returns the number of files that could not be copied.
		  mDirectIndex = New Dictionary
		  mDirectDone = New Dictionary
		  mDirectCopied = 0
		  For i As Integer = 0 To mPlanRel.LastIndex
		    mDirectIndex.Value(KeyFor(mPlanRemote(i))) = i
		  Next
		  
		  Var pending() As Integer
		  For round As Integer = 1 To 3
		    pending.ResizeTo(-1)
		    For i As Integer = 0 To mPlanRel.LastIndex
		      If Not mDirectDone.HasKey(i) Then pending.Add(i)
		    Next
		    If pending.Count = 0 Or mCancel Then Exit
		    If round > 1 Then
		      Log("Trying again for " + pending.Count.ToString + " file(s) that did not copy ...")
		      If Not WaitForPhone Then
		        mPhoneLost = True
		        Exit
		      End If
		    End If
		    
		    Var lines() As String
		    For Each i As Integer In pending
		      Var dest As FolderItem = JoinPath(BackupRoot, mPlanRel(i))
		      EnsureFolder(dest.Parent)
		      Var tmp As New FolderItem(dest.NativePath + ".partial", FolderItem.PathModes.Native)
		      If tmp.Exists Then tmp.Remove
		      lines.Add(mPlanRemote(i) + Chr(9) + tmp.NativePath)
		    Next
		    Var listFile As FolderItem = SpecialFolder.Temporary.Child("phonephotobackup-pull-" + Format(System.Microseconds, "0") + ".txt")
		    WriteTextFile(listFile, String.FromArray(lines, EndOfLine.UNIX) + EndOfLine.UNIX)
		    If round = 1 Then Status("Reading the phone's folders before copying ...")
		    
		    mStreamMode = True
		    mStreamLines = 0
		    mLastActivity = System.Microseconds
		    Var output As String
		    Var code As Integer = RunCmd(ShellQuote(HelperExe) + " pull " + ShellQuote(DirectStorage) + " < " + ShellQuote(listFile.NativePath), output)
		    mStreamMode = False
		    mWatchFile = Nil
		    // lines that arrived after the last live check
		    Var outLines() As String = output.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		    For k As Integer = mStreamLines To outLines.LastIndex
		      DirectLine(outLines(k))
		    Next
		    Try
		      If listFile.Exists Then listFile.Remove
		    Catch err As IOException
		    End Try
		    SaveManifest
		    If mCancel Then Exit
		    If code = 124 Then Log("  The copy stalled (nothing happened for " + kStallSeconds.ToString + " seconds) and was stopped.")
		    If code = 3 Or code = 1 Then Log("  " + output.Trim.NthField(EndOfLine.UNIX, output.Trim.CountFields(EndOfLine.UNIX)))
		  Next
		  
		  Var failed As Integer
		  If mCancel Or mPhoneLost Then Return 0
		  For i As Integer = 0 To mPlanRel.LastIndex
		    If Not mDirectDone.HasKey(i) Then
		      Log("FAILED: " + mPlanRel(i))
		      failed = failed + 1
		    End If
		  Next
		  Return failed
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub DoCompare()
		  // Compare two folders on this computer (a backup and a copy of it), byte for byte.
		  // Reports files missing from the copy, files that differ and extra files in the copy. Changes nothing.
		  If CompareA = Nil Or Not CompareA.Exists Or CompareB = Nil Or Not CompareB.Exists Then
		    Log("Both folders must exist.")
		    Return
		  End If
		  Log("COMPARE FOLDERS: nothing is copied, changed or deleted.")
		  Log("Original: " + CompareA.NativePath)
		  Log("Copy:     " + CompareB.NativePath)
		  Post("progress", -1)
		  Status("Listing the original folder ...")
		  Var a As Dictionary = ListLocalFiles(CompareA)
		  If mCancel Or a = Nil Then Return
		  Status("Listing the copy ...")
		  Var b As Dictionary = ListLocalFiles(CompareB)
		  If mCancel Or b = Nil Then Return
		  Log("Original: " + a.KeyCount.ToString + " file(s). Copy: " + b.KeyCount.ToString + " file(s).")
		  
		  Var missing, sizeDiff, extra, same, diff, errs, moved As Integer
		  Var toCompare() As String
		  Var notAtSamePath() As String
		  Var total As Int64
		  For Each entry As DictionaryEntry In a
		    Var rel As String = RelFromKey(entry.Key)
		    Var sz As Int64 = entry.Value
		    If Not b.HasKey(entry.Key) Then
		      notAtSamePath.Add(rel)
		    ElseIf b.Value(entry.Key).Int64Value <> sz Then
		      Log("DIFFERENT SIZE: " + rel + "  (original " + sz.ToString + " bytes, copy " + b.Value(entry.Key).Int64Value.ToString + " bytes)")
		      sizeDiff = sizeDiff + 1
		    Else
		      toCompare.Add(rel)
		      total = total + sz
		    End If
		  Next
		  // Files of the copy that are not at the same path in the original, grouped by size
		  Var extrasBySize As New Dictionary
		  Var extraLeft As New Dictionary
		  For Each entry As DictionaryEntry In b
		    If Not a.HasKey(entry.Key) Then
		      Var k As String = entry.Value.Int64Value.ToString
		      Var rel As String = RelFromKey(entry.Key)
		      If extrasBySize.HasKey(k) Then
		        extrasBySize.Value(k) = extrasBySize.Value(k).StringValue + Chr(10) + rel
		      Else
		        extrasBySize.Value(k) = rel
		      End If
		      extraLeft.Value(entry.Key) = True
		    End If
		  Next
		  
		  // A file not at the same path may still be in the copy under another folder or name:
		  // compare it with every file in the copy of exactly the same size.
		  If notAtSamePath.Count > 0 And extraLeft.KeyCount > 0 Then
		    Log(notAtSamePath.Count.ToString + " file(s) are not at the same place in the copy; looking for them elsewhere in it (same size and contents) ...")
		    Var pairs() As String
		    For Each rel As String In notAtSamePath
		      Var k As String = a.Value(KeyFor(rel)).Int64Value.ToString
		      If extrasBySize.HasKey(k) Then
		        For Each cand As String In extrasBySize.Value(k).StringValue.Split(Chr(10))
		          pairs.Add(rel + Chr(9) + cand)
		        Next
		      End If
		    Next
		    Var found As New Dictionary
		    Var p As Integer = 0
		    While p <= pairs.LastIndex And Not mCancel
		      Var batch() As String
		      While p <= pairs.LastIndex And batch.Count < 200
		        batch.Add(pairs(p))
		        p = p + 1
		      Wend
		      Status("Looking for moved or renamed files: " + Str(p) + " of " + pairs.Count.ToString + " possible matches checked")
		      Var listFile As FolderItem = SpecialFolder.Temporary.Child("phonephotobackup-cmp-" + Format(System.Microseconds, "0") + ".txt")
		      WriteTextFile(listFile, String.FromArray(batch, EndOfLine.UNIX) + EndOfLine.UNIX)
		      Var output As String
		      Call RunCmd("A=" + ShellQuote(CompareA.NativePath) + "; B=" + ShellQuote(CompareB.NativePath) + _
		      "; while IFS=$'\t' read -r x y; do cmp -s -- ""$A/$x"" ""$B/$y"" && printf '%s\t%s\n' ""$x"" ""$y""; done < " + ShellQuote(listFile.NativePath), output)
		      Try
		        If listFile.Exists Then listFile.Remove
		      Catch err As IOException
		      End Try
		      For Each line As String In output.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		        If line.IndexOf(Chr(9)) < 1 Then Continue
		        Var x As String = line.NthField(Chr(9), 1)
		        Var y As String = line.Middle(x.Length + 1)
		        If found.HasKey(KeyFor(x)) Or Not extraLeft.HasKey(KeyFor(y)) Then Continue
		        found.Value(KeyFor(x)) = y
		        extraLeft.Remove(KeyFor(y))
		      Next
		    Wend
		    If mCancel Then Return
		    For Each rel As String In notAtSamePath
		      If found.HasKey(KeyFor(rel)) Then
		        moved = moved + 1
		        Log("FOUND ELSEWHERE: " + rel + "  =  copy's " + found.Value(KeyFor(rel)).StringValue)
		      End If
		    Next
		    For Each rel As String In notAtSamePath
		      If Not found.HasKey(KeyFor(rel)) Then
		        Log("MISSING IN COPY: " + rel)
		        missing = missing + 1
		      End If
		    Next
		  Else
		    For Each rel As String In notAtSamePath
		      Log("MISSING IN COPY: " + rel)
		      missing = missing + 1
		    Next
		  End If
		  For Each entry As DictionaryEntry In extraLeft
		    Log("EXTRA IN COPY: " + RelFromKey(entry.Key))
		    extra = extra + 1
		  Next
		  toCompare.Sort
		  
		  Log("Comparing the contents of " + toCompare.Count.ToString + " file(s), " + FormatBytes(total) + " ...")
		  mBytesTotal = total
		  mBytesDone = 0
		  Post("progress", 0)
		  Var i As Integer = 0
		  While i <= toCompare.LastIndex And Not mCancel
		    // a batch of up to 200 files or 2 GB per shell run
		    Var batch() As String
		    Var batchBytes As Int64
		    While i <= toCompare.LastIndex And batch.Count < 200 And batchBytes < 2147483648
		      batch.Add(toCompare(i))
		      batchBytes = batchBytes + a.Value(KeyFor(toCompare(i))).Int64Value
		      i = i + 1
		    Wend
		    Status("Comparing " + Str(i - batch.Count + 1) + "-" + Str(i) + " of " + toCompare.Count.ToString + ": " + batch(0))
		    Var listFile As FolderItem = SpecialFolder.Temporary.Child("phonephotobackup-cmp-" + Format(System.Microseconds, "0") + ".txt")
		    WriteTextFile(listFile, String.FromArray(batch, EndOfLine.UNIX) + EndOfLine.UNIX)
		    Var output As String
		    Var code As Integer = RunCmd("B=" + ShellQuote(CompareB.NativePath) + "; cd " + ShellQuote(CompareA.NativePath) + _
		    " && while IFS= read -r p; do cmp -s -- ""$p"" ""$B/$p""; echo ""$?|$p""; done < " + ShellQuote(listFile.NativePath), output)
		    Try
		      If listFile.Exists Then listFile.Remove
		    Catch err As IOException
		    End Try
		    If mCancel Then Exit
		    Var answered As New Dictionary
		    For Each line As String In output.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		      If line.IndexOf("|") < 1 Then Continue
		      Var rel As String = line.Middle(line.IndexOf("|") + 1)
		      answered.Value(KeyFor(rel)) = True
		      Select Case line.NthField("|", 1)
		      Case "0"
		        same = same + 1
		      Case "1"
		        diff = diff + 1
		        Log("DIFFERENT: " + rel)
		      Else
		        errs = errs + 1
		        Log("Could not read: " + rel)
		      End Select
		    Next
		    For Each rel As String In batch
		      If Not answered.HasKey(KeyFor(rel)) Then
		        errs = errs + 1
		        Log("Could not check: " + rel)
		      End If
		    Next
		    If code <> 0 And answered.KeyCount = 0 Then Log("  " + output.Trim.Left(300))
		    mBytesDone = mBytesDone + batchBytes
		    PostProgress(mBytesDone)
		  Wend
		  
		  Var summary As String = "Compare finished: " + same.ToString + " identical, "
		  If moved > 0 Then summary = summary + moved.ToString + " identical but in another folder or under another name, "
		  summary = summary + diff.ToString + " different, " + _
		  sizeDiff.ToString + " different size, " + missing.ToString + " missing in copy, " + extra.ToString + " extra in copy"
		  If errs > 0 Then summary = summary + ", " + errs.ToString + " could not be read"
		  If mCancel Then summary = summary + " (stopped)"
		  Log(summary + ".")
		  If diff + sizeDiff + missing + errs = 0 And Not mCancel Then
		    Log("The copy holds everything in the original, unchanged.")
		  ElseIf missing > 0 And Not mCancel Then
		    Log("The " + missing.ToString + " file(s) MISSING IN COPY are in the original but nowhere in the copy, under any name.")
		  End If
		  Status(summary + ".")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function ListLocalFiles(root As FolderItem) As Dictionary
		  // Every file below root (size by relative path, keyed with KeyFor), leaving out
		  // half-copied ".partial" files and the backup index, which may legitimately differ.
		  Var output As String
		  Var cmd As String
		  #If TargetMacOS Then
		    cmd = "cd " + ShellQuote(root.NativePath) + " && find . -type f -exec stat -f '%z|%N' {} +"
		  #Else
		    cmd = "cd " + ShellQuote(root.NativePath) + " && find . -type f -printf '%s|%P\n'"
		  #EndIf
		  Var code As Integer = RunCmd(cmd, output)
		  If mCancel Then Return Nil
		  If code <> 0 Then
		    Log("Could not list every file in " + root.NativePath + ": " + output.Trim.Left(300))
		  End If
		  Var d As New Dictionary
		  For Each line As String In output.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		    Var bar As Integer = line.IndexOf("|")
		    If bar < 1 Then Continue
		    Var rel As String = line.Middle(bar + 1)
		    If rel.BeginsWith("./") Then rel = rel.Middle(2)
		    If rel = kManifestName Or rel = OldManifestName Or rel.EndsWith(".partial") Or rel = "selftest.log" Then Continue
		    d.Value(KeyFor(rel)) = line.Left(bar).ToInt64
		  Next
		  Return d
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub DoVerify()
		  // Compare every backed-up file with the phone's copy. Files that differ get a dummy size in
		  // the backup index, so the next backup copies them again.
		  Var total As Int64
		  For Each sz As Int64 In mVerifySize
		    total = total + sz
		  Next
		  If mPlanRel.Count > 0 Then Log(mPlanRel.Count.ToString + " file(s) on the phone are not in the backup (listed above); run a backup to copy them.")
		  Log("Verifying " + mVerifyRel.Count.ToString + " backed-up file(s), " + FormatBytes(total) + ". This reads every file from the phone again, so it takes a while.")
		  mBytesTotal = total
		  mBytesDone = 0
		  mVerifySame = 0
		  mVerifyDiff = 0
		  mVerifyErr = 0
		  mVerifyChecked = New Dictionary
		  mVerifying = True
		  Post("progress", 0)
		  
		  If UseDirect Then
		    mDirectIndex = New Dictionary
		    Var lines() As String
		    For i As Integer = 0 To mVerifyRel.LastIndex
		      mDirectIndex.Value(KeyFor(mVerifyRemote(i))) = i
		      lines.Add(mVerifyRemote(i) + Chr(9) + JoinPath(BackupRoot, mVerifyRel(i)).NativePath)
		    Next
		    If lines.Count > 0 Then
		      Var listFile As FolderItem = SpecialFolder.Temporary.Child("phonephotobackup-verify-" + Format(System.Microseconds, "0") + ".txt")
		      WriteTextFile(listFile, String.FromArray(lines, EndOfLine.UNIX) + EndOfLine.UNIX)
		      Status("Reading the phone's folders before verifying ...")
		      mStreamMode = True
		      mStreamLines = 0
		      mLastActivity = System.Microseconds
		      Var output As String
		      Var code As Integer = RunCmd(ShellQuote(HelperExe) + " verify " + ShellQuote(DirectStorage) + " < " + ShellQuote(listFile.NativePath), output)
		      mStreamMode = False
		      Var outLines() As String = output.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		      For k As Integer = mStreamLines To outLines.LastIndex
		        DirectLine(outLines(k))
		      Next
		      Try
		        If listFile.Exists Then listFile.Remove
		      Catch err As IOException
		      End Try
		      If code = 124 Then Log("  Verifying stalled (nothing happened for " + kStallSeconds.ToString + " seconds) and was stopped.")
		      If code = 3 Or code = 1 Then Log("  " + output.Trim.NthField(EndOfLine.UNIX, output.Trim.CountFields(EndOfLine.UNIX)))
		    End If
		  Else
		    For i As Integer = 0 To mVerifyRel.LastIndex
		      If mCancel Or mPhoneLost Then Exit
		      Status("Verifying " + Str(i + 1) + " of " + mVerifyRel.Count.ToString + ": " + mVerifyRel(i))
		      Var localPath As String = JoinPath(BackupRoot, mVerifyRel(i)).NativePath
		      Var mb As Integer = CType(mVerifySize(i) \ 1048576, Integer)
		      Var output As String
		      If UseAdb Then
		        // Let the phone work out its own checksum: nothing needs to cross the cable
		        Var code As Integer = RunCmd(TimeLimit(60 + mb \ 20) + AdbCmd + " shell " + ShellQuote("sha256sum " + ShellQuote(mVerifyRemote(i))), output)
		        Var phoneSum As String = output.Trim.NthField(" ", 1)
		        If code <> 0 Or phoneSum.Length <> 64 Then
		          VerifyResult(i, "ERR", "could not checksum it on the phone: " + output.Trim.Left(200))
		        Else
		          Var localOut As String
		          #If TargetMacOS Then
		            Call RunCmd("shasum -a 256 " + ShellQuote(localPath), localOut)
		          #Else
		            Call RunCmd("sha256sum -- " + ShellQuote(localPath), localOut)
		          #EndIf
		          If localOut.Trim.NthField(" ", 1) = phoneSum Then
		            VerifyResult(i, "SAME", "")
		          Else
		            VerifyResult(i, "DIFF", "checksum differs")
		          End If
		        End If
		      Else
		        // MTP and go-mtpfs: compare byte for byte straight from the mounted phone
		        Var code As Integer = RunCmd(TimeLimit(120 + mb) + "cmp -- " + ShellQuote(mVerifyRemote(i)) + " " + ShellQuote(localPath), output)
		        Select Case code
		        Case 0
		          VerifyResult(i, "SAME", "")
		        Case 1
		          VerifyResult(i, "DIFF", output.Trim.Left(200))
		        Case 124
		          VerifyResult(i, "ERR", "reading it from the phone stalled")
		        Else
		          VerifyResult(i, "ERR", output.Trim.Left(200))
		        End Select
		      End If
		      If mVerifyErr > 0 And mVerifyErr Mod 3 = 0 And Not mVerifyChecked.HasKey("waited" + mVerifyErr.ToString) Then
		        mVerifyChecked.Value("waited" + mVerifyErr.ToString) = True
		        If Not WaitForPhone Then mPhoneLost = True
		      End If
		    Next
		  End If
		  mVerifying = False
		  
		  If mVerifyDiff > 0 Then SaveManifest
		  Var unchecked As Integer = mVerifyRel.Count - mVerifySame - mVerifyDiff - mVerifyErr
		  Var summary As String = "Verify finished: " + mVerifySame.ToString + " identical, " + mVerifyDiff.ToString + " different, " + _
		  mVerifyErr.ToString + " could not be checked"
		  If unchecked > 0 Then summary = summary + ", " + unchecked.ToString + " not reached"
		  If mCancel Then summary = summary + " (stopped)"
		  Log(summary + ".")
		  If mVerifyDiff > 0 Then Log("The " + mVerifyDiff.ToString + " different file(s) will be copied again at the next backup.")
		  If mVerifyErr > 0 Or unchecked > 0 Then Log("Run Verify again to check the rest.")
		  Status(summary + ".")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub VerifyResult(i As Integer, kind As String, detail As String)
		  If kind = "START" Then
		    Status("Verifying " + Str(mVerifySame + mVerifyDiff + mVerifyErr + 1) + " of " + mVerifyRel.Count.ToString + ": " + mVerifyRel(i))
		    Return
		  End If
		  If mVerifyChecked.HasKey(i) Then Return
		  mVerifyChecked.Value(i) = True
		  Select Case kind
		  Case "SAME"
		    mVerifySame = mVerifySame + 1
		  Case "DIFF"
		    mVerifyDiff = mVerifyDiff + 1
		    Log("DIFFERENT: " + mVerifyRel(i) + "  (" + detail + ")")
		    // a size of -1 never matches, so the next backup copies this file again
		    mManifest.Value(KeyFor(mVerifyRel(i))) = "-1" + Chr(9) + "0"
		  Else
		    mVerifyErr = mVerifyErr + 1
		    Log("Could not check " + mVerifyRel(i) + ": " + detail)
		  End Select
		  mBytesDone = mBytesDone + mVerifySize(i)
		  PostProgress(mBytesDone)
		  Var checkedSoFar As Integer = mVerifySame + mVerifyDiff
		  If checkedSoFar Mod 200 = 0 Then Log("  ... " + checkedSoFar.ToString + " file(s) checked so far")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub DirectLine(line As String)
		  // One line of mtphelper pull output: START|path, OK|path|bytes or ERR|path|message
		  If line = "" Then Return
		  mLastActivity = System.Microseconds
		  Var kind As String = line.NthField("|", 1)
		  Var rest As String = line.Middle(kind.Length + 1)
		  Var phonePath As String = rest
		  If kind = "OK" Or kind = "ERR" Then
		    If kind = "OK" Then
		      phonePath = rest.Left(rest.Length - rest.NthField("|", rest.CountFields("|")).Length - 1)
		    Else
		      phonePath = rest.NthField("|", 1) // phone paths here never contain "|"
		    End If
		  End If
		  If kind = "SAME" Or kind = "DIFF" Then
		    phonePath = rest.NthField("|", 1)
		  End If
		  If Not mDirectIndex.HasKey(KeyFor(phonePath)) Then Return
		  Var i As Integer = mDirectIndex.Value(KeyFor(phonePath)).IntegerValue
		  If mVerifying Then
		    VerifyResult(i, kind, rest.Middle(rest.IndexOf("|") + 1))
		    Return
		  End If
		  Var dest As FolderItem = JoinPath(BackupRoot, mPlanRel(i))
		  
		  Select Case kind
		  Case "START"
		    Status("Copying " + Str(mDirectCopied + 1) + " of " + mPlanRel.Count.ToString + ": " + mPlanRel(i))
		    mWatchFile = New FolderItem(dest.NativePath + ".partial", FolderItem.PathModes.Native)
		    mWatchBase = mBytesDone
		  Case "OK"
		    mWatchFile = Nil
		    If FinishPartial(dest, mPlanSize(i)) Then
		      SetModTime(dest, mPlanTime(i))
		      mManifest.Value(KeyFor(mPlanRel(i))) = mPlanSize(i).ToString + Chr(9) + mPlanTime(i).ToString
		      mDirectDone.Value(i) = True
		      mDirectCopied = mDirectCopied + 1
		      Log("Copied (" + mPlanReason(i) + "): " + mPlanRel(i))
		      If mDirectCopied Mod 20 = 0 Then SaveManifest // so a drop-out never loses much progress
		    Else
		      Log("Copy problem with " + mPlanRel(i) + ": the copied file has the wrong size")
		    End If
		  Case "ERR"
		    mWatchFile = Nil
		    Log("Copy problem with " + mPlanRel(i) + ": " + rest.Middle(rest.IndexOf("|") + 1))
		  End Select
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function FinishPartial(dest As FolderItem, expectedSize As Int64) As Boolean
		  // A batch-copied "<name>.partial" is complete: give it its real name.
		  Var tmp As New FolderItem(dest.NativePath + ".partial", FolderItem.PathModes.Native)
		  If Not tmp.Exists Or tmp.Length <> expectedSize Then Return False
		  If dest.Exists Then dest.Remove
		  tmp.Name = dest.Name
		  mBytesDone = mBytesDone + expectedSize
		  PostProgress(mBytesDone)
		  Return True
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub StopHelper()
		  // After Stop, make sure no helper is left holding the phone
		  Var sh As New Shell
		  sh.Execute("pkill -f " + ShellQuote(HelperExe + " pull") + " 2>/dev/null; true")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub WriteTextFile(f As FolderItem, text As String)
		  Var ts As TextOutputStream = TextOutputStream.Create(f)
		  ts.Encoding = Encodings.UTF8
		  ts.Write(text)
		  ts.Close
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function FreeSpace(dir As FolderItem) As Int64
		  // Free bytes on the drive holding dir, or -1 if unknown. "df -k" works on Linux and macOS.
		  Var output As String
		  Var code As Integer = RunCmd("df -k " + ShellQuote(dir.NativePath), output)
		  If code <> 0 Then Return -1
		  Var lines() As String = output.Trim.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		  If lines.Count < 2 Then Return -1
		  Var cols() As String
		  For Each w As String In lines(lines.LastIndex).Split(" ")
		    If w <> "" Then cols.Add(w)
		  Next
		  If cols.Count < 4 Then Return -1
		  Return cols(3).ToInt64 * 1024
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function ReadTextFile(f As FolderItem) As String
		  If f = Nil Or Not f.Exists Then Return ""
		  Try
		    Var ts As TextInputStream = TextInputStream.Open(f)
		    ts.Encoding = Encodings.UTF8
		    Var t As String = ts.ReadAll
		    ts.Close
		    Return t
		  Catch err As IOException
		    Return ""
		  End Try
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub CleanupTemp(f1 As FolderItem, f2 As FolderItem)
		  Try
		    If f1 <> Nil And f1.Exists Then f1.Remove
		    If f2 <> Nil And f2.Exists Then f2.Remove
		  Catch err As IOException
		  End Try
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function AdbCmd() As String
		  Var c As String = ShellQuote(AdbExe)
		  If AdbSerial <> "" Then c = c + " -s " + ShellQuote(AdbSerial)
		  Return c
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function WaitForPhone() As Boolean
		  // Connections can drop out. Wait, try to reconnect, and carry on if the phone comes back.
		  For tries As Integer = 1 To 6
		    If mCancel Then Return False
		    If UseDirect Then
		      Var output As String
		      Var code As Integer = RunCmd(TimeLimit(30) + ShellQuote(HelperExe) + " info", output)
		      If code = 0 And output.IndexOf("STORAGE|" + DirectStorage) >= 0 Then
		        If tries > 1 Then Log("Phone reconnected.")
		        Return True
		      End If
		      If tries = 1 Then Log("  " + output.Trim.Left(300))
		      #If TargetLinux Then
		        If ReleaseFromDesktop Then
		          If tries = 1 Then Log("  Releasing the phone from the desktop (gio mount -s mtp) before retrying.")
		          ForceReleasePhone
		        End If
		      #EndIf
		    ElseIf UseAdb Then
		      Var output As String
		      Call RunCmd(TimeLimit(15) + AdbCmd + " get-state", output)
		      If output.Trim = "device" Then
		        If tries > 1 Then Log("Phone reconnected.")
		        Return True
		      End If
		      If output.IndexOf("unauthorized") >= 0 Then
		        Log("The phone has not allowed USB debugging from this computer. Unlock it and tap 'Allow' on the prompt.")
		      End If
		    Else
		      Var output As String
		      Var code As Integer = RunCmd(TimeLimit(15) + "ls -A " + ShellQuote(mPhonePath), output)
		      If code = 0 And output.Trim <> "" Then
		        If tries > 1 Then Log("Phone reconnected.")
		        Return True
		      End If
		      If tries = 1 Then Log("  Could not read the phone storage (exit code " + code.ToString + "): " + output.Trim.Left(200))
		      If UseGoMtpfs Then
		        Var problem As String = MountGoMtpfs
		        If problem <> "" Then Log("  " + problem)
		      Else
		        MountUri(mMountUri)
		      End If
		    End If
		    If tries = 1 Then Log("Phone connection dropped. Trying to reconnect (keep the phone unlocked) ...")
		    Status("Waiting for phone to reconnect (" + tries.ToString + "/6) ...")
		    Me.Sleep(5000)
		  Next
		  mPhoneLost = True
		  Return False
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function RemoveFromBackup(rel As String) As Boolean
		  Var f As FolderItem = JoinPath(BackupRoot, rel)
		  If DryRun Then
		    Log("Would remove: " + rel)
		    Return True
		  End If
		  Try
		    If f.Exists Then
		      If MoveDeletedToRemoved Then
		        Var target As FolderItem = JoinPath(BackupRoot, "_Removed/" + mRunStamp + "/" + rel)
		        EnsureFolder(target.Parent)
		        If target.Exists Then target.Remove
		        f.MoveTo(target.Parent)
		        Log("Moved to _Removed: " + rel)
		      Else
		        f.Remove
		        Log("Removed: " + rel)
		      End If
		    End If
		    mManifest.Remove(KeyFor(rel))
		    Return True
		  Catch err As IOException
		    Log("Could not remove " + rel + ": " + err.Message)
		    Return False
		  End Try
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function OwningFolder(rel As String) As String
		  For Each f As String In SourceFolders
		    Var prefix As String = f + "/"
		    If rel.Left(prefix.Length).Compare(prefix, ComparisonOptions.CaseSensitive) = 0 Then Return f
		  Next
		  Return ""
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function IsZoneShift(diff As Int64) As Boolean
		  // True for a difference of whole quarter hours up to 14 hours (time zones and summer time),
		  // allowing the usual 2 seconds either way.
		  Var d As Int64 = Abs(diff)
		  If d <= 2 Or d > 14 * 3600 + 2 Then Return False
		  Var r As Int64 = d Mod 900
		  Return r <= 2 Or r >= 898
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub SetModTime(f As FolderItem, secs As Int64)
		  If secs <= 0 Then Return
		  #If TargetMacOS Then
		    Try
		      f.ModificationDateTime = New DateTime(secs)
		    Catch err As RuntimeException
		    End Try
		  #Else
		    Var sh As New Shell
		    sh.Execute("touch -m -d @" + secs.ToString + " -- " + ShellQuote(f.NativePath))
		  #EndIf
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function KeyFor(rel As String) As String
		  // Xojo Dictionary string keys are case-insensitive, but Linux file names are not.
		  Return EncodeHex(rel.ConvertEncoding(Encodings.UTF8))
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function RelFromKey(key As String) As String
		  Return DecodeHex(key).DefineEncoding(Encodings.UTF8)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function OldManifestName() As String
		  Return ".pix" + "el-backup-index.tsv" // the index's name before the program was renamed
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function ManifestFile() As FolderItem
		  // An index from before the program was renamed is renamed to match (it is the same file).
		  Var f As FolderItem = BackupRoot.Child(kManifestName)
		  Var old As FolderItem = BackupRoot.Child(OldManifestName)
		  If Not f.Exists And old.Exists Then
		    Try
		      old.Name = kManifestName
		    Catch err As IOException
		      Return old // could not be renamed: keep using it
		    End Try
		    f = BackupRoot.Child(kManifestName)
		  End If
		  Return f
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function LoadManifest() As Dictionary
		  // One line per backed-up file:  size <TAB> modified (unix seconds) <TAB> relative path
		  Var d As New Dictionary
		  Var f As FolderItem = ManifestFile
		  If f = Nil Or Not f.Exists Then Return d
		  Var ts As TextInputStream = TextInputStream.Open(f)
		  ts.Encoding = Encodings.UTF8
		  Var allText As String = ts.ReadAll
		  ts.Close
		  For Each line As String In allText.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		    Var parts() As String = line.Split(Chr(9))
		    If parts.Count < 3 Then Continue
		    Var rel As String = line.Middle(parts(0).Length + parts(1).Length + 2)
		    d.Value(KeyFor(rel)) = parts(0) + Chr(9) + parts(1)
		  Next
		  Return d
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub SaveManifest()
		  If DryRun Or mManifest = Nil Then Return
		  Var lines() As String
		  For Each entry As DictionaryEntry In mManifest
		    lines.Add(entry.Value.StringValue + Chr(9) + RelFromKey(entry.Key.StringValue))
		  Next
		  lines.Sort
		  Var tmp As FolderItem = BackupRoot.Child(kManifestName + ".tmp")
		  Var ts As TextOutputStream = TextOutputStream.Create(tmp)
		  ts.Encoding = Encodings.UTF8
		  ts.Write(String.FromArray(lines, EndOfLine.UNIX) + EndOfLine.UNIX)
		  ts.Close
		  Var f As FolderItem = ManifestFile
		  If f.Exists Then f.Remove
		  tmp.Name = kManifestName
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub PostProgress(bytesDone As Int64)
		  If mBytesTotal > 0 Then Post("progress", CType(bytesDone * 1000 / mBytesTotal, Integer))
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub Log(msg As String)
		  Post("log", msg)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub Status(msg As String)
		  Post("status", msg)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub Post(kind As String, value As Variant)
		  Var d As New Dictionary
		  d.Value("type") = kind
		  d.Value("value") = value
		  Me.AddUserInterfaceUpdate(d)
		End Sub
	#tag EndMethod


	#tag Property, Flags = &h0
		AdbExe As String = "adb"
	#tag EndProperty

	#tag Property, Flags = &h0
		AdbSerial As String
	#tag EndProperty

	#tag Property, Flags = &h0
		BackupRoot As FolderItem
	#tag EndProperty

	#tag Property, Flags = &h0
		DebugListing As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		DryRun As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		MediaOnly As Boolean = True
	#tag EndProperty

	#tag Property, Flags = &h0
		MirrorDeletes As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		MoveDeletedToRemoved As Boolean = True
	#tag EndProperty

	#tag Property, Flags = &h0
		PhoneRoot As FolderItem
	#tag EndProperty

	#tag Property, Flags = &h0
		SourceFiles() As String
	#tag EndProperty

	#tag Property, Flags = &h0
		SourceFolders() As String
	#tag EndProperty

	#tag Property, Flags = &h0
		DirectStorage As String
	#tag EndProperty

	#tag Property, Flags = &h0
		HelperExe As String
	#tag EndProperty

	#tag Property, Flags = &h0
		UseAdb As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		UseDirect As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		VerifyOnly As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		CompareA As FolderItem
	#tag EndProperty

	#tag Property, Flags = &h0
		CompareB As FolderItem
	#tag EndProperty

	#tag Property, Flags = &h0
		CompareOnly As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		UseGoMtpfs As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mBytesDone As Int64
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mDirectCopied As Integer
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mDirectDone As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mDirectIndex As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mLastActivity As Double
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mStreamLines As Integer
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mStreamMode As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mVerifyChecked As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mVerifyDiff As Integer
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mVerifyErr As Integer
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mVerifying As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mVerifyRel() As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mVerifyRemote() As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mVerifySame As Integer
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mVerifySize() As Int64
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mBytesTotal As Int64
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mCancel As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mCmdCounter As Integer
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mMatched As Integer
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mZoneFixed As Integer
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mFilesScanned As Integer
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mManifest As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mMountUri As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPhoneLost As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPhonePath As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPlanReason() As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPlanRel() As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPlanRemote() As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPlanSize() As Int64
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPlanTime() As Int64
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mRunStamp As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mScanErrors As Integer
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mSeen As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mWatchBase As Int64
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mWatchFile As FolderItem
	#tag EndProperty


	#tag Constant, Name = kAdbRoot, Type = String, Dynamic = False, Default = \"/sdcard", Scope = Private
	#tag EndConstant

	#tag Constant, Name = kSpareBytes, Type = Number, Dynamic = False, Default = \"1073741824", Scope = Private
	#tag EndConstant

	#tag Constant, Name = kStallSeconds, Type = Number, Dynamic = False, Default = \"300", Scope = Private
	#tag EndConstant

	#tag Constant, Name = kManifestName, Type = String, Dynamic = False, Default = \".phone-backup-index.tsv", Scope = Private
	#tag EndConstant


End Class
#tag EndClass
