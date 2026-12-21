#tag DesktopWindow
Begin DesktopWindow FolderPickWindow
   Backdrop        =   0
   BackgroundColor =   &cFFFFFF
   Composite       =   False
   DefaultLocation =   1
   FullScreen      =   False
   HasBackgroundColor=   False
   HasCloseButton  =   True
   HasFullScreenButton=   False
   HasMaximizeButton=   True
   HasMinimizeButton=   False
   HasTitleBar     =   True
   Height          =   600
   ImplicitInstance=   False
   MacProcID       =   0
   MaximumHeight   =   32000
   MaximumWidth    =   32000
   MenuBar         =   0
   MenuBarVisible  =   False
   MinimumHeight   =   400
   MinimumWidth    =   720
   Resizeable      =   True
   Title           =   "Choose a Folder"
   Type            =   1
   Visible         =   True
   Width           =   920
End
#tag EndDesktopWindow

#tag WindowCode
	#tag Event
		Function CancelClosing(appQuitting As Boolean) As Boolean
		  // Never cut off mtphelper in the middle of a request (the phone then stops answering until it is
		  // replugged): wait for it to finish, then close.
		  If mShell <> Nil And mMethod = "direct" And mOnPhone Then
		    mClosing = True
		    btnChoose.Enabled = False
		    lblChoice.Text = "Finishing reading the phone ..."
		    Return True
		  End If
		  If mShell <> Nil Then mShell.Close
		  If mTimer <> Nil Then mTimer.RunMode = Timer.RunModes.Off
		  mShell = Nil
		  RemoveOutput
		  Return False
		End Function
	#tag EndEvent

	#tag Event
		Sub Opening()
		  // Built in code, like the other windows. Folders on the left, what is inside the selected one on the
		  // right. Used for three jobs: SetupPhone (where to restore to), SetupBackup (phone folders to back
		  // up) and SetupLocal (folders inside the backup being restored).
		  mCache = New Dictionary
		  mNewFolders = New Dictionary
		  
		  lblPath = MakeLabel("", 20, 14, 255)
		  lblPath.Bold = True
		  btnUp = MakeButton("Up", 280, 9, 80)
		  btnUp.Tooltip = "Go to the folder above."
		  AddHandler btnUp.Pressed, WeakAddressOf UpPressed
		  lstFolders = New DesktopListBox
		  lstFolders.HasVerticalScrollbar = True
		  Place(lstFolders, 20, 48, 340, 414, False, True)
		  lstFolders.ColumnCount = 1
		  lstFolders.HasHeader = False
		  lstFolders.DefaultRowHeight = 26 // made in code, the row height is 0 on Linux unless set
		  AddHandler lstFolders.SelectionChanged, WeakAddressOf FolderSelected
		  AddHandler lstFolders.DoublePressed, WeakAddressOf FolderOpened
		  
		  lblInside = MakeLabel("", 376, 14, 524)
		  lblInside.LockRight = True
		  lstInside = New DesktopListBox
		  lstInside.HasVerticalScrollbar = True
		  Place(lstInside, 376, 48, 524, 414, True, True)
		  lstInside.ColumnCount = 3
		  lstInside.HasHeader = True
		  lstInside.HeaderAt(0) = "Inside"
		  lstInside.HeaderAt(1) = "Size"
		  lstInside.HeaderAt(2) = "Date"
		  lstInside.ColumnWidths = "*,85,140"
		  lstInside.DefaultRowHeight = 24
		  AddHandler lstInside.DoublePressed, WeakAddressOf InsidePressed
		  AddHandler lstInside.SelectionChanged, WeakAddressOf InsideSelected
		  
		  lblNew = MakeLabel("New folder:", 20, 480, 90)
		  txtNew = New DesktopTextField
		  txtNew.HasBorder = True // made in code it has no outline in some themes (GNOME)
		  Place(txtNew, 115, 474, 155, 32, False, False) // 32 high: many themes draw text boxes that tall
		  btnNew = MakeButton("Add", 280, 474, 80)
		  btnNew.Tooltip = "Add a new folder inside the folder shown above. It is made on the phone when the files are sent."
		  AddHandler btnNew.Pressed, WeakAddressOf NewPressed
		  lblHint = MakeLabel("Double-click a folder to look inside, or a picture to see it.", 376, 480, 524)
		  lblHint.FontSize = 11
		  lblHint.TextColor = &c808080
		  lblChoice = MakeLabel("", 20, 520, 555)
		  lblChoice.Multiline = True // two or three lines beside the buttons: some messages are long
		  lblChoice.Height = 70
		  lblChoice.LockRight = True
		  btnChoose = MakeButton("Choose This Folder", 590, 554, 180)
		  AddHandler btnChoose.Pressed, WeakAddressOf ChoosePressed
		  Var b As DesktopButton = MakeButton("Cancel", 780, 554, 120)
		  AddHandler b.Pressed, WeakAddressOf CancelPressed
		  For Each c As DesktopButton In Array(btnChoose, b)
		    c.LockLeft = False
		    c.LockRight = True
		  Next
		  For Each c As DesktopUIControl In Array(DesktopUIControl(lblNew), txtNew, btnNew, lblHint, lblChoice, btnChoose, b)
		    c.LockTop = False
		    c.LockBottom = True
		  Next
		  
		  mTimer = New Timer
		  mTimer.Period = 60
		  AddHandler mTimer.Action, WeakAddressOf ReadTick
		End Sub
	#tag EndEvent


	#tag Method, Flags = &h0
		Sub SetupPhone(method As String, phoneTag As String, helper As String, current As String)
		  // Where on the phone to restore to: one folder, existing or new, starting next to the one in the box.
		  mOnPhone = True
		  mMethod = method
		  mPhoneTag = phoneTag
		  mHelper = helper
		  Self.Title = "Choose a Folder on the Phone"
		  GoToFolder(ParentOf(current), LastPart(current))
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub SetupBackup(method As String, phoneTag As String, helper As String, already() As String)
		  // The phone folders to back up. The list starts with already() (the folders backed up now), or the
		  // usual three if there are none; Chosen is the whole new list.
		  mOnPhone = True
		  mForBackup = True
		  mMethod = method
		  mPhoneTag = phoneTag
		  mHelper = helper
		  For Each f As String In already
		    mAlready.Add(f)
		  Next
		  Self.Title = "Choose Phone Folders to Back Up"
		  AllowSeveral
		  BuildBackupList
		  If mAlready.Count = 0 Then DefaultsPressed(Nil)
		  FillBackupList("")
		  Var args As String = System.CommandLine
		  Var tp As Integer = args.IndexOf("--show-path=") // window test: start with this folder selected
		  If tp >= 0 Then
		    Var test As String = args.Middle(tp + 12).NthField(" ", 1)
		    GoToFolder(ParentOf(test), LastPart(test))
		    Return
		  End If
		  GoToFolder("", "")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub SetupLocal(root As FolderItem)
		  // Folders inside the backup being restored; several can be chosen at once.
		  mOnPhone = False
		  mRoot = root
		  Self.Title = "Choose Folders to Restore"
		  AllowSeveral
		  GoToFolder("", "")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub AllowSeveral()
		  lstFolders.RowSelectionType = DesktopListBox.RowSelectionTypes.Multiple
		  lblNew.Visible = False
		  txtNew.Visible = False
		  btnNew.Visible = False
		  btnChoose.Caption = "Add to the List"
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub BuildBackupList()
		  // Below the phone's folders: the list of folders to back up, with Add, Remove and Defaults.
		  lstFolders.Height = lstFolders.Height - 160
		  btnAdd = MakeButton("Add", 20, 310, 106)
		  btnAdd.Tooltip = "Back up the folder(s) selected above, or the single file selected on the right."
		  AddHandler btnAdd.Pressed, WeakAddressOf AddPressed
		  btnRemove = MakeButton("Remove", 137, 310, 106)
		  btnRemove.Tooltip = "Stop backing up the folder(s) selected below. Photos already backed up are kept."
		  AddHandler btnRemove.Pressed, WeakAddressOf RemovePressed
		  btnDefaults = MakeButton("Defaults", 254, 310, 106)
		  btnDefaults.Tooltip = "Back up the usual three: DCIM, Pictures and Movies."
		  AddHandler btnDefaults.Pressed, WeakAddressOf DefaultsPressed
		  Var l As DesktopLabel = MakeLabel("Will be backed up:", 20, 350, 340)
		  l.Bold = True
		  lstBackup = New DesktopListBox
		  lstBackup.HasVerticalScrollbar = True
		  Place(lstBackup, 20, 376, 340, 136, False, False)
		  lstBackup.ColumnCount = 1
		  lstBackup.HasHeader = False
		  lstBackup.DefaultRowHeight = 26
		  lstBackup.RowSelectionType = DesktopListBox.RowSelectionTypes.Multiple
		  AddHandler lstBackup.SelectionChanged, WeakAddressOf BackupSelected
		  For Each c As DesktopUIControl In Array(DesktopUIControl(btnAdd), btnRemove, btnDefaults, l, lstBackup)
		    c.LockTop = False
		    c.LockBottom = True
		  Next
		  btnChoose.Caption = "Use This List"
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub FillBackupList(message As String)
		  // Shows mAlready (the folders to back up) and marks them in the list of the phone's folders.
		  lstBackup.RemoveAllRows
		  For Each f As String In mAlready
		    If f.BeginsWith("file:") Then
		      lstBackup.AddRow(f.Middle(5) + If(IsMediaFile(f), "   (one file)", "   (not a photo or video)"))
		    Else
		      lstBackup.AddRow(f)
		    End If
		    lstBackup.RowTagAt(lstBackup.LastAddedRowIndex) = f
		  Next
		  For row As Integer = 0 To lstFolders.LastRowIndex
		    Var name As String = lstFolders.RowTagAt(row).StringValue
		    Var owner As String = OwnerInBackup(Joined(mFolder, name))
		    lstFolders.CellTextAt(row, 0) = name + If(owner = "", "", If(owner = Joined(mFolder, name), "   (in the list)", "   (part of " + owner + ")"))
		  Next
		  mMessage = message
		  UpdateBackupButtons
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub UpdateBackupButtons()
		  Var canAdd As Boolean
		  For row As Integer = 0 To lstFolders.LastRowIndex
		    If lstFolders.RowSelectedAt(row) And Not InBackup(Joined(mFolder, lstFolders.RowTagAt(row).StringValue)) Then canAdd = True
		  Next
		  If mAddFile <> "" Then canAdd = Not FileInBackup(mAddFile)
		  btnAdd.Caption = If(mAddFile <> "", "Add File", "Add")
		  btnAdd.Enabled = canAdd
		  btnRemove.Enabled = lstBackup.SelectedRowCount > 0
		  btnChoose.Enabled = mAlready.Count > 0
		  lblChoice.Text = mMessage
		  // After a change the message says what changed; say what to do next as well, or the
		  // instructions are gone until something else is clicked.
		  If mMessage.BeginsWith("Added ") Or mMessage.BeginsWith("Removed ") Or mMessage.BeginsWith("Back to ") Then
		    lblChoice.Text = mMessage + " " + If(mAlready.Count = 0, "Add at least one folder to back up.", "Add or remove more files/folders, or click Use This List.")
		  End If
		  If mMessage = "" Then lblChoice.Text = If(mAlready.Count = 0, "Add at least one folder to back up.", "Click a folder to see what is in it. To change the list, first remove any files/folders you do not require from 'Will be backed up', then add the files/folders you want. Then click Use This List.")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function FileInBackup(rel As String) As Boolean
		  // Is this single file on the list already, itself or through a pattern?
		  For Each f As String In mAlready
		    If f.BeginsWith("file:") And ParentOf(f.Middle(5)) = ParentOf(rel) And MatchesPattern(LastPart(rel), LastPart(f)) Then Return True
		  Next
		  Return IsMediaFile(LastPart(rel)) And InBackup(rel) // photos and videos in a listed folder are copied anyway
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub InsideSelected(sender As DesktopListBox)
		  // Backup only: a file selected on the right can be added on its own.
		  If Not mForBackup Then Return
		  Var was As String = mAddFile
		  mAddFile = ""
		  Var row As Integer = lstInside.SelectedRowIndex
		  If row >= 0 Then
		    Var tag As String = lstInside.RowTagAt(row).StringValue
		    If tag.BeginsWith("f|") And mShow <> "" Then mAddFile = tag.Middle(2)
		  End If
		  If mAddFile = "" And was = "" Then Return
		  mMessage = ""
		  If mAddFile <> "" Then
		    Var name As String = LastPart(mAddFile)
		    If FileInBackup(mAddFile) Then
		      mMessage = name + " is backed up already."
		    ElseIf IsMediaFile(name) Then
		      mMessage = "Click Add File to back up just " + name + "."
		    Else
		      mMessage = name + " is not a photo or video. Click Add File to back it up as well."
		    End If
		  End If
		  UpdateBackupButtons
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function PatternFor(name As String) As String
		  // For a name with a date or number in it, a pattern that newer copies fit too:
		  // Notes_2026-11-18-1329.db -> Notes_*.db. "" if there is nothing sensible.
		  Var ext As String = ""
		  Var stem As String = name
		  If name.CountFields(".") > 1 Then
		    ext = "." + name.NthField(".", name.CountFields("."))
		    stem = name.Left(name.Length - ext.Length)
		  End If
		  Var first As Integer = -1
		  Var last As Integer = -1
		  For i As Integer = 0 To stem.Length - 1
		    If IsNumeric(stem.Middle(i, 1)) Then
		      If first < 0 Then first = i
		      last = i
		    End If
		  Next
		  If first < 3 Then Return "" // no number, or too little in front of it to tell the files apart
		  Return stem.Left(first) + "*" + stem.Middle(last + 1) + ext
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub AddOneFile(rel As String)
		  // Adds a single file, after a reminder if it is not a photo or video.
		  Var name As String = LastPart(rel)
		  Var item As String = rel
		  If rel.IndexOf(",") >= 0 Or rel.IndexOf("*") >= 0 Then
		    FillBackupList("'" + name + "' can't be added: its name or folder has a comma or * in it.")
		    Return
		  End If
		  If Not IsMediaFile(name) Then
		    Var pattern As String = PatternFor(name)
		    Var d As New MessageDialog
		    d.Title = "Not a Photo or Video"
		    d.IconType = MessageDialog.IconTypes.Caution
		    d.Message = "'" + name + "' is not a photo or video. Back it up as well?"
		    d.Explanation = "It will be copied with every backup, even with 'photos and videos only' ticked. Nothing else in " + ParentOf(rel) + " is copied." + EndOfLine + EndOfLine + _
		    "The backup folder is not encrypted: anyone who can open it can open or copy this file. Keep it somewhere safe if the file is private."
		    d.ActionButton.Caption = "Add This File"
		    d.CancelButton.Visible = True
		    If pattern <> "" Then
		      d.Explanation = d.Explanation + EndOfLine + EndOfLine + "The name has a date or number in it. Choose 'Add Newer Copies Too' to back up every file in that folder named " + pattern + "."
		      d.AlternateActionButton.Visible = True
		      d.AlternateActionButton.Caption = "Add Newer Copies Too"
		    End If
		    Var pressed As MessageDialogButton = d.ShowModal(Self)
		    If pressed = d.AlternateActionButton And pattern <> "" Then
		      item = ParentOf(rel) + "/" + pattern
		    ElseIf pressed <> d.ActionButton Then
		      Return
		    End If
		  End If
		  mAlready.Add("file:" + item)
		  FillBackupList("Added " + item + If(IsMediaFile(name), ".", " (not a photo or video)."))
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub AddPressed(sender As DesktopButton)
		  If mAddFile <> "" Then
		    AddOneFile(mAddFile)
		    Return
		  End If
		  Var added() As String
		  Var problem As String
		  For row As Integer = 0 To lstFolders.LastRowIndex
		    If Not lstFolders.RowSelectedAt(row) Then Continue
		    Var rel As String = Joined(mFolder, lstFolders.RowTagAt(row).StringValue)
		    Var owner As String = OwnerInBackup(rel)
		    If owner = rel Then
		      problem = "'" + rel + "' is already in the list."
		      Continue
		    ElseIf owner <> "" Then
		      // Silently ignoring this confused a tester: say why, and what to do instead.
		      problem = "'" + rel + "' is already backed up as part of '" + owner + "'. To back up only '" + rel + "', first remove '" + owner + "' from the list, then add '" + rel + "'."
		      Continue
		    End If
		    If rel.IndexOf(",") >= 0 Then
		      problem = "'" + rel + "' can't be added: the list is comma separated."
		      Continue
		    End If
		    // a folder takes the place of any of its own subfolders in the list
		    For i As Integer = mAlready.LastIndex DownTo 0
		      If mAlready(i).BeginsWith(rel + "/") Then mAlready.RemoveAt(i)
		    Next
		    mAlready.Add(rel)
		    added.Add(rel)
		  Next
		  If problem = "" And added.Count > 0 Then problem = "Added " + String.FromArray(added, ", ") + "."
		  FillBackupList(problem)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub RemovePressed(sender As DesktopButton)
		  // Only the list changes: what is already in the backup folder stays there.
		  Var removed() As String
		  For row As Integer = lstBackup.LastRowIndex DownTo 0
		    If Not lstBackup.RowSelectedAt(row) Then Continue
		    removed.AddAt(0, mAlready(row).ReplaceAll("file:", ""))
		    mAlready.RemoveAt(row)
		  Next
		  If removed.Count > 0 Then FillBackupList("Removed " + String.FromArray(removed, ", ") + " from the list. Files already backed up are kept.")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub DefaultsPressed(sender As DesktopButton)
		  mAlready.ResizeTo(-1)
		  mAlready.Add("DCIM")
		  mAlready.Add("Pictures")
		  mAlready.Add("Movies")
		  FillBackupList(If(sender = Nil, "", "Back to the usual three folders."))
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub BackupSelected(sender As DesktopListBox)
		  // Show on the right what is in the folder selected in the backup list.
		  If lstBackup.SelectedRowIndex >= 0 Then
		    mMessage = ""
		    mShow = lstBackup.RowTagAt(lstBackup.SelectedRowIndex).StringValue
		    If mShow.BeginsWith("file:") Then mShow = ParentOf(mShow.Middle(5))
		  End If
		  UpdateBackupButtons
		  Pump
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub GoToFolder(folder As String, selectName As String)
		  mNavPending = True
		  mNavTo = folder
		  mNavSelect = selectName
		  Pump
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub Pump()
		  // One read at a time (the phone allows only one connection). A folder being opened goes first, then a
		  // picture to show, then the contents of the selected folder. Called again whenever a read finishes.
		  If mClosing Then Return
		  If mNavPending Then
		    If Not mCache.HasKey(KeyOf(mNavTo)) Then
		      // Until the list is there, "this folder" would mean the old one: no adding or choosing yet.
		      btnNew.Enabled = False
		      If Not mForBackup Then btnChoose.Enabled = False
		      If mShell <> Nil Then Return
		      lblChoice.Text = "Reading " + If(mNavTo = "", If(mOnPhone, "the phone", "the folder"), mNavTo) + " ..."
		      StartRead(mNavTo)
		      Return
		    End If
		    // read already: shown at once, even while something else is being read (so a new folder never waits)
		    mNavPending = False
		    FillFolders
		    mHasList = True
		    btnNew.Enabled = True
		  End If
		  If mShell <> Nil Then
		    If mShow <> mShown Or Not mIsShown Then
		      lstInside.RemoveAllRows
		      lblInside.Text = "Reading " + mShow + " ..."
		      mIsShown = False
		    End If
		    Return
		  End If
		  If mViewRel <> "" Then
		    StartView
		    Return
		  End If
		  If mShow = mShown And mIsShown Then Return
		  If mCache.HasKey(KeyOf(mShow)) Then
		    FillInside
		  Else
		    lstInside.RemoveAllRows
		    lblInside.Text = "Reading " + mShow + " ..."
		    StartRead(mShow)
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub StartRead(folder As String)
		  // Lists one folder in the background: "d|0|0|name" or "f|size|time|name" lines.
		  mReading = folder
		  Var cmd As String
		  If Not mOnPhone Or mMethod = "mtp" Or mMethod = "gomtpfs" Then
		    Var top As String = TopPath
		    // a folder that is not there is simply empty (a new one), as long as the phone itself can be read
		    Var script As String = "[ -d ""$2"" ] || exit 1; [ -d ""$1"" ] || { echo NO_SUCH_FOLDER; exit 0; }; " + _
		    "find ""$1"" -mindepth 1 -maxdepth 1 -not -name '.*' -printf '%y|%s|%T@|%f\n'"
		    cmd = TimeLimit(600) + "sh -c " + ShellQuote(script) + " sh " + ShellQuote(top + If(folder = "", "", "/" + folder)) + " " + ShellQuote(top)
		  ElseIf mMethod = "adb" Then
		    Var dir As String = "/sdcard/" + If(folder = "", "", folder + "/")
		    Var remoteCmd As String = "find " + ShellQuote(dir) + " -mindepth 1 -maxdepth 1 -not -name '.*' -exec stat -c '%F|%s|%Y|%n' {} +"
		    cmd = TimeLimit(120) + ShellQuote(AdbExePath) + " -s " + ShellQuote(mPhoneTag.Middle(4)) + " shell " + ShellQuote(remoteCmd)
		  Else
		    If ReleaseFromDesktop Then ReleasePhoneFromDesktop
		    cmd = TimeLimit(300) + ShellQuote(mHelper) + " browse " + ShellQuote(mPhoneTag.Middle(7)) + " " + ShellQuote(folder)
		  End If
		  Launch(cmd, "list")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub Launch(cmd As String, kind As String)
		  // Runs cmd in the background with its output in a file; ReadTick picks the result up.
		  mKind = kind
		  mOut = SpecialFolder.Temporary.Child("phonephotobackup-browse-" + Format(System.Microseconds, "0") + ".txt")
		  mShell = New Shell
		  mShell.ExecuteMode = Shell.ExecuteModes.Asynchronous
		  mShell.Execute("sh -c " + ShellQuote("{ " + cmd + " ; } > " + ShellQuote(mOut.NativePath) + " 2>/dev/null; echo ""EXIT|$?"" >> " + ShellQuote(mOut.NativePath)))
		  mTimer.RunMode = Timer.RunModes.Multiple
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ReadTick(sender As Timer)
		  If mShell = Nil Then
		    mTimer.RunMode = Timer.RunModes.Off
		    Return
		  End If
		  If mShell.IsRunning Then Return
		  mTimer.RunMode = Timer.RunModes.Off
		  mShell = Nil
		  Var text As String
		  Try
		    Var ts As TextInputStream = TextInputStream.Open(mOut)
		    ts.Encoding = Encodings.UTF8
		    text = ts.ReadAll
		    ts.Close
		  Catch err As IOException
		  End Try
		  RemoveOutput
		  If mClosing Then
		    mClosing = False
		    Self.Close
		    Return
		  End If
		  Var ok As Boolean = text.IndexOf("EXIT|0") >= 0
		  If mKind = "view" Then
		    ShowFetched
		    Pump
		    Return
		  End If
		  If Not ok And mOnPhone And mMethod = "direct" And ReleaseFromDesktop And Not mRetried Then
		    mRetried = True // once: take the phone back from the desktop and try again
		    ForceReleasePhone
		    Pump
		    Return
		  End If
		  mRetried = False
		  If ok Then
		    mCache.Value(KeyOf(mReading)) = text
		    Pump
		    Return
		  End If
		  // Could not be read: say so and stop asking for it.
		  Var problem As String = If(mOnPhone, "Could not read the phone. Unlock it, check it is set to File transfer, and try again.", "Could not read that folder.")
		  If If(mNavPending, mNavTo, mShow) <> mReading Then
		    Pump // it was for a folder no longer wanted
		    Return
		  End If
		  If mNavPending Then
		    mNavPending = False
		    If lblPath.Text = "" Then ShowPath
		    If mHasList Then ShowChoice // back to the folder still shown
		    btnNew.Enabled = mHasList
		    lblChoice.Text = problem
		  Else
		    lblInside.Text = problem
		    mShown = mShow
		    mIsShown = True
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub RemoveOutput()
		  If mOut = Nil Then Return
		  Try
		    If mOut.Exists Then mOut.Remove
		  Catch err As IOException
		  End Try
		  mOut = Nil
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ReadLines(folder As String, kind As String, names() As String, sizes() As Int64, times() As Double)
		  // Takes the folders (kind "d") or files ("f") of a folder out of the saved listing.
		  For Each line As String In mCache.Value(KeyOf(folder)).StringValue.ReplaceLineEndings(EndOfLine.UNIX).Split(EndOfLine.UNIX)
		    Var p1 As Integer = line.IndexOf("|")
		    If p1 < 0 Then Continue
		    Var p2 As Integer = line.IndexOf(p1 + 1, "|")
		    If p2 < 0 Then Continue
		    Var p3 As Integer = line.IndexOf(p2 + 1, "|")
		    If p3 < 0 Then Continue
		    Var isDir As Boolean = line.Left(p1) = "d" Or line.Left(p1) = "directory"
		    If isDir <> (kind = "d") Then Continue
		    Var name As String = line.Middle(p3 + 1)
		    If mMethod = "adb" And mOnPhone Then name = LastPart(name) // adb gives the full path
		    If folder = "" And isDir And (name = If(mOnPhone, "Android", "_Removed")) Then Continue
		    names.Add(name)
		    sizes.Add(line.Middle(p1 + 1, p2 - p1 - 1).ToInt64)
		    times.Add(line.Middle(p2 + 1, p3 - p2 - 1).ToDouble)
		  Next
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub FillFolders()
		  // The left list: the folders inside mNavTo, with mNavSelect selected.
		  Var names() As String
		  Var sizes() As Int64
		  Var times() As Double
		  ReadLines(mNavTo, "d", names, sizes, times)
		  mFolder = mNavTo
		  Var isNew As New Dictionary
		  If mOnPhone And Not mForBackup Then
		    // a folder in the box that is not on the phone yet is shown as a new one
		    If mNavSelect <> "" And Not HasName(names, mNavSelect) Then
		      mNewFolders.Value(Joined(mFolder, mNavSelect)) = True
		      mCache.Value(KeyOf(Joined(mFolder, mNavSelect))) = "" // not on the phone yet, so nothing to read
		    End If
		    For Each entry As DictionaryEntry In mNewFolders
		      Var path As String = entry.Key.StringValue
		      If ParentOf(path) = mFolder And Not HasName(names, LastPart(path)) Then
		        names.Add(LastPart(path))
		        isNew.Value(LastPart(path)) = True
		      End If
		    Next
		  End If
		  names.Sort
		  mFilling = True
		  lstFolders.RemoveAllRows
		  For Each name As String In names
		    Var note As String = ""
		    If isNew.HasKey(name) Then note = "   (new)"
		    If mForBackup And InBackup(Joined(mFolder, name)) Then note = "   (in the list)"
		    lstFolders.AddRow(name + note)
		    lstFolders.RowTagAt(lstFolders.LastAddedRowIndex) = name
		    If mNavSelect <> "" And name = mNavSelect Then lstFolders.SelectedRowIndex = lstFolders.LastAddedRowIndex
		  Next
		  mFilling = False
		  ShowPath
		  ShowChoice
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub FillInside()
		  // The right list: what is in the selected folder, folders first, then files with the newest first.
		  mShown = mShow
		  mIsShown = True
		  mAddFile = ""
		  lstInside.RemoveAllRows
		  Var names() As String
		  Var sizes() As Int64
		  Var times() As Double
		  ReadLines(mShow, "d", names, sizes, times)
		  names.Sort
		  For Each name As String In names
		    lstInside.AddRow(name + "/", "folder", "")
		    lstInside.RowTagAt(lstInside.LastAddedRowIndex) = "d|" + Joined(mShow, name)
		  Next
		  Var folderCount As Integer = names.Count
		  names.ResizeTo(-1)
		  sizes.ResizeTo(-1)
		  times.ResizeTo(-1)
		  ReadLines(mShow, "f", names, sizes, times)
		  times.SortWith(names, sizes)
		  Var total As Double
		  Var zone As TimeZone = TimeZone.Current
		  For i As Integer = names.LastIndex DownTo 0
		    total = total + sizes(i)
		    Var when As String = ""
		    If times(i) > 0 Then
		      Var d As New DateTime(times(i), zone)
		      when = d.SQLDateTime.Left(16)
		    End If
		    lstInside.AddRow(names(i), FormatBytes(sizes(i)), when)
		    lstInside.RowTagAt(lstInside.LastAddedRowIndex) = "f|" + Joined(mShow, names(i))
		  Next
		  Var s As String = If(mShow = "", If(mOnPhone, "Phone", "Backup folder"), mShow) + ":  "
		  If names.Count = 0 And folderCount = 0 Then
		    s = s + "empty"
		  Else
		    If names.Count > 0 Then s = s + names.Count.ToString + If(names.Count = 1, " file, ", " files, ") + FormatBytes(total)
		    If names.Count > 0 And folderCount > 0 Then s = s + "  +  "
		    If folderCount > 0 Then s = s + folderCount.ToString + If(folderCount = 1, " folder", " folders")
		  End If
		  lblInside.Text = s
		  If names.Count > 0 And System.CommandLine.IndexOf("--show-view") >= 0 Then
		    lstInside.SelectedRowIndex = folderCount // window test: show the newest file
		    Timer.CallLater(100, AddressOf TestView)
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function InBackup(rel As String) As Boolean
		  Return OwnerInBackup(rel) <> ""
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function OwnerInBackup(rel As String) As String
		  // The folder in the backup list that is rel, or that rel is inside; "" if none.
		  For Each f As String In mAlready
		    If rel = f Or rel.BeginsWith(f + "/") Then Return f
		  Next
		  Return ""
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function TopPath() As String
		  // The mounted phone's folder, or the folder being restored from, without a "/" at the end.
		  Var top As String = If(mOnPhone, mPhoneTag, "")
		  If Not mOnPhone Then top = mRoot.NativePath
		  While top.Length > 1 And top.EndsWith("/")
		    top = top.Left(top.Length - 1)
		  Wend
		  Return top
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function KeyOf(folder As String) As String
		  Return "k" + EncodeHex(folder) // Dictionary keys ignore upper/lower case; folders on Linux do not
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function HasName(names() As String, name As String) As Boolean
		  For Each n As String In names
		    If n = name Then Return True // the phone's storage ignores upper/lower case, and so does this
		  Next
		  Return False
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function Joined(folder As String, name As String) As String
		  If folder = "" Then Return name
		  Return folder + "/" + name
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function ParentOf(path As String) As String
		  Var n As Integer = path.CountFields("/")
		  If n < 2 Then Return ""
		  Return path.Left(path.Length - LastPart(path).Length - 1)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function LastPart(path As String) As String
		  If path = "" Then Return ""
		  Return path.NthField("/", path.CountFields("/"))
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ShowPath()
		  Var top As String = If(mOnPhone, "Phone", "Backup folder")
		  lblPath.Text = top + If(mFolder = "", "", "  ›  " + mFolder.ReplaceAll("/", "  ›  "))
		  btnUp.Enabled = mFolder <> ""
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub NewPressed(sender As DesktopButton)
		  // Nothing is changed on the phone here: the folder is made when the files are sent.
		  Var name As String = txtNew.Text.Trim
		  If name = "" Then
		    MessageBox("Type a name for the new folder first.")
		    Return
		  End If
		  Var bad As Boolean = name.BeginsWith(".")
		  For Each c As String In Array("/", "\", ":", "*", "?", "<", ">", "|", Chr(34), Chr(9))
		    If name.IndexOf(c) >= 0 Then bad = True
		  Next
		  If bad Then
		    MessageBox("A folder name cannot start with a dot or contain / \ : * ? < > | or quote marks.")
		    Return
		  End If
		  txtNew.Text = ""
		  GoToFolder(mFolder, name)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ChoosePressed(sender As DesktopButton)
		  // A name typed but not added yet is meant as the folder to use.
		  If txtNew.Visible And txtNew.Text.Trim <> "" Then
		    NewPressed(btnNew)
		    If txtNew.Text.Trim <> "" Then Return // not a usable name (NewPressed said why)
		  End If
		  If mForBackup Then
		    Chosen.ResizeTo(-1)
		    For Each f As String In mAlready
		      Chosen.Add(f)
		    Next
		  End If
		  Accepted = True
		  Self.Close
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub CancelPressed(sender As DesktopButton)
		  Accepted = False
		  Self.Close
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub Place(c As DesktopUIControl, x As Integer, y As Integer, w As Integer, h As Integer, stretchRight As Boolean, stretchDown As Boolean)
		  c.Left = x
		  c.Top = y
		  c.Width = w
		  c.Height = h
		  c.LockLeft = True
		  c.LockTop = True
		  c.LockRight = stretchRight
		  c.LockBottom = stretchDown
		  Self.AddControl(c)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function MakeLabel(caption As String, x As Integer, y As Integer, w As Integer) As DesktopLabel
		  Var l As New DesktopLabel
		  l.Text = caption
		  Place(l, x, y, w, 22, False, False)
		  Return l
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function MakeButton(caption As String, x As Integer, y As Integer, w As Integer) As DesktopButton
		  Var b As New DesktopButton
		  b.Caption = caption
		  // 36 high, moved up 2 to stay in line: many themes (GNOME, Ubuntu) draw buttons taller than 32
		  Place(b, x, y - 2, w, 36, False, False)
		  Return b
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ShowChoice()
		  // Says what the button would pick (the selected folders, or else the one being shown) and shows what
		  // is inside the first of them on the right.
		  If mClosing Then Return
		  Chosen.ResizeTo(-1)
		  For row As Integer = 0 To lstFolders.LastRowIndex
		    If lstFolders.RowSelectedAt(row) Then Chosen.Add(Joined(mFolder, lstFolders.RowTagAt(row).StringValue))
		  Next
		  If Chosen.Count = 0 And mFolder <> "" Then Chosen.Add(mFolder)
		  If mForBackup Then
		    mShow = If(Chosen.Count > 0, Chosen(0), "")
		    mMessage = ""
		    If Chosen.Count = 1 And mFolder <> "" And InBackup(Chosen(0)) And mAlready.IndexOf(Chosen(0)) < 0 Then
		      Var owner As String = OwnerInBackup(Chosen(0))
		      mMessage = Chosen(0) + " is already backed up as part of " + owner + ". To back up only " + Chosen(0) + ", first select " + owner + " under 'Will be backed up' and click Remove, then add " + Chosen(0) + "."
		    End If
		    UpdateBackupButtons
		    Return
		  End If
		  btnChoose.Enabled = Chosen.Count > 0
		  If Chosen.Count = 0 Then
		    lblChoice.Text = "Click a folder to see what is in it" + If(mOnPhone, ".", "; Ctrl+click to choose several.")
		  ElseIf Chosen.Count = 1 Then
		    lblChoice.Text = If(mOnPhone, "Files will go to: ", "Will add: ") + Chosen(0)
		  Else
		    lblChoice.Text = "Will add: " + String.FromArray(Chosen, ", ")
		  End If
		  mShow = If(Chosen.Count > 0, Chosen(0), "")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub FolderSelected(sender As DesktopListBox)
		  If mFilling Or mNavPending Then Return
		  If mAddFile <> "" Then
		    mAddFile = ""
		    lstInside.SelectedRowIndex = -1
		  End If
		  ShowChoice
		  Pump
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub FolderOpened(sender As DesktopListBox)
		  Var row As Integer = lstFolders.SelectedRowIndex
		  If row < 0 Then Return
		  GoToFolder(Joined(mFolder, lstFolders.RowTagAt(row).StringValue), "")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub UpPressed(sender As DesktopButton)
		  GoToFolder(ParentOf(mFolder), LastPart(mFolder))
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub InsidePressed(sender As DesktopListBox)
		  // Double-click on the right: open a folder, or show a picture.
		  Var row As Integer = lstInside.SelectedRowIndex
		  If row < 0 Then Return
		  Var tag As String = lstInside.RowTagAt(row).StringValue
		  Var rel As String = tag.Middle(2)
		  If tag.BeginsWith("d|") Then
		    GoToFolder(ParentOf(rel), LastPart(rel))
		    Return
		  End If
		  If Not mOnPhone Then
		    Var w As New PictureWindow
		    w.ShowFile(rel, JoinPath(mRoot, rel), "", "In the backup folder: ")
		    w.Show
		    Return
		  End If
		  Var ext As String = LastPart(rel).NthField(".", LastPart(rel).CountFields(".")).Lowercase
		  Var pictures() As String = Array("jpg", "jpeg", "png", "gif", "bmp", "webp", "heic", "dng")
		  If pictures.IndexOf(ext) < 0 Then
		    lblHint.Text = "Only pictures can be shown from the phone, not videos or other files."
		    Return
		  End If
		  mViewRel = rel
		  lblHint.Text = "Fetching " + LastPart(rel) + " ..."
		  Pump
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub TestView()
		  Var args As String = System.CommandLine
		  Var fp As Integer = args.IndexOf("--show-view-file=") // window test: select this file on the right
		  If fp >= 0 Then
		    For row As Integer = 0 To lstInside.LastRowIndex
		      If lstInside.CellTextAt(row, 0) = args.Middle(fp + 17).NthField(" ", 1) Then lstInside.SelectedRowIndex = row
		    Next
		    Return
		  End If
		  If System.CommandLine.IndexOf("--show-view-remove") >= 0 Then // window test: remove the first folder
		    lstBackup.SelectedRowIndex = 0
		    RemovePressed(btnRemove)
		    Return
		  End If
		  InsidePressed(lstInside)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub StartView()
		  // Copies one picture from the phone to a temporary file, to show it. The phone is only read.
		  Var name As String = LastPart(mViewRel)
		  mViewFile = SpecialFolder.Temporary.Child("phonephotobackup-view-" + Format(System.Microseconds, "0") + "." + name.NthField(".", name.CountFields(".")))
		  Var cmd As String
		  If mMethod = "direct" Then
		    If ReleaseFromDesktop Then ReleasePhoneFromDesktop
		    cmd = "printf '%s\t%s\n' " + ShellQuote(mViewRel) + " " + ShellQuote(mViewFile.NativePath) + " | " + TimeLimit(300) + ShellQuote(mHelper) + " pull " + ShellQuote(mPhoneTag.Middle(7))
		  ElseIf mMethod = "adb" Then
		    cmd = TimeLimit(300) + ShellQuote(AdbExePath) + " -s " + ShellQuote(mPhoneTag.Middle(4)) + " pull " + ShellQuote("/sdcard/" + mViewRel) + " " + ShellQuote(mViewFile.NativePath)
		  Else
		    cmd = TimeLimit(300) + "cp " + ShellQuote(TopPath + "/" + mViewRel) + " " + ShellQuote(mViewFile.NativePath)
		  End If
		  Launch(cmd, "view")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ShowFetched()
		  Var rel As String = mViewRel
		  mViewRel = ""
		  If mViewFile = Nil Or Not mViewFile.Exists Or mViewFile.Length = 0 Then
		    lblHint.Text = "Could not fetch " + LastPart(rel) + " from the phone."
		    Return
		  End If
		  lblHint.Text = "Double-click a folder to look inside, or a picture to see it."
		  Var w As New PictureWindow
		  w.DeleteWhenClosed = True
		  w.ShowFile(rel, mViewFile, "", "On the phone in: ")
		  w.Show
		End Sub
	#tag EndMethod


	#tag Property, Flags = &h0
		Accepted As Boolean
	#tag EndProperty

	#tag Property, Flags = &h0
		Chosen() As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnAdd As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnDefaults As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnRemove As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lstBackup As DesktopListBox
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mMessage As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnChoose As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnNew As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnUp As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lblChoice As DesktopLabel
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lblHint As DesktopLabel
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lblInside As DesktopLabel
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lblNew As DesktopLabel
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lblPath As DesktopLabel
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lstFolders As DesktopListBox
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lstInside As DesktopListBox
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mAddFile As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mAlready() As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mCache As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mClosing As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mFilling As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mFolder As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mForBackup As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mHasList As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mHelper As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mIsShown As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mKind As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mMethod As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mNavPending As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mNavSelect As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mNavTo As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mNewFolders As Dictionary
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mOnPhone As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mOut As FolderItem
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPhoneTag As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mReading As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mRetried As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mRoot As FolderItem
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mShell As Shell
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mShow As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mShown As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mTimer As Timer
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mViewFile As FolderItem
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mViewRel As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private txtNew As DesktopTextField
	#tag EndProperty


#tag EndWindowCode
