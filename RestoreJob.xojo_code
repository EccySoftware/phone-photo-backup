#tag Class
Protected Class RestoreJob
Inherits Thread
	#tag Event
		Sub Run()
		  // Mode "plan": work out what would go back to the phone (a preview; nothing on the phone changes).
		  // Mode "send": carry out the plan made by the last "plan" run (after any per-file decisions).
		  // Connection (Method): "direct" uses mtphelper; "mtp" (GVFS) and "gomtpfs" use the phone's
		  // mounted folder PhonePath with ordinary shell commands.
		  mCancel = False
		  Try
		    If Mode = "send" Then
		      DoSend
		    Else
		      Ready = False
		      DoPlan
		    End If
		  Catch err As RuntimeException
		    If err IsA EndException Or err IsA ThreadEndException Then Raise err
		    Log("ERROR: " + err.Message + " (error " + err.ErrorNumber.ToString + ")")
		  End Try
		  Post("progress", 0)
		  Post("done", Mode)
		End Sub
	#tag EndEvent


	#tag Method, Flags = &h0
		Sub Cancel()
		  mCancel = True
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub ApplyClashChoice(choice As String)
		  // Sets what happens to every name clash ("skip", "keepboth", "damaged" or "ask"), without
		  // reading the phone again. Also used by the window when the clash setting changes after a preview.
		  ClashChoice = choice
		  mPlanned = New Dictionary
		  For i As Integer = 0 To PlanKind.LastIndex
		    PlanPhone(i) = PlanLocal(i)
		    PlanOld(i) = ""
		    PlanAction(i) = PlanKind(i)
		    If PlanKind(i) = "send" Then mPlanned.Value(KeyFor(PlanLocal(i))) = True
		  Next
		  For i As Integer = 0 To PlanKind.LastIndex
		    If PlanKind(i) <> "clash" Then Continue
		    Select Case choice
		    Case "keepboth"
		      SetAction(i, "keepboth")
		    Case "damaged"
		      If PlanPhoneCut(i) Then
		        SetAction(i, "replace")
		      Else
		        SetAction(i, "skip")
		      End If
		    Case "ask"
		      SetAction(i, "ask")
		    Else
		      SetAction(i, "skip")
		    End Select
		  Next
		  CountBytes
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub SetAction(i As Integer, action As String)
		  // One clash's decision: "replace", "keepboth", "skip" or "ask".
		  If i < 0 Or i > PlanKind.LastIndex Or PlanKind(i) <> "clash" Then Return
		  Var rel As String = PlanLocal(i)
		  If PlanPhone(i) <> rel And mPlanned.HasKey(KeyFor(PlanPhone(i))) Then mPlanned.Remove(KeyFor(PlanPhone(i)))
		  If PlanOld(i) <> "" And mPlanned.HasKey(KeyFor(PlanOld(i))) Then mPlanned.Remove(KeyFor(PlanOld(i)))
		  PlanPhone(i) = rel
		  PlanOld(i) = ""
		  PlanAction(i) = action
		  Select Case action
		  Case "keepboth"
		    PlanPhone(i) = FreePhoneName(rel, " (", ")")
		    mPlanned.Value(KeyFor(PlanPhone(i))) = True
		  Case "replace"
		    PlanOld(i) = FreePhoneName(rel, ".old", "")
		    mPlanned.Value(KeyFor(PlanOld(i))) = True
		  End Select
		  CountBytes
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Function CountOf(action As String) As Integer
		  Var n As Integer
		  For Each a As String In PlanAction
		    If a = action Then n = n + 1
		  Next
		  Return n
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function FileName(rel As String) As String
		  Var slash As Integer = LastPos(rel, "/")
		  If slash < 0 Then Return rel
		  Return rel.Middle(slash + 1)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function IsDirect() As Boolean
		  Return Method = "direct"
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub CountBytes()
		  BytesToSend = 0
		  For i As Integer = 0 To PlanAction.LastIndex
		    Var a As String = PlanAction(i)
		    If a = "send" Or a = "keepboth" Or a = "replace" Then BytesToSend = BytesToSend + PlanSize(i)
		  Next
		  Var margin As Int64 = Max(kMinSpare, PhoneCapacity \ 50) // keep 1 GB or 2% of the phone free
		  SpaceOK = BytesToSend = 0 Or PhoneCapacity <= 0 Or BytesToSend <= PhoneFree - margin
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub DoPlan()
		  // Restore planner (preview): works out what would go back to the phone. Nothing is copied to
		  // the phone and nothing on it is changed. See docs/Restore-requirements.md.
		  PlanLocal.ResizeTo(-1)
		  PlanSource.ResizeTo(-1)
		  PlanPhone.ResizeTo(-1)
		  PlanSize.ResizeTo(-1)
		  PlanAction.ResizeTo(-1)
		  PlanKind.ResizeTo(-1)
		  PlanNote.ResizeTo(-1)
		  PlanOld.ResizeTo(-1)
		  PlanPhoneCut.ResizeTo(-1)
		  PlanLocalCut.ResizeTo(-1)
		  BytesToSend = 0
		  Planned = False

		  Log("RESTORE PREVIEW: nothing will be copied to the phone, and nothing on it is changed.")
		  If SourceRoot = Nil Or Not SourceRoot.Exists Or Not SourceRoot.IsFolder Then
		    Log("The folder to restore from does not exist.")
		    Return
		  End If
		  Log("Restore from: " + SourceRoot.NativePath)
		  If IsDirect Then
		    Log("To the phone: Direct MTP, storage '" + Storage + "'")
		  Else
		    Log("To the phone: " + If(Method = "gomtpfs", "go-mtpfs", "MTP (GVFS)") + ", " + PhonePath)
		  End If
		  If Selection.Count = 0 Then
		    Log("What: everything in that folder (except _Removed)")
		  Else
		    Log("What: " + String.FromArray(Selection, ", "))
		  End If
		  Log("Name clashes: " + ClashText)
		  PhoneFolder = CleanFolder(PhoneFolder)
		  If PhoneFolder = "" Then
		    Log("Where on the phone: the same places as in that folder")
		  Else
		    Log("Where on the phone: inside " + PhoneFolder + "/")
		  End If

		  // 1. The files in the source folder (hidden files and folders are skipped, as in backups)
		  Status("Reading the folder to restore from ...")
		  Post("progress", -1)
		  Var output As String
		  Var code As Integer = RunCmd("cd " + ShellQuote(SourceRoot.NativePath) + " && find . -type f -not -path '*/.*' -printf '%s|%T@|%P\n'", output)
		  If mCancel Then Return
		  If code <> 0 Then
		    Log("Could not read the folder to restore from: " + output.Trim.Left(300))
		    Return
		  End If
		  Var srcRel() As String
		  Var srcSize() As Int64
		  Var matched As New Dictionary // selection item (hex) -> True once something matched it
		  For Each line As String In output.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		    Var p1 As Integer = line.IndexOf("|")
		    If p1 < 0 Then Continue
		    Var p2 As Integer = line.IndexOf(p1 + 1, "|")
		    If p2 < 0 Then Continue
		    Var rel As String = line.Middle(p2 + 1)
		    If rel = "" Then Continue
		    If Not Wanted(rel, matched) Then Continue
		    srcRel.Add(rel)
		    srcSize.Add(line.Left(p1).ToInt64)
		  Next
		  For Each sel As String In Selection
		    If Not matched.HasKey(KeyFor(sel)) Then Log("Not found in the folder to restore from: " + sel)
		  Next
		  Log("Files to consider: " + srcRel.Count.ToString)
		  If srcRel.Count = 0 Then Return

		  // 2. What the phone already has (the whole phone, so files moved to another folder are found too)
		  If Not ReadPhone Then Return

		  If PhoneFolder <> "" And Not FolderInUse Then Log("New or empty folder: " + PhoneFolder + " is made on the phone when the files are sent.")

		  // 3. Sort every file into what would happen to it
		  Var clashIdx() As Integer
		  Var clashJpeg() As String
		  For i As Integer = 0 To srcRel.LastIndex
		    If mCancel Then Return
		    // rel is the file's place on the phone; PlanSource keeps its place in the folder
		    Var rel As String = If(PhoneFolder = "", srcRel(i), PhoneFolder + "/" + srcRel(i))
		    PlanSource.Add(srcRel(i)) // every branch below adds exactly one plan row
		    Var size As Int64 = srcSize(i)
		    Var key As String = KeyFor(rel)
		    If mPhoneSize.HasKey(key) Then
		      Var phoneSize As Int64 = mPhoneSize.Value(key)
		      If phoneSize = size Then
		        AddPlan(rel, size, "same", "")
		      Else
		        AddPlan(rel, size, "clash", "phone " + FormatBytes(phoneSize) + ", backup " + FormatBytes(size))
		        clashIdx.Add(PlanKind.LastIndex)
		        If IsJpeg(rel) Then clashJpeg.Add(rel)
		      End If
		    Else
		      Var nsKey As String = KeyFor(FileName(rel).Lowercase + "|" + size.ToString)
		      If mPhoneByNameSize.HasKey(nsKey) Then
		        AddPlan(rel, size, "elsewhere", "on the phone as " + mPhoneByNameSize.Value(nsKey).StringValue)
		      Else
		        AddPlan(rel, size, "send", "")
		      End If
		    End If
		  Next

		  // 4. Name clashes: does either copy look cut short?
		  Var phoneCut As Dictionary = CheckPhoneCopies(clashJpeg)
		  If mCancel Then Return
		  For Each i As Integer In clashIdx
		    Var rel As String = PlanLocal(i)
		    PlanPhoneCut(i) = phoneCut.HasKey(KeyFor(rel))
		    PlanLocalCut(i) = IsJpeg(rel) And LooksCutShort(LocalFile(i))
		    If PlanPhoneCut(i) Then PlanNote(i) = PlanNote(i) + "; the phone's copy looks cut short"
		    If PlanLocalCut(i) Then PlanNote(i) = PlanNote(i) + "; the backup copy looks cut short"
		    If PlanLocalCut(i) And Not PlanPhoneCut(i) Then PlanKind(i) = "badsource" // never send a damaged copy over a good one
		  Next

		  // 5. Apply the clash setting, then report
		  ApplyClashChoice(ClashChoice)
		  Planned = True
		  Ready = SpaceOK
		  LogPlan
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub LogPlan()
		  Var counts As New Dictionary
		  Var bytes As New Dictionary
		  For i As Integer = 0 To PlanAction.LastIndex
		    Var a As String = PlanAction(i)
		    counts.Value(a) = counts.Lookup(a, 0).IntegerValue + 1
		    bytes.Value(a) = bytes.Lookup(a, 0).Int64Value + PlanSize(i)
		    Select Case a
		    Case "send"
		      Log("Would send (not on the phone): " + PlanLocal(i))
		    Case "keepboth"
		      Log("Would send as " + FileName(PlanPhone(i)) + " (keep both): " + PlanLocal(i) + "  [" + PlanNote(i) + "]")
		    Case "replace"
		      Log("Would replace: " + PlanLocal(i) + "  [" + PlanNote(i) + "; the phone's copy is renamed " + FileName(PlanOld(i)) + ", not deleted]")
		    Case "ask"
		      Log("Would ask: " + PlanLocal(i) + "  [" + PlanNote(i) + "]")
		    Case "skip"
		      Log("Would skip (name clash): " + PlanLocal(i) + "  [" + PlanNote(i) + "]")
		    Case "badsource"
		      Log("Would skip, backup copy damaged: " + PlanLocal(i) + "  [" + PlanNote(i) + "]")
		    Case "elsewhere"
		      Log("Already on the phone in another folder: " + PlanLocal(i) + "  [" + PlanNote(i) + "]")
		    End Select
		  Next

		  Log("")
		  Log("Summary")
		  LogCount(counts, bytes, "send", "not on the phone, would be sent")
		  LogCount(counts, bytes, "keepboth", "name clash, would be sent under a new name (keep both)")
		  LogCount(counts, bytes, "replace", "name clash, would replace the phone's copy (old copy renamed .old)")
		  LogCount(counts, bytes, "ask", "name clash, waiting for your decision")
		  LogCount(counts, bytes, "skip", "name clash, would be skipped")
		  LogCount(counts, bytes, "badsource", "backup copy looks cut short, phone copy fine: skipped")
		  LogCount(counts, bytes, "elsewhere", "already on the phone in another folder: skipped")
		  LogCount(counts, bytes, "same", "already on the phone (same name, same size): skipped")

		  Var margin As Int64 = Max(kMinSpare, PhoneCapacity \ 50)
		  If PhoneCapacity > 0 Then
		    Log("To send: " + FormatBytes(BytesToSend) + ". Phone free space: " + FormatBytes(PhoneFree) + " of " + FormatBytes(PhoneCapacity) + ".")
		  Else
		    Log("To send: " + FormatBytes(BytesToSend) + ". The phone's free space could not be read with this connection.")
		  End If
		  If Not SpaceOK Then
		    Log("NOT ENOUGH SPACE ON THE PHONE: it needs " + FormatBytes(BytesToSend + margin - PhoneFree) + " more (keeping " + FormatBytes(margin) + " spare). Restore a smaller selection.")
		  ElseIf BytesToSend > 0 And PhoneCapacity > 0 Then
		    Log("Enough space: " + FormatBytes(PhoneFree - BytesToSend) + " would be left free.")
		  End If
		  If Not IsDirect And BytesToSend > 0 Then
		    Log("Note: with this connection the phone may give sent files today's date. Photos sort by the date inside them anyway; for screenshots and videos Direct MTP keeps the original date.")
		  End If
		  Log("Restore preview finished.")
		  Var clashes As Integer = CountOf("keepboth") + CountOf("replace") + CountOf("ask") + CountOf("skip")
		  Status("Preview: " + counts.Lookup("send", 0).IntegerValue.ToString + " file(s) not on the phone, " + _
		  clashes.ToString + " name clash(es); " + FormatBytes(BytesToSend) + " to send.")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub DoSend()
		  // Carries out the plan: rename the phone's old copies (Replace), send the files (retrying after
		  // drop-outs), then check every sent file byte for byte. Nothing on the phone is ever deleted.
		  SentCount = 0
		  FailedCount = 0
		  If Not Planned Then
		    Log("Make a preview first.")
		    Return
		  End If
		  If CountOf("ask") > 0 Then
		    Log("Decide what to do with the " + CountOf("ask").ToString + " name clash(es) first.")
		    Return
		  End If
		  Var todo() As Integer
		  mBytesTotal = 0
		  For i As Integer = 0 To PlanAction.LastIndex
		    Var a As String = PlanAction(i)
		    If a = "send" Or a = "keepboth" Or a = "replace" Then
		      todo.Add(i)
		      mBytesTotal = mBytesTotal + PlanSize(i)
		    End If
		  Next
		  Log("RESTORE: sending " + todo.Count.ToString + " file(s), " + FormatBytes(mBytesTotal) + ", to the phone. Nothing on the phone is deleted.")
		  If todo.Count = 0 Then
		    Log("Nothing to send.")
		    Return
		  End If
		  mResult = New Dictionary // plan index -> "ok", or the reason it was not sent

		  If IsDirect And ReleaseFromDesktop Then ReleasePhoneFromDesktop
		  If Not WaitForPhone Then Return

		  // Free space again: something may have been added since the preview
		  If ReadFreeSpace Then
		    CountBytes
		    If Not SpaceOK Then
		      Log("NOT ENOUGH SPACE ON THE PHONE any more (" + FormatBytes(PhoneFree) + " free). Nothing was sent.")
		      Return
		    End If
		  End If

		  // 1. Replace: rename the phone's old copies first (never deleted)
		  Var renameCount As Integer
		  For Each i As Integer In todo
		    If PlanAction(i) = "replace" Then renameCount = renameCount + 1
		  Next
		  If renameCount > 0 Then
		    Status("Renaming " + renameCount.ToString + " old cop(ies) on the phone to .old ...")
		    RenameOldCopies(todo)
		  End If

		  // 2. Send; after a drop-out wait for the phone and send what is left
		  mBytesDone = 0
		  For round As Integer = 1 To 5
		    If mCancel Then Exit
		    Var pending() As Integer
		    For Each i As Integer In todo
		      If Not mResult.HasKey(i) Then pending.Add(i)
		    Next
		    If pending.Count = 0 Then Exit
		    If round > 1 Then Log("Sending the " + pending.Count.ToString + " file(s) that are left ...")
		    mLastErr = ""
		    Var code As Integer
		    If IsDirect Then
		      code = SendDirect(pending)
		    Else
		      code = SendMounted(pending)
		    End If
		    If mCancel Then Exit
		    Var left As Integer = 0
		    For Each i As Integer In todo
		      If Not mResult.HasKey(i) Then left = left + 1
		    Next
		    If left = 0 Then Exit
		    If code = 3 Or code = 124 Or code < 0 Or IsConnectionError(mLastErr) Or Not PhoneReachable Then
		      Log("The connection to the phone dropped. Waiting for it to come back ...")
		      If Not WaitForPhone Then Exit
		    ElseIf round >= 2 Then
		      Exit // the same files failed twice for other reasons: report them
		    End If
		  Next
		  For Each i As Integer In todo
		    If Not mResult.HasKey(i) Then
		      If mCancel Then
		        mResult.Value(i) = "not sent (stopped)"
		      ElseIf mLastErr <> "" Then
		        mResult.Value(i) = "not sent: " + mLastErr
		      Else
		        mResult.Value(i) = "not sent: the phone stopped answering"
		      End If
		    End If
		  Next

		  // 3. Check every sent file byte for byte
		  Var checked, checkFailed, unchecked As Integer
		  If VerifyAfter And Not mCancel Then
		    Var sent() As Integer
		    For Each i As Integer In todo
		      If mResult.Value(i).StringValue = "ok" Then sent.Add(i)
		    Next
		    If sent.Count > 0 Then
		      Status("Checking " + sent.Count.ToString + " sent file(s) byte for byte ...")
		      Post("progress", -1)
		      Var verdict As Dictionary = VerifySent(sent)
		      For Each i As Integer In sent
		        Var v As String = verdict.Lookup(i, "").StringValue
		        If v = "same" Then
		          checked = checked + 1
		        ElseIf v = "" Then
		          unchecked = unchecked + 1
		        Else
		          checkFailed = checkFailed + 1
		          Log("CHECK FAILED: " + PlanPhone(i) + " (" + v + "). Restore it again with 'Replace' to send it again.")
		        End If
		      Next
		      If unchecked > 0 Then Log("  " + unchecked.ToString + " sent file(s) could not be checked (the phone stopped answering).")
		    End If
		  End If

		  // 4. Report
		  Var failedList() As String
		  For Each i As Integer In todo
		    If mResult.Value(i).StringValue = "ok" Then
		      SentCount = SentCount + 1
		    Else
		      FailedCount = FailedCount + 1
		      failedList.Add("  " + PlanLocal(i) + ": " + mResult.Value(i).StringValue)
		    End If
		  Next
		  Log("")
		  Log("Restore finished: " + SentCount.ToString + " of " + todo.Count.ToString + " file(s) sent.")
		  If VerifyAfter And SentCount > 0 Then Log("Checked byte for byte: " + checked.ToString + " identical, " + checkFailed.ToString + " different.")
		  If PhoneFolder <> "" And SentCount > 0 And Not mCancel Then
		    // look on the phone that the folder really is there
		    Var listing As String
		    Var folderCmd As String
		    If Method = "direct" Then
		      folderCmd = TimeLimit(300) + ShellQuote(HelperExe) + " browse " + ShellQuote(Storage) + " " + ShellQuote(PhoneFolder)
		    Else
		      folderCmd = "[ -d " + ShellQuote(PhonePath + "/" + PhoneFolder) + " ] || echo NO_SUCH_FOLDER"
		    End If
		    Var folderCode As Integer = RunCmd(folderCmd, listing)
		    If listing.IndexOf("NO_SUCH_FOLDER") >= 0 Then
		      Log("FOLDER NOT FOUND: " + PhoneFolder + " is not on the phone. Make a new preview to see where things are.")
		    ElseIf folderCode = 0 Then
		      Log("Folder on the phone: " + PhoneFolder + " is there.")
		    Else
		      Log("The folder " + PhoneFolder + " could not be looked at on the phone.")
		    End If
		  End If
		  If renameCount > 0 Then Log("The phone's replaced copies were renamed .old and kept: delete them on the phone when you are happy.")
		  If FailedCount > 0 Then
		    Log("NOT SENT (" + FailedCount.ToString + "):")
		    For Each s As String In failedList
		      Log(s)
		    Next
		    Log("Make a new preview and restore again: files already sent are found on the phone and skipped.")
		  End If
		  Var summary As String = "Restore finished: " + SentCount.ToString + " sent, " + FailedCount.ToString + " not sent"
		  If checkFailed > 0 Then summary = summary + ", " + checkFailed.ToString + " failed the check"
		  Status(summary + ".")
		  Planned = False // the phone has changed: make a new preview before restoring again
		  Ready = False
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub RenameOldCopies(todo() As Integer)
		  // Replace: the phone's old copy gets its .old name; if that fails the file is not sent.
		  Var output As String
		  If IsDirect Then
		    Var lines() As String
		    For Each i As Integer In todo
		      If PlanAction(i) = "replace" Then lines.Add(PlanLocal(i) + Chr(9) + FileName(PlanOld(i)))
		    Next
		    Call RunHelperWithList("rename", lines, output)
		  End If
		  For Each i As Integer In todo
		    If PlanAction(i) <> "replace" Then Continue
		    Var ok As Boolean
		    If IsDirect Then
		      ok = output.IndexOf("OK|" + PlanLocal(i) + "|" + FileName(PlanOld(i))) >= 0
		    Else
		      Var src As String = PhonePath + "/" + PlanLocal(i)
		      Var dst As String = PhonePath + "/" + PlanOld(i)
		      // GVFS keeps showing the old name after a rename until the folder is listed again, and the
		      // send would then see "a file with that name" and refuse: so list the folder afterwards.
		      Var script As String = "[ -e ""$1"" ] && [ ! -e ""$2"" ] && mv -n ""$1"" ""$2"" && [ -e ""$2"" ] || exit 1; " + _
		      "for i in $(seq 10); do ls ""$(dirname ""$1"")"" >/dev/null 2>&1; [ -e ""$1"" ] || exit 0; sleep 1; done; exit 0"
		      ok = RunCmd(TimeLimit(120) + "sh -c " + ShellQuote(script) + " sh " + ShellQuote(src) + " " + ShellQuote(dst), output) = 0
		    End If
		    If ok Then
		      Log("Renamed the phone's old copy: " + PlanLocal(i) + " -> " + FileName(PlanOld(i)))
		    Else
		      mResult.Value(i) = "could not rename the phone's old copy to " + FileName(PlanOld(i)) + ", so it was left alone"
		    End If
		  Next
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function SendDirect(pending() As Integer) As Integer
		  // One mtphelper push run for all pending files; its lines are followed as they arrive (PushLine).
		  Var lines() As String
		  mSendIndex = New Dictionary
		  For Each i As Integer In pending
		    lines.Add(LocalFile(i).NativePath + Chr(9) + PlanPhone(i))
		    mSendIndex.Value(KeyFor(PlanPhone(i))) = i
		  Next
		  Var output As String
		  Return RunHelperWithList("push", lines, output, True)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function SendMounted(pending() As Integer) As Integer
		  // GVFS / go-mtpfs: copy each file to a hidden temporary name in its folder, check the size, then
		  // give it its real name (never over an existing file), and try to keep the original date.
		  Var n As Integer
		  For Each i As Integer In pending
		    If mCancel Then Return -1
		    n = n + 1
		    Var src As String = LocalFile(i).NativePath
		    Var dst As String = PhonePath + "/" + PlanPhone(i)
		    Var dir As String = dst.Left(LastPos(dst, "/"))
		    Var tmp As String = dir + "/." + FileName(dst) + ".pbtmp"
		    Status("Sending " + FileName(dst) + " (" + n.ToString + " of " + pending.Count.ToString + ", " + FormatBytes(PlanSize(i)) + ") ...")
		    Var output As String
		    // Already there? (List the folder first: GVFS can show a name from its cache that a rename removed.)
		    If RunCmd(TimeLimit(60) + "sh -c " + ShellQuote("ls ""$(dirname ""$1"")"" >/dev/null 2>&1; [ -e ""$1"" ]") + " sh " + ShellQuote(dst), output) = 0 Then
		      mResult.Value(i) = "a file with that name appeared on the phone after the preview; it was not touched"
		      Log("Not sent, already on the phone now: " + PlanPhone(i))
		      Continue
		    End If
		    Var cmd As String = "mkdir -p " + ShellQuote(dir) + " && rm -f " + ShellQuote(tmp) + " && cp " + ShellQuote(src) + " " + ShellQuote(tmp) + _
		    " && [ ""$(stat -c %s " + ShellQuote(tmp) + ")"" = " + PlanSize(i).ToString + " ] && [ ! -e " + ShellQuote(dst) + " ] && mv -n " + ShellQuote(tmp) + " " + ShellQuote(dst) + _
		    " && [ -e " + ShellQuote(dst) + " ]"
		    Var code As Integer = RunCmd(TimeLimit(3600) + "sh -c " + ShellQuote(cmd), output)
		    If mCancel Then Return -1
		    If code = 0 Then
		      Call RunCmd(TimeLimit(30) + "touch -m -r " + ShellQuote(src) + " " + ShellQuote(dst) + " 2>/dev/null; true", output)
		      mResult.Value(i) = "ok"
		      mBytesDone = mBytesDone + PlanSize(i)
		      If mBytesTotal > 0 Then Post("progress", CType(mBytesDone * 1000 / mBytesTotal, Integer))
		      If PlanPhone(i) = PlanLocal(i) Then
		        Log("Sent: " + PlanPhone(i))
		      Else
		        Log("Sent: " + PlanLocal(i) + " as " + PlanPhone(i))
		      End If
		    Else
		      Var cleanup As String
		      Call RunCmd(TimeLimit(30) + "rm -f " + ShellQuote(tmp), cleanup) // our own temporary copy only
		      mLastErr = output.Trim.Left(200)
		      If mLastErr = "" Then mLastErr = "copy failed (exit code " + code.ToString + ")"
		      Log("  Problem sending " + PlanPhone(i) + ": " + mLastErr)
		      If Not PhoneReachable Then Return 3
		    End If
		  Next
		  Return 0
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function VerifySent(sent() As Integer) As Dictionary
		  // Byte-for-byte check of sent files: plan index -> "same" or why it differs (missing = not checked).
		  Var verdict As New Dictionary
		  Var output As String
		  If IsDirect Then
		    Var lines() As String
		    Var idxByPhone As New Dictionary
		    For Each i As Integer In sent
		      lines.Add(PlanPhone(i) + Chr(9) + LocalFile(i).NativePath)
		      idxByPhone.Value(KeyFor(PlanPhone(i))) = i
		    Next
		    Call RunHelperWithList("verify", lines, output)
		    For Each line As String In output.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		      Var kind As String = line.NthField("|", 1)
		      Var path As String = line.NthField("|", 2)
		      If Not idxByPhone.HasKey(KeyFor(path)) Then Continue
		      Var i As Integer = idxByPhone.Value(KeyFor(path))
		      If kind = "SAME" Then
		        verdict.Value(i) = "same"
		      ElseIf kind = "DIFF" Or kind = "ERR" Then
		        verdict.Value(i) = line.NthField("|", 3)
		      End If
		    Next
		  Else
		    For Each i As Integer In sent
		      If mCancel Then Exit
		      Var code As Integer = RunCmd(TimeLimit(3600) + "cmp " + ShellQuote(LocalFile(i).NativePath) + " " + ShellQuote(PhonePath + "/" + PlanPhone(i)), output)
		      If code = 0 Then
		        verdict.Value(i) = "same"
		      ElseIf code = 1 Then
		        verdict.Value(i) = "contents differ: " + output.Trim.Left(120)
		      End If
		    Next
		  End If
		  Return verdict
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function RunHelperWithList(command As String, lines() As String, ByRef output As String, stream As Boolean = False) As Integer
		  Var listFile As FolderItem = SpecialFolder.Temporary.Child("phonephotobackup-" + command + "-" + Format(System.Microseconds, "0") + ".txt")
		  WriteTextFile(listFile, String.FromArray(lines, EndOfLine.UNIX) + EndOfLine.UNIX)
		  mStream = stream
		  mStreamLines = 0
		  Var code As Integer = RunCmd(ShellQuote(HelperExe) + " " + command + " " + ShellQuote(Storage) + " < " + ShellQuote(listFile.NativePath), output)
		  mStream = False
		  CleanupTemp(listFile, Nil)
		  Return code
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub PushLine(line As String)
		  // One line of "mtphelper push" output, as it arrives.
		  Var kind As String = line.NthField("|", 1)
		  Var path As String = line.NthField("|", 2)
		  If Not mSendIndex.HasKey(KeyFor(path)) Then
		    If kind = "ERR" Then mLastErr = line.Middle(4)
		    Return
		  End If
		  Var i As Integer = mSendIndex.Value(KeyFor(path))
		  Select Case kind
		  Case "START"
		    Status("Sending " + FileName(path) + " (" + FormatBytes(PlanSize(i)) + ") ...")
		  Case "OK"
		    mResult.Value(i) = "ok"
		    mBytesDone = mBytesDone + PlanSize(i)
		    If mBytesTotal > 0 Then Post("progress", CType(mBytesDone * 1000 / mBytesTotal, Integer))
		    If PlanPhone(i) = PlanLocal(i) Then
		      Log("Sent: " + path)
		    Else
		      Log("Sent: " + PlanLocal(i) + " as " + path)
		    End If
		  Case "EXISTS"
		    mResult.Value(i) = "a file with that name appeared on the phone after the preview; it was not touched"
		    Log("Not sent, already on the phone now: " + path)
		  Case "ERR"
		    mLastErr = line.Middle(4 + path.Length + 1)
		    Log("  Problem sending " + path + ": " + mLastErr)
		  End Select
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function IsConnectionError(msg As String) As Boolean
		  Return msg.IndexOf("LIBUSB") >= 0 Or msg.IndexOf("connection") >= 0 Or msg.IndexOf("not open") >= 0 Or msg.IndexOf("stopped responding") >= 0 Or msg.IndexOf("Transport endpoint") >= 0
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function PhoneReachable() As Boolean
		  If IsDirect Then Return True // mtphelper reports drop-outs itself
		  Var output As String
		  Return RunCmd(TimeLimit(15) + "ls -A " + ShellQuote(PhonePath) + " >/dev/null", output) = 0
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function WaitForPhone() As Boolean
		  // Is the phone there? If not, release or remount it and wait, as backups do.
		  For tries As Integer = 1 To 6
		    If mCancel Then Return False
		    Var output As String
		    If IsDirect Then
		      Var code As Integer = RunCmd(TimeLimit(30) + ShellQuote(HelperExe) + " info", output)
		      If code = 0 And output.IndexOf("STORAGE|" + Storage) >= 0 Then
		        If tries > 1 Then Log("Phone reconnected.")
		        Return True
		      End If
		      If tries = 1 Then Log("  " + output.Trim.Left(300))
		      If ReleaseFromDesktop Then ForceReleasePhone
		    Else
		      If PhoneReachable Then
		        If tries > 1 Then Log("Phone reconnected.")
		        Return True
		      End If
		      If Method = "gomtpfs" Then
		        Var problem As String = MountGoMtpfs
		        If problem <> "" And tries = 1 Then Log("  " + problem)
		      Else
		        MountUri(MountUriFor(PhonePath))
		      End If
		    End If
		    Status("Waiting for the phone (" + tries.ToString + "/6): keep it unlocked, in 'File transfer' mode ...")
		    Me.Sleep(5000)
		  Next
		  Log("The phone did not come back. Plug it in, unlock it and restore again.")
		  Return False
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function ReadFreeSpace() As Boolean
		  Var output As String
		  If IsDirect Then
		    If RunCmd(TimeLimit(30) + ShellQuote(HelperExe) + " free " + ShellQuote(Storage), output) <> 0 Or Not output.BeginsWith("FREE|") Then Return False
		    PhoneFree = output.Trim.NthField("|", 2).ToInt64
		    PhoneCapacity = output.Trim.NthField("|", 3).ToInt64
		    Return True
		  End If
		  If RunCmd(TimeLimit(30) + "df -B1 --output=avail,size " + ShellQuote(PhonePath) + " | tail -1", output) <> 0 Then Return False
		  Var cols() As String
		  For Each w As String In output.Trim.Split(" ")
		    If w <> "" Then cols.Add(w)
		  Next
		  If cols.Count < 2 Or cols(1).ToInt64 <= 0 Then Return False
		  PhoneFree = cols(0).ToInt64
		  PhoneCapacity = cols(1).ToInt64
		  Return True
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function ReadPhone() As Boolean
		  // Lists every file on the phone: size by path, and path by name + size.
		  mPhoneSize = New Dictionary
		  mPhoneByNameSize = New Dictionary
		  PhoneFree = 0
		  PhoneCapacity = 0
		  Status("Reading what is on the phone ...")
		  If IsDirect And ReleaseFromDesktop Then ReleasePhoneFromDesktop
		  If Not WaitForPhone Then
		    Log("The phone is not available. Unlock it and choose 'File transfer' in its USB notification, then try again.")
		    Return False
		  End If
		  If Not ReadFreeSpace Then Log("  (The phone's free space could not be read.)")

		  Var output As String
		  Var code As Integer
		  If IsDirect Then
		    code = RunCmd(TimeLimit(3600) + ShellQuote(HelperExe) + " list " + ShellQuote(Storage) + " ''", output)
		  Else
		    // same as "mtphelper list ''": the whole phone except Android/ and hidden top-level folders.
		    // (The cd runs inside sh: "timeout cd" would run /usr/bin/cd in its own process and change nothing.)
		    Status("Reading what is on the phone (with this connection this can take a few minutes) ...")
		    Var script As String = "cd ""$1"" && find . -mindepth 1 \( -path './Android' -o -path './.*' \) -prune -o -type f -printf '%s|%T@|%P\n'"
		    code = RunCmd(TimeLimit(3600) + "sh -c " + ShellQuote(script) + " sh " + ShellQuote(PhonePath), output)
		  End If
		  If mCancel Then Return False
		  If code <> 0 Then
		    Log("Could not read the phone's files (exit code " + code.ToString + "): " + output.Trim.Right(300))
		    Return False
		  End If
		  Var n As Integer
		  For Each line As String In output.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		    Var p1 As Integer = line.IndexOf("|")
		    If p1 < 0 Then Continue
		    Var p2 As Integer = line.IndexOf(p1 + 1, "|")
		    If p2 < 0 Then Continue
		    Var path As String = line.Middle(p2 + 1)
		    While path.BeginsWith("/")
		      path = path.Middle(1)
		    Wend
		    If path = "" Then Continue
		    If PhoneFolder <> "" And path.BeginsWith(PhoneFolder + "/") Then FolderInUse = True
		    Var size As Int64 = line.Left(p1).ToInt64
		    mPhoneSize.Value(KeyFor(path)) = size
		    mPhoneByNameSize.Value(KeyFor(FileName(path).Lowercase + "|" + size.ToString)) = path
		    n = n + 1
		  Next
		  If PhoneCapacity > 0 Then
		    Log("Files on the phone: " + n.ToString + ". Free space: " + FormatBytes(PhoneFree) + ".")
		  Else
		    Log("Files on the phone: " + n.ToString + ".")
		  End If
		  Return True
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function CheckPhoneCopies(paths() As String) As Dictionary
		  // Which of these phone JPEGs look cut short? Returns their keys. Reads only 64 KB at each end.
		  Var cut As New Dictionary
		  If paths.Count = 0 Then Return cut
		  Status("Checking " + paths.Count.ToString + " photo(s) on the phone for damage ...")
		  Var output As String
		  If IsDirect Then
		    Var listFile As FolderItem = SpecialFolder.Temporary.Child("phonephotobackup-check-" + Format(System.Microseconds, "0") + ".txt")
		    WriteTextFile(listFile, String.FromArray(paths, EndOfLine.UNIX) + EndOfLine.UNIX)
		    Var code As Integer = RunCmd(TimeLimit(1800) + ShellQuote(HelperExe) + " check " + ShellQuote(Storage) + " < " + ShellQuote(listFile.NativePath), output)
		    CleanupTemp(listFile, Nil)
		    For Each line As String In output.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		      If line.BeginsWith("CUT|") Then
		        cut.Value(KeyFor(line.Middle(4))) = True
		      ElseIf line.BeginsWith("ERR|") Then
		        Log("  Could not check " + line.Middle(4).NthField("|", 1) + ": " + line.Middle(4).NthField("|", 2))
		      End If
		    Next
		    If code <> 0 And Not mCancel Then Log("  The damage check stopped early (exit code " + code.ToString + "); unchecked photos count as not damaged.")
		    Return cut
		  End If
		  // Mounted: copy the first and last 64 KB to temporary files (Xojo cannot open files on GVFS)
		  Var headF As FolderItem = SpecialFolder.Temporary.Child("phonephotobackup-head-" + Format(System.Microseconds, "0"))
		  Var tailF As FolderItem = SpecialFolder.Temporary.Child("phonephotobackup-tail-" + Format(System.Microseconds, "0"))
		  For Each rel As String In paths
		    If mCancel Then Exit
		    Var p As String = ShellQuote(PhonePath + "/" + rel)
		    If RunCmd(TimeLimit(120) + "head -c 65536 " + p + " > " + ShellQuote(headF.NativePath) + " && tail -c 65536 " + p + " > " + ShellQuote(tailF.NativePath), output) <> 0 Then
		      Log("  Could not check " + rel + ": " + output.Trim.Left(150))
		      Continue
		    End If
		    If CutShortBytes(ReadBytes(headF), ReadBytes(tailF)) Then cut.Value(KeyFor(rel)) = True
		  Next
		  CleanupTemp(headF, tailF)
		  Return cut
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function ReadBytes(f As FolderItem) As String
		  Try
		    Var bs As BinaryStream = BinaryStream.Open(f, False)
		    Var s As String = bs.Read(bs.Length)
		    bs.Close
		    Return s
		  Catch err As IOException
		    Return ""
		  End Try
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function CutShortBytes(head As String, tail As String) As Boolean
		  // FolderMerge's test: a complete JPEG has its end marker (FF D9) in its last 64 KB, unless the
		  // phone added data after it ("SEFT" at the end on Samsung; a MotionPhoto / MicroVideo marker
		  // near the start for motion photos, which can't be judged this way).
		  If tail.IndexOfBytes(ChrB(&hFF) + ChrB(&hD9)) >= 0 Or tail.RightBytes(4) = "SEFT" Then Return False
		  If head.IndexOfBytes("MotionPhoto") >= 0 Or head.IndexOfBytes("MicroVideo") >= 0 Then Return False
		  Return True
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function LooksCutShort(f As FolderItem) As Boolean
		  // CutShortBytes for a local file.
		  Try
		    Var size As Int64 = f.Length
		    Var bs As BinaryStream = BinaryStream.Open(f, False)
		    Var n As Int64 = Min(size, 65536)
		    bs.BytePosition = size - n
		    Var tail As String = bs.Read(n)
		    bs.BytePosition = 0
		    Var head As String = bs.Read(65536)
		    bs.Close
		    Return CutShortBytes(head, tail)
		  Catch err As IOException
		    Return False
		  End Try
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function Wanted(rel As String, matched As Dictionary) As Boolean
		  // Is this source file part of what the user chose to restore?
		  If Selection.Count = 0 Then
		    Return Not rel.BeginsWith("_Removed/", ComparisonOptions.CaseSensitive)
		  End If
		  For Each sel As String In Selection
		    Var s As String = sel
		    While s.EndsWith("/")
		      s = s.Left(s.Length - 1)
		    Wend
		    If rel.Compare(s, ComparisonOptions.CaseSensitive) = 0 Or rel.BeginsWith(s + "/", ComparisonOptions.CaseSensitive) Then
		      matched.Value(KeyFor(sel)) = True
		      Return True
		    End If
		  Next
		  Return False
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function FreePhoneName(rel As String, before As String, after As String) As String
		  // A free name next to rel on the phone: "x (2).jpg", "x (3).jpg" ... (before " (", after ")"),
		  // or "x.old.jpg", "x.old (2).jpg" ... (before ".old", after "").
		  Var folder As String = ""
		  Var name As String = rel
		  Var slash As Integer = LastPos(rel, "/")
		  If slash >= 0 Then
		    folder = rel.Left(slash + 1)
		    name = rel.Middle(slash + 1)
		  End If
		  Var stem As String = name
		  Var ext As String = ""
		  Var dot As Integer = LastPos(name, ".")
		  If dot > 0 Then
		    stem = name.Left(dot)
		    ext = name.Middle(dot)
		  End If
		  For n As Integer = 1 To 9999
		    Var candidate As String
		    If after = "" Then
		      // .old names
		      If n = 1 Then
		        candidate = folder + stem + before + ext
		      Else
		        candidate = folder + stem + before + " (" + n.ToString + ")" + ext
		      End If
		    Else
		      If n = 1 Then Continue
		      candidate = folder + stem + before + n.ToString + after + ext
		    End If
		    Var k As String = KeyFor(candidate)
		    If Not mPhoneSize.HasKey(k) And Not mPlanned.HasKey(k) Then Return candidate
		  Next
		  Return folder + stem + before + Format(System.Microseconds, "0") + after + ext
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Function LocalFile(i As Integer) As FolderItem
		  // The file in the folder being restored from, for plan row i.
		  Return JoinPath(SourceRoot, PlanSource(i))
		End Function
	#tag EndMethod

	#tag Method, Flags = &h0
		Shared Function CleanFolder(folder As String) As String
		  // A phone folder typed by the user: "/" separated, no leading or trailing "/", no empty, "." or
		  // ".." parts (so it always stays inside the phone's storage).
		  Var parts() As String
		  For Each part As String In folder.ReplaceAll("\", "/").Split("/")
		    part = part.Trim
		    If part = "" Or part = "." Or part = ".." Then Continue
		    parts.Add(part)
		  Next
		  Return String.FromArray(parts, "/")
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub AddPlan(rel As String, size As Int64, kind As String, note As String)
		  PlanLocal.Add(rel)
		  PlanPhone.Add(rel)
		  PlanSize.Add(size)
		  PlanKind.Add(kind)
		  PlanAction.Add(kind)
		  PlanNote.Add(note)
		  PlanOld.Add("")
		  PlanPhoneCut.Add(False)
		  PlanLocalCut.Add(False)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub LogCount(counts As Dictionary, bytes As Dictionary, action As String, label As String)
		  If Not counts.HasKey(action) Then Return
		  Log("  " + counts.Value(action).IntegerValue.ToString + " file(s), " + FormatBytes(bytes.Value(action).Int64Value) + ": " + label)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function ClashText() As String
		  Select Case ClashChoice
		  Case "keepboth"
		    Return "keep both (send under a new name such as 'name (2).jpg')"
		  Case "damaged"
		    Return "replace only where the phone's copy looks cut short (the old copy is renamed .old, never deleted)"
		  Case "ask"
		    Return "ask for each one"
		  Else
		    Return "skip all"
		  End Select
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function IsJpeg(rel As String) As Boolean
		  Var n As String = rel.Lowercase
		  Return n.EndsWith(".jpg") Or n.EndsWith(".jpeg")
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function LastPos(s As String, find As String) As Integer
		  // Position of the last find in s (0-based), or -1. Xojo 2025r2 has no String.LastIndexOf.
		  Var pos As Integer = -1
		  Var p As Integer = s.IndexOf(find)
		  While p >= 0
		    pos = p
		    p = s.IndexOf(p + 1, find)
		  Wend
		  Return pos
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function KeyFor(rel As String) As String
		  // Xojo Dictionary string keys are case-insensitive, but phone and Linux file names are not.
		  Return EncodeHex(rel.ConvertEncoding(Encodings.UTF8))
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function RunCmd(cmd As String, ByRef output As String) As Integer
		  // Runs a shell command without freezing the window, honouring Stop. Output goes to a temporary
		  // file and the exit code to a second file written last (see BackupJob.RunCmd). With mStream set,
		  // helper output lines are handed to PushLine as they arrive.
		  mCmdCounter = mCmdCounter + 1
		  Var stem As String = "phonephotobackup-restore-" + Format(System.Microseconds, "0") + "-" + mCmdCounter.ToString
		  Var outFile As FolderItem = SpecialFolder.Temporary.Child(stem + ".out")
		  Var doneFile As FolderItem = SpecialFolder.Temporary.Child(stem + ".done")

		  Var sh As New Shell
		  sh.ExecuteMode = Shell.ExecuteModes.Asynchronous
		  sh.Execute("( " + cmd + " ) > " + ShellQuote(outFile.NativePath) + " 2>&1; echo $? > " + ShellQuote(doneFile.NativePath))

		  Var notRunningSince As Double = 0
		  Var lastStream As Double = 0
		  Do
		    sh.Poll
		    If doneFile.Exists Then Exit
		    If mCancel Then
		      sh.Close
		      If IsDirect Then
		        Var killer As New Shell
		        killer.Execute("pkill -f " + ShellQuote(HelperExe + " ") + " 2>/dev/null; true")
		      End If
		      output = ""
		      CleanupTemp(outFile, doneFile)
		      Return -1
		    End If
		    If Not sh.IsRunning Then
		      If notRunningSince = 0 Then notRunningSince = System.Microseconds
		      If System.Microseconds - notRunningSince > 10000000 Then
		        output = "The command did not finish properly: " + cmd
		        CleanupTemp(outFile, doneFile)
		        Return -2
		      End If
		    End If
		    If mStream And System.Microseconds - lastStream > 300000 Then
		      lastStream = System.Microseconds
		      StreamLines(ReadTextFile(outFile), False)
		    End If
		    Me.Sleep(50)
		  Loop
		  Me.Sleep(50) // let the exit-code line finish being written

		  output = ReadTextFile(outFile)
		  If mStream Then StreamLines(output, True)
		  Var codeText As String = ReadTextFile(doneFile).Trim
		  CleanupTemp(outFile, doneFile)
		  If codeText = "" Then Return -2
		  Return codeText.ToInteger
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub StreamLines(text As String, finished As Boolean)
		  // Hands complete lines not seen before to PushLine (the last piece may still be being written).
		  Var lines() As String = text.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		  Var last As Integer = lines.LastIndex - 1
		  If finished And lines(lines.LastIndex) <> "" Then last = lines.LastIndex
		  For k As Integer = mStreamLines To last
		    PushLine(lines(k))
		  Next
		  If last + 1 > mStreamLines Then mStreamLines = last + 1
		End Sub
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
		Private Sub WriteTextFile(f As FolderItem, text As String)
		  Var ts As TextOutputStream = TextOutputStream.Create(f)
		  ts.Encoding = Encodings.UTF8
		  ts.Write(text)
		  ts.Close
		End Sub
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
		BytesToSend As Int64
	#tag EndProperty

	#tag Property, Flags = &h0
		ClashChoice As String = "skip"
	#tag EndProperty

	#tag Property, Flags = &h0
		FailedCount As Integer
	#tag EndProperty

	#tag Property, Flags = &h0
		HelperExe As String
	#tag EndProperty

	#tag Property, Flags = &h0
		Method As String = "direct"
	#tag EndProperty

	#tag Property, Flags = &h0
		Mode As String = "plan"
	#tag EndProperty

	#tag Property, Flags = &h0
		PhoneCapacity As Int64
	#tag EndProperty

	#tag Property, Flags = &h0
		PhoneFree As Int64
	#tag EndProperty

	#tag Property, Flags = &h0
		PhonePath As String
	#tag EndProperty

	#tag Property, Flags = &h0
		PlanAction() As String
	#tag EndProperty

	#tag Property, Flags = &h0
		PlanKind() As String
	#tag EndProperty

	#tag Property, Flags = &h0
		FolderInUse As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		PhoneFolder As String
	#tag EndProperty

	#tag Property, Flags = &h0
		PlanLocal() As String
	#tag EndProperty

	#tag Property, Flags = &h0
		PlanSource() As String
	#tag EndProperty

	#tag Property, Flags = &h0
		PlanLocalCut() As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		Planned As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		PlanNote() As String
	#tag EndProperty

	#tag Property, Flags = &h0
		PlanOld() As String
	#tag EndProperty

	#tag Property, Flags = &h0
		PlanPhone() As String
	#tag EndProperty

	#tag Property, Flags = &h0
		PlanPhoneCut() As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		PlanSize() As Int64
	#tag EndProperty

	#tag Property, Flags = &h0
		Ready As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		Selection() As String
	#tag EndProperty

	#tag Property, Flags = &h0
		SentCount As Integer
	#tag EndProperty

	#tag Property, Flags = &h0
		SourceRoot As FolderItem
	#tag EndProperty

	#tag Property, Flags = &h0
		SpaceOK As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		Storage As String
	#tag EndProperty

	#tag Property, Flags = &h0
		VerifyAfter As Boolean = True
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mBytesDone As Int64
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
		Private mLastErr As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPhoneByNameSize As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPhoneSize As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPlanned As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mResult As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mSendIndex As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mStream As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mStreamLines As Integer
	#tag EndProperty


	#tag Constant, Name = kMinSpare, Type = Number, Dynamic = False, Default = \"1073741824", Scope = Private
	#tag EndConstant


End Class
#tag EndClass
