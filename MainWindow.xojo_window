#tag DesktopWindow
Begin DesktopWindow MainWindow
   Backdrop        =   0
   BackgroundColor =   &cFFFFFF
   Composite       =   False
   DefaultLocation =   2
   FullScreen      =   False
   HasBackgroundColor=   False
   HasCloseButton  =   True
   HasFullScreenButton=   False
   HasMaximizeButton=   True
   HasMinimizeButton=   True
   HasTitleBar     =   True
   Height          =   680
   ImplicitInstance=   True
   MacProcID       =   0
   MaximumHeight   =   32000
   MaximumWidth    =   32000
   MenuBar         =   305397761
   MenuBarVisible  =   True
   MinimumHeight   =   580
   MinimumWidth    =   700
   Resizeable      =   True
   Title           =   "Phone Photo Backup"
   Type            =   0
   Visible         =   True
   Width           =   780
End
#tag EndDesktopWindow

#tag WindowCode
	#tag Event
		Function CancelClosing(appQuitting As Boolean) As Boolean
		  If mJob <> Nil Then
		    Var d As New MessageDialog
		    d.Message = "A backup is running. Stop it and quit?"
		    d.Explanation = "Files copied so far are kept; the next run continues from there."
		    d.ActionButton.Caption = "Stop and Quit"
		    d.CancelButton.Visible = True
		    If d.ShowModal(Self) = d.CancelButton Then Return True
		    mJob.Cancel
		  End If
		  SaveSettings
		  If mUsedGoMtpfs Then UnmountGoMtpfs // give the phone back to the desktop
		  Return False
		End Function
	#tag EndEvent

	#tag Event
		Sub Opening()
		  Self.Title = App.kAppName + " " + App.VersionText
		  BuildMenus
		  BuildUI
		  LoadSettings
		  RefreshPhones(False)
		  
		  // Hidden self-test for troubleshooting: PhonePhotoBackup --selftest-preview=/some/empty/folder
		  // runs a preview (nothing copied) into that folder, writes selftest.log there and quits.
		  // It never changes the saved settings.
		  Var args As String = System.CommandLine
		  // Hidden test modes: --selftest-preview=<dir> (read only) or --selftest-copy=<dir> (really copies
		  // into <dir>), optional --method=mtp|gomtpfs|direct|adb and --folders=A,B. Settings are not saved.
		  // Restore planner test: --selftest-restore=<log dir> --restore-source=<folder> [--restore-only=A,B/x.jpg]
		  // [--clashes=skip|keepboth|damaged|ask]. Direct MTP only; a preview, so the phone is not changed.
		  // Window test: --show-restore=<folder> [--clashes=..] opens the Restore window (not modal) and runs
		  // Preview by itself, so it can be looked at. Nothing is sent.
		  // --show-pick=main [--method=..] opens the window for choosing the phone folders to back up.
		  If args.IndexOf("--show-pick=main") >= 0 Then
		    mSelfTest = True
		    Timer.CallLater(500, AddressOf ShowPickTest)
		    Return
		  End If
		  If args.IndexOf("--show-restore=") >= 0 Then
		    mSelfTest = True
		    Timer.CallLater(500, AddressOf ShowRestoreTest)
		    Return
		  End If
		  If args.IndexOf("--selftest-restore=") >= 0 Then
		    mSelfTest = True
		    RunRestoreSelfTest(args)
		    Return
		  End If
		  Var p As Integer = args.IndexOf("--selftest-preview=")
		  Var realCopy As Boolean
		  If p < 0 Then
		    p = args.IndexOf("--selftest-copy=")
		    If p >= 0 Then
		      realCopy = True
		      p = p - 3 // same length arithmetic as --selftest-preview= (19 characters)
		    End If
		  End If
		  If p >= 0 Then
		    mSelfTest = True
		    Var dir As String = args.Middle(p + 19).NthField(" ", 1)
		    mBackupFolder = New FolderItem(dir, FolderItem.PathModes.Native)
		    txtBackup.Text = dir
		    chkDryRun.Value = Not realCopy
		    chkMirror.Value = args.IndexOf("--mirror") >= 0 // test folders only; off unless asked for
		    Var ca As Integer = args.IndexOf("--compare-a=")
		    Var cb As Integer = args.IndexOf("--compare-b=")
		    If ca >= 0 And cb >= 0 Then
		      RunCompare(New FolderItem(args.Middle(ca + 12).NthField(" ", 1), FolderItem.PathModes.Native), _
		      New FolderItem(args.Middle(cb + 12).NthField(" ", 1), FolderItem.PathModes.Native))
		      If mJob = Nil Then Quit
		      Return
		    End If
		    Var fp As Integer = args.IndexOf("--folders=")
		    If fp >= 0 Then txtFolders.Text = args.Middle(fp + 10).NthField(" ", 1)
		    // optional --method=mtp|gomtpfs|adb
		    Var mp As Integer = args.IndexOf("--method=")
		    If mp >= 0 Then
		      Var wanted As String = args.Middle(mp + 9).NthField(" ", 1)
		      For row As Integer = 0 To popMethod.LastRowIndex
		        If popMethod.RowTextAt(row).Lowercase.NthField(" ", 1).ReplaceAll("-", "") = wanted Then popMethod.SelectedRowIndex = row
		      Next
		    End If
		    RefreshPhones(True)
		    If popPhone.SelectedRowIndex < 0 Or popPhone.RowTagAt(popPhone.SelectedRowIndex).StringValue = "" Then
		      StartRunLog
		      AppendRunLog("Self-test: no phone found (" + lblStatus.Text + ")")
		      Quit
		      Return
		    End If
		    If args.IndexOf("--verify") >= 0 Then
		      VerifyPressed(btnVerify)
		    Else
		      StartPressed(btnStart)
		    End If
		    If mJob = Nil Then Quit
		  End If
		End Sub
	#tag EndEvent


	#tag Method, Flags = &h21
		Private Sub BuildMenus()
		  // Menus are built in code so the project needs no hand-edited menu file.
		  Var mb As New DesktopMenuBar
		  
		  Var fileMenu As New DesktopMenuItem("&File")
		  Var restoreItem As New DesktopMenuItem("&Restore to Phone...")
		  AddHandler restoreItem.MenuItemSelected, WeakAddressOf RestoreSelected
		  fileMenu.AddMenu(restoreItem)
		  Var quitItem As New DesktopQuitMenuItem("&Quit")
		  AddHandler quitItem.MenuItemSelected, WeakAddressOf QuitSelected
		  fileMenu.AddMenu(quitItem)
		  mb.AddMenu(fileMenu)
		  
		  Var helpMenu As New DesktopMenuItem("&Help")
		  Var adbItem As New DesktopMenuItem("ADB Setup Instructions...")
		  AddHandler adbItem.MenuItemSelected, WeakAddressOf AdbHelpSelected
		  helpMenu.AddMenu(adbItem)
		  #If TargetLinux Then
		    Var goItem As New DesktopMenuItem("go-mtpfs Setup Instructions...")
		    AddHandler goItem.MenuItemSelected, WeakAddressOf GoMtpfsHelpSelected
		    helpMenu.AddMenu(goItem)
		  #EndIf
		  Var directItem As New DesktopMenuItem("Direct MTP Setup Instructions...")
		  AddHandler directItem.MenuItemSelected, WeakAddressOf DirectHelpSelected
		  helpMenu.AddMenu(directItem)
		  Var aboutItem As New DesktopMenuItem("About Phone Photo Backup...")
		  AddHandler aboutItem.MenuItemSelected, WeakAddressOf AboutSelected
		  helpMenu.AddMenu(aboutItem)
		  mb.AddMenu(helpMenu)
		  
		  Self.MenuBar = mb
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function QuitSelected(sender As DesktopMenuItem) As Boolean
		  Quit
		  Return True
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function AboutSelected(sender As DesktopMenuItem) As Boolean
		  Var d As New MessageDialog
		  d.Title = "About"
		  d.Message = App.kAppName
		  d.Explanation = "Version " + App.VersionText + EndOfLine + _
		  "Built with Xojo " + XojoVersionString + EndOfLine + EndOfLine + _
		  "Backs up photos and videos from an Android phone over MTP or ADB." + EndOfLine + _
		  "Settings and the last run's log are in " + SettingsFile.Parent.NativePath + EndOfLine + EndOfLine + _
		  "Free software under the MIT licence. Use it at your own risk: it comes with no warranty." + EndOfLine + _
		  "The helper programs and the Xojo libraries have their own licences; see the README."
		  Call d.ShowModal(Self)
		  Return True
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function DirectHelpSelected(sender As DesktopMenuItem) As Boolean
		  ShowDirectHelp
		  Return True
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function GoMtpfsHelpSelected(sender As DesktopMenuItem) As Boolean
		  ShowGoMtpfsHelp
		  Return True
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function AdbHelpSelected(sender As DesktopMenuItem) As Boolean
		  ShowAdbHelp
		  Return True
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub BuildUI()
		  // Row: connection method
		  Call MakeLabel("Connection:", 20, 20, 125)
		  popMethod = New DesktopPopupMenu
		  Place(popMethod, 150, 15, 465, 34, True, False) // 34 high: many themes draw menus that tall
		  // Rows are added after the control is on the window, so their tags are kept
		  #If Not TargetMacOS Then
		    // MTP relies on Linux's GVFS, so it is not offered on macOS
		    popMethod.AddRow("MTP - File transfer mode (no phone setup needed)")
		    popMethod.RowTagAt(popMethod.LastAddedRowIndex) = "mtp"
		  #EndIf
		  #If TargetLinux Then
		    popMethod.AddRow("go-mtpfs - direct USB MTP like OpenMTP (File transfer mode)")
		    popMethod.RowTagAt(popMethod.LastAddedRowIndex) = "gomtpfs"
		  #EndIf
		  popMethod.AddRow("Direct MTP - OpenMTP-style engine (File transfer mode)")
		  popMethod.RowTagAt(popMethod.LastAddedRowIndex) = "direct"
		  popMethod.AddRow("ADB - USB debugging (faster, more reliable)")
		  popMethod.RowTagAt(popMethod.LastAddedRowIndex) = "adb"
		  popMethod.SelectedRowIndex = 0
		  btnAdbHelp = MakeButton("Setup Help...", 625, 16, 135, True)
		  AddHandler btnAdbHelp.Pressed, WeakAddressOf AdbHelpPressed
		  
		  // Row: phone
		  Call MakeLabel("Phone:", 20, 58, 125)
		  popPhone = New DesktopPopupMenu
		  Place(popPhone, 150, 53, 465, 34, True, False)
		  btnRefresh = MakeButton("Find Phone", 625, 54, 135, True)
		  AddHandler btnRefresh.Pressed, WeakAddressOf RefreshPressed
		  
		  // Row: folders on phone
		  Call MakeLabel("Phone folders:", 20, 96, 125)
		  txtFolders = New DesktopTextField
		  txtFolders.HasBorder = True // made in code it has no outline in some themes (GNOME)
		  Place(txtFolders, 150, 91, 465, 32, True, False) // 32 high, for the same reason
		  btnAddFolder = MakeButton("Choose...", 625, 91, 135, True)
		  AddHandler btnAddFolder.Pressed, WeakAddressOf AddFolderPressed
		  Var hint As DesktopLabel = MakeLabel("Comma separated, inside the phone's internal storage. Choose... shows what is in each one.", 150, 125, 610)
		  hint.FontSize = 11
		  hint.TextColor = &c808080
		  
		  // Row: backup folder
		  Call MakeLabel("Backup folder:", 20, 156, 125)
		  txtBackup = New DesktopTextField
		  txtBackup.HasBorder = True // made in code it has no outline in some themes (GNOME)
		  txtBackup.ReadOnly = True
		  Place(txtBackup, 150, 151, 465, 32, True, False)
		  btnChoose = MakeButton("Choose...", 625, 152, 135, True)
		  AddHandler btnChoose.Pressed, WeakAddressOf ChoosePressed
		  
		  // Options
		  chkMedia = MakeCheck("Only photos and videos (skip other file types)", 20, 196)
		  chkMirror = MakeCheck("Remove files from the backup that have been deleted on the phone", 20, 222)
		  AddHandler chkMirror.ValueChanged, WeakAddressOf MirrorChanged
		  chkMoveRemoved = MakeCheck("Move them into a _Removed folder instead of deleting them permanently", 44, 248)
		  chkDryRun = MakeCheck("Preview only (show what would happen, change nothing)", 20, 274)
		  chkRelease = MakeCheck("If the phone won't connect, release it from the desktop (gio mount -s mtp) and try again", 20, 300)
		  chkRelease.Tooltip = "Only one program can use the phone at a time. When Direct MTP cannot open the phone, unmount it from the desktop's Files app (GVFS), stop GVFS's MTP service and try again, up to 3 times. Untick to leave the desktop's connection alone."
		  chkRelease.Value = True
		  AddHandler chkRelease.ValueChanged, WeakAddressOf ReleaseChanged
		  #If Not TargetLinux Then
		    chkRelease.Visible = False // GVFS is Linux only
		  #EndIf
		  
		  // Actions
		  btnStart = MakeButton("Start Backup", 20, 338, 130, False)
		  AddHandler btnStart.Pressed, WeakAddressOf StartPressed
		  btnVerify = MakeButton("Verify Backup", 160, 338, 130, False)
		  btnVerify.Tooltip = "Read every backed-up file back from the phone and check the copy is identical. Slow, but thorough."
		  AddHandler btnVerify.Pressed, WeakAddressOf VerifyPressed
		  btnCompare = MakeButton("Compare Folders...", 300, 338, 160, False)
		  btnCompare.Tooltip = "Check that a copy of the backup (for example on an external drive) matches the original, byte for byte. The phone is not needed."
		  AddHandler btnCompare.Pressed, WeakAddressOf ComparePressed
		  btnRestore = MakeButton("Restore to Phone...", 470, 338, 170, False)
		  btnRestore.Tooltip = "Put photos and videos from the backup (or another folder) back on the phone. Shows a preview first; nothing on the phone is deleted."
		  AddHandler btnRestore.Pressed, WeakAddressOf RestorePressed
		  btnCancel = MakeButton("Stop", 650, 338, 80, False)
		  btnCancel.Enabled = False
		  AddHandler btnCancel.Pressed, WeakAddressOf CancelPressed
		  pbProgress = New DesktopProgressBar
		  pbProgress.MaximumValue = 1000
		  pbProgress.Value = 0
		  Place(pbProgress, 562, 378, 198, 20, False, False)
		  pbProgress.LockLeft = False
		  pbProgress.LockRight = True
		  
		  lblStatus = MakeLabel("Ready.", 20, 376, 530)
		  lblStatus.LockRight = True
		  
		  txtLog = New DesktopTextArea
		  txtLog.MultiLine = True // must be set before it is added: made in code it is one line by default (seen on KDE Plasma)
		  txtLog.HasVerticalScrollbar = True
		  txtLog.ReadOnly = True
		  #If TargetMacOS Then
		    txtLog.FontName = "Menlo"
		  #Else
		    txtLog.FontName = "Monospace"
		  #EndIf
		  txtLog.FontSize = 11
		  Place(txtLog, 20, 406, 740, 254, True, True)
		  
		  // Defaults (overridden by saved settings)
		  txtFolders.Text = "DCIM, Pictures, Movies"
		  chkMedia.Value = True
		  chkMirror.Value = False
		  chkMoveRemoved.Value = True
		  MirrorChanged(chkMirror)
		  
		  // Added last so it does not fire while the window is still being built
		  AddHandler popMethod.SelectionChanged, WeakAddressOf MethodChanged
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
		Private Function MakeButton(caption As String, x As Integer, y As Integer, w As Integer, pinRight As Boolean) As DesktopButton
		  Var b As New DesktopButton
		  b.Caption = caption
		  // 36 high, moved up 2 to stay in line: many themes (GNOME, Ubuntu) draw buttons taller than 32
		  Place(b, x, y - 2, w, 36, False, False)
		  If pinRight Then
		    b.LockLeft = False
		    b.LockRight = True
		  End If
		  Return b
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function MakeCheck(caption As String, x As Integer, y As Integer) As DesktopCheckBox
		  Var c As New DesktopCheckBox
		  c.Caption = caption
		  Place(c, x, y, 700, 22, False, False)
		  Return c
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function UsingAdb() As Boolean
		  Return SelectedMethod = "adb"
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function SelectedMethod() As String
		  // "mtp" or "adb" (and later "ptp"), worked out from the chosen Connection row's text
		  If popMethod = Nil Or popMethod.SelectedRowIndex < 0 Then Return ""
		  Var t As String = popMethod.SelectedRowText
		  If t.BeginsWith("ADB") Then Return "adb"
		  If t.BeginsWith("go-mtpfs") Then Return "gomtpfs"
		  If t.BeginsWith("Direct") Then Return "direct"
		  If t.BeginsWith("MTP") Then Return "mtp"
		  Return ""
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub MethodChanged(sender As DesktopPopupMenu, item As DesktopMenuItem)
		  RefreshPhones(False)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub RefreshPhones(tryMount As Boolean)
		  If popPhone = Nil Then Return
		  Var previous As String = mSavedPhone
		  If popPhone.SelectedRowIndex >= 0 And popPhone.RowTagAt(popPhone.SelectedRowIndex).StringValue <> "" Then previous = popPhone.SelectedRowText
		  popPhone.RemoveAllRows
		  
		  If UsingAdb Then
		    RefreshAdbDevices(previous)
		  ElseIf SelectedMethod = "gomtpfs" Then
		    RefreshGoMtpfs(previous, tryMount)
		  ElseIf SelectedMethod = "direct" Then
		    RefreshDirect(previous, tryMount)
		  Else
		    If tryMount Then
		      lblStatus.Text = "Looking for phones ..."
		      UnmountGoMtpfs // give the phone back to GVFS
		      MountPhones
		    End If
		    Var storages() As FolderItem = FindPhoneStorages
		    For Each f As FolderItem In storages
		      popPhone.AddRow(PhoneDisplayName(f))
		      popPhone.RowTagAt(popPhone.LastAddedRowIndex) = f.NativePath
		      If popPhone.RowTextAt(popPhone.LastAddedRowIndex) = previous Then popPhone.SelectedRowIndex = popPhone.LastAddedRowIndex
		    Next
		    If storages.Count = 0 Then
		      popPhone.AddRow("No phone found")
		      popPhone.RowTagAt(0) = ""
		      lblStatus.Text = "No phone found. Plug it in, unlock it, tap the USB notification and choose 'File transfer', then click Find Phone."
		    Else
		      lblStatus.Text = "Found " + storages.Count.ToString + " phone storage area(s) over MTP."
		    End If
		  End If
		  
		  If popPhone.SelectedRowIndex < 0 Then popPhone.SelectedRowIndex = 0
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub RefreshDirect(previous As String, tryMount As Boolean)
		  If tryMount Then
		    lblStatus.Text = "Connecting to the phone with Direct MTP ..."
		    lblStatus.Refresh(True)
		    If ReleaseFromDesktop Then ReleasePhoneFromDesktop
		  End If
		  Var phoneName, problem As String
		  Var storages() As String = DirectPhoneInfo(phoneName, problem)
		  If tryMount And ReleaseFromDesktop And storages.Count = 0 And MtpHelperPath <> "" Then
		    // Usually the desktop (GVFS) still holds the phone: release it harder and try again.
		    For attempt As Integer = 1 To 3
		      lblStatus.Text = "The phone did not connect. Releasing it from the desktop (gio mount -s mtp) and trying again (" + attempt.ToString + " of 3) ..."
		      lblStatus.Refresh(True)
		      ForceReleasePhone
		      storages = DirectPhoneInfo(phoneName, problem)
		      If storages.Count > 0 Then Exit
		    Next
		  End If
		  If phoneName = "" Then phoneName = "Phone"
		  For Each st As String In storages
		    popPhone.AddRow(phoneName + " (Direct MTP)  ›  " + st)
		    popPhone.RowTagAt(popPhone.LastAddedRowIndex) = "direct:" + st
		    If popPhone.RowTextAt(popPhone.LastAddedRowIndex) = previous Then popPhone.SelectedRowIndex = popPhone.LastAddedRowIndex
		  Next
		  If storages.Count = 0 Then
		    popPhone.AddRow("No phone connected with Direct MTP")
		    popPhone.RowTagAt(0) = ""
		    If tryMount Then
		      lblStatus.Text = problem
		    Else
		      lblStatus.Text = "Click Find Phone to connect with Direct MTP (the phone must be unlocked and in 'File transfer' mode)."
		    End If
		  Else
		    lblStatus.Text = "Connected with Direct MTP: " + phoneName + ", " + storages.Count.ToString + " storage area(s)."
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ShowDirectHelp()
		  Var exe As String = MtpHelperPath
		  Var status As String
		  If exe = "" Then
		    status = "mtphelper was NOT found next to this program."
		  Else
		    status = "mtphelper found at " + exe + "."
		  End If
		  Var setup As String
		  #If TargetMacOS Then
		    setup = "On the Mac, once:  install libusb   (MacPorts: sudo port install libusb)" + EndOfLine + _
		    "If Android File Transfer is installed, quit it: it grabs the phone." + EndOfLine
		  #Else
		    setup = "This app gives the phone back to the desktop's own MTP handling (GVFS) only when you switch connection and click Find Phone." + EndOfLine
		  #EndIf
		  Var d As New MessageDialog
		  d.Title = "Direct MTP Setup"
		  d.Message = "Using Direct MTP (OpenMTP-style engine)"
		  d.Explanation = _
		  "Direct MTP talks to the phone over USB itself, through a small helper program (mtphelper) built on the same MTP engine OpenMTP uses. " + _
		  "No GVFS or FUSE is needed, and the phone only needs 'File transfer' mode: no developer options." + EndOfLine + EndOfLine + _
		  setup + EndOfLine + _
		  "To use it: plug in and unlock the phone, choose 'File transfer', pick Direct MTP under Connection and click Find Phone." + EndOfLine + EndOfLine + _
		  "Current status: " + status
		  Call d.ShowModal(Self)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub RefreshGoMtpfs(previous As String, tryMount As Boolean)
		  Var problem As String = ""
		  If tryMount Then
		    lblStatus.Text = "Connecting to the phone with go-mtpfs (up to 30 seconds) ..."
		    lblStatus.Refresh(True)
		    problem = MountGoMtpfs
		  End If
		  Var storages() As FolderItem = FindGoMtpfsStorages
		  For Each f As FolderItem In storages
		    popPhone.AddRow("Phone (go-mtpfs)  ›  " + f.Name)
		    popPhone.RowTagAt(popPhone.LastAddedRowIndex) = f.NativePath
		    If popPhone.RowTextAt(popPhone.LastAddedRowIndex) = previous Then popPhone.SelectedRowIndex = popPhone.LastAddedRowIndex
		  Next
		  If storages.Count = 0 Then
		    popPhone.AddRow("No phone connected with go-mtpfs")
		    popPhone.RowTagAt(0) = ""
		    If problem <> "" Then
		      lblStatus.Text = problem
		    ElseIf GoMtpfsPath = "" Then
		      lblStatus.Text = "go-mtpfs is not installed. Click 'Setup Help...' for the steps."
		    Else
		      lblStatus.Text = "Click Find Phone to connect with go-mtpfs (the phone must be unlocked and in 'File transfer' mode)."
		    End If
		  Else
		    lblStatus.Text = "Connected with go-mtpfs: " + storages.Count.ToString + " storage area(s)."
		    mUsedGoMtpfs = True
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub AddFolderPressed(sender As DesktopButton)
		  Var phoneTag As String = ""
		  If popPhone.SelectedRowIndex >= 0 Then phoneTag = popPhone.RowTagAt(popPhone.SelectedRowIndex).StringValue
		  If phoneTag = "" Then
		    MessageBox("Connect the phone and click Find Phone first, so its folders can be listed.")
		    Return
		  End If
		  
		  Var method As String = SelectedMethod
		  If phoneTag.BeginsWith("adb:") Then method = "adb"
		  If phoneTag.BeginsWith("direct:") Then method = "direct"
		  Var w As New FolderPickWindow
		  Var already() As String = FolderList
		  For Each item As String In FileList
		    already.Add("file:" + item)
		  Next
		  w.SetupBackup(method, phoneTag, MtpHelperPath, already)
		  w.ShowModal(Self)
		  If Not w.Accepted Then Return
		  txtFolders.Text = String.FromArray(w.Chosen, ", ")
		  SaveSettings
		  lblStatus.Text = "Folders to back up: " + txtFolders.Text
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function FileList() As String()
		  // Single files in the "Phone folders" box, written as file:Download/name.db ("*" = anything in the name)
		  Var files() As String
		  For Each part As String In txtFolders.Text.Split(",")
		    Var f As String = part.Trim
		    If Not f.BeginsWith("file:") Then Continue
		    f = f.Middle(5).Trim
		    While f.BeginsWith("/")
		      f = f.Middle(1)
		    Wend
		    If f.IndexOf("/") < 1 Or f.EndsWith("/") Or f.IndexOf("..") >= 0 Then Continue
		    files.Add(f)
		  Next
		  Return files
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function FolderList() As String()
		  // The "Phone folders" box as a clean list (trimmed, no leading/trailing "/", no "..")
		  Var folders() As String
		  For Each part As String In txtFolders.Text.Split(",")
		    Var f As String = part.Trim
		    If f.BeginsWith("file:") Then Continue // a single file: see FileList
		    While f.BeginsWith("/")
		      f = f.Middle(1)
		    Wend
		    While f.EndsWith("/")
		      f = f.Left(f.Length - 1)
		    Wend
		    If f = "" Or f.IndexOf("..") >= 0 Then Continue
		    folders.Add(f)
		  Next
		  Return folders
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function IsInside(inner As String, outer As String) As Boolean
		  // True if inner is the same folder as outer, or inside it (case-sensitive, like Linux paths)
		  If inner.Compare(outer, ComparisonOptions.CaseSensitive) = 0 Then Return True
		  Return inner.Left(outer.Length + 1).Compare(outer + "/", ComparisonOptions.CaseSensitive) = 0
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ShowGoMtpfsHelp()
		  Var exe As String = GoMtpfsPath
		  Var status As String
		  If exe = "" Then
		    status = "go-mtpfs is NOT installed yet (steps 1-2)."
		  Else
		    status = "go-mtpfs found at " + exe + "."
		  End If
		  Var d As New MessageDialog
		  d.Title = "go-mtpfs Setup"
		  d.Message = "Using go-mtpfs (direct USB MTP, like OpenMTP)"
		  d.Explanation = _
		  "go-mtpfs talks MTP to the phone over USB itself, using the same kind of engine as OpenMTP, instead of going through GVFS. " + _
		  "The phone only needs 'File transfer' mode: no developer options." + EndOfLine + EndOfLine + _
		  "Builds of this app include go-mtpfs next to the program, so normally nothing needs installing. Otherwise, once:" + EndOfLine + _
		  "1. Install the tools:   sudo dnf install golang gcc libusb1-devel fuse3" + EndOfLine + _
		  "2. Build go-mtpfs:   go install github.com/hanwen/go-mtpfs@latest   (it goes to ~/go/bin)" + EndOfLine + EndOfLine + _
		  "To use it: plug in and unlock the phone, choose 'File transfer', pick go-mtpfs under Connection and click Find Phone. " + _
		  "The app takes the phone away from the desktop's own MTP handling while it is connected, and gives it back when the app closes." + EndOfLine + EndOfLine + _
		  "Current status: " + status
		  Call d.ShowModal(Self)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub RefreshAdbDevices(previous As String)
		  Var adb As String = AdbExePath
		  If adb = "" Then
		    popPhone.AddRow("ADB is not installed")
		    popPhone.RowTagAt(0) = ""
		    lblStatus.Text = "ADB is not installed. Click 'ADB Setup Help...' for instructions."
		    Return
		  End If
		  
		  Var ready As Integer = 0
		  For Each entry As String In ListAdbDevices(adb)
		    Var parts() As String = entry.Split("|")
		    Var serial As String = parts(0)
		    Var state As String = parts(1)
		    Var model As String = parts(2)
		    If model = "" Then model = "Android device"
		    Select Case state
		    Case "device"
		      popPhone.AddRow(model + " (" + serial + ")")
		      popPhone.RowTagAt(popPhone.LastAddedRowIndex) = "adb:" + serial
		      If popPhone.RowTextAt(popPhone.LastAddedRowIndex) = previous Then popPhone.SelectedRowIndex = popPhone.LastAddedRowIndex
		      ready = ready + 1
		    Case "unauthorized"
		      popPhone.AddRow(serial + " - not allowed yet: unlock the phone and tap Allow")
		      popPhone.RowTagAt(popPhone.LastAddedRowIndex) = ""
		    Else
		      popPhone.AddRow(serial + " - " + state)
		      popPhone.RowTagAt(popPhone.LastAddedRowIndex) = ""
		    End Select
		  Next
		  
		  If popPhone.RowCount = 0 Then
		    popPhone.AddRow("No phone found over ADB")
		    popPhone.RowTagAt(0) = ""
		    lblStatus.Text = "No phone found over ADB. Is USB debugging on? Click 'ADB Setup Help...' for the steps."
		  ElseIf ready = 0 Then
		    lblStatus.Text = "The phone has not allowed USB debugging yet. Unlock it, tap Allow on the prompt, then click Find Phone."
		  Else
		    lblStatus.Text = "Found " + ready.ToString + " phone(s) over ADB."
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ShowAdbHelp()
		  Var adb As String = AdbExePath
		  Var status As String
		  If adb = "" Then
		    status = "ADB is NOT installed on this computer yet (step 1)."
		  Else
		    Var devices() As String = ListAdbDevices(adb)
		    If devices.Count = 0 Then
		      status = "ADB is installed. No phone is connected over ADB yet (steps 2-5)."
		    Else
		      status = "ADB is installed. Phone: " + devices(0).NthField("|", 1) + ", state: " + devices(0).NthField("|", 2)
		      If devices(0).NthField("|", 2) = "unauthorized" Then status = status + " (do step 4)"
		      If devices(0).NthField("|", 2) = "device" Then status = status + " (ready)"
		    End If
		  End If
		  
		  Var installLine, step5 As String
		  #If TargetMacOS Then
		    installLine = "Google's SDK Platform Tools (developer.android.com/tools/releases/platform-tools)"
		    step5 = "5. If no prompt appears, unplug and reconnect the cable, then unlock the phone again."
		  #Else
		    installLine = "sudo dnf install android-tools"
		    step5 = "5. VirtualBox only: the phone reconnects with a new USB ID when debugging is turned on. Tick it again under Devices > USB, or add a USB filter for vendor ID 18d1."
		  #EndIf
		  
		  Var d As New MessageDialog
		  d.Title = "ADB Setup"
		  d.Message = "Using ADB (USB debugging) instead of MTP"
		  d.Explanation = _
		  "ADB copies files over the phone's USB debugging connection. It is usually faster and more reliable than MTP." + EndOfLine + EndOfLine + _
		  "One-time setup:" + EndOfLine + _
		  "1. On this computer, install ADB:   " + installLine + EndOfLine + _
		  "2. On the phone, open Settings > About phone and tap 'Build number' 7 times to turn on Developer options." + EndOfLine + _
		  "3. Open Settings > System > Developer options and turn on 'USB debugging'." + EndOfLine + _
		  "4. Connect the USB cable and unlock the phone. When it asks 'Allow USB debugging?', tick 'Always allow from this computer' and tap Allow." + EndOfLine + _
		  step5 + EndOfLine + _
		  "6. Here, choose 'ADB' under Connection and click Find Phone." + EndOfLine + EndOfLine + _
		  "The same phone folders are used (DCIM, Pictures, Movies in internal storage), and the same backup folder and index, so files already backed up over MTP are recognised." + EndOfLine + EndOfLine + _
		  "Turn USB debugging off again when you no longer need it." + EndOfLine + EndOfLine + _
		  "Current status: " + status
		  Call d.ShowModal(Self)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub AdbHelpPressed(sender As DesktopButton)
		  Select Case SelectedMethod
		  Case "gomtpfs"
		    ShowGoMtpfsHelp
		  Case "adb"
		    ShowAdbHelp
		  Case "direct"
		    ShowDirectHelp
		  Else
		    MessageBox("MTP needs no setup on the phone: plug it in, unlock it, tap the USB notification and choose 'File transfer'. " + _
		    "On Linux the gvfs-mtp package must be installed.")
		  End Select
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub RefreshPressed(sender As DesktopButton)
		  RefreshPhones(True)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ChoosePressed(sender As DesktopButton)
		  Var dlg As New SelectFolderDialog
		  dlg.Title = "Choose the backup folder"
		  If mBackupFolder <> Nil And mBackupFolder.Exists Then dlg.InitialFolder = mBackupFolder
		  Var f As FolderItem = dlg.ShowModal(Self)
		  If f <> Nil Then
		    mBackupFolder = f
		    txtBackup.Text = f.NativePath
		    SaveSettings
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub MirrorChanged(sender As DesktopCheckBox)
		  chkMoveRemoved.Enabled = chkMirror.Value And mJob = Nil
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ReleaseChanged(sender As DesktopCheckBox)
		  ReleaseFromDesktop = chkRelease.Value // read by Find Phone and by a running backup
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub CancelPressed(sender As DesktopButton)
		  If mJob <> Nil Then
		    mJob.Cancel
		    lblStatus.Text = "Stopping ..."
		  End If
		  If mRestoreJob <> Nil Then
		    mRestoreJob.Cancel
		    lblStatus.Text = "Stopping ..."
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function ArgValue(args As String, name As String) As String
		  // The value after name= on the command line, up to the next " --" (so it may contain spaces).
		  Var p As Integer = args.IndexOf(name)
		  If p < 0 Then Return ""
		  Var v As String = args.Middle(p + name.Length)
		  Var q As Integer = v.IndexOf(" --")
		  If q >= 0 Then v = v.Left(q)
		  v = v.Trim
		  If v.Length >= 2 And v.Left(1) = Chr(34) And v.Right(1) = Chr(34) Then v = v.Middle(1, v.Length - 2)
		  Return v
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function RestoreSelected(sender As DesktopMenuItem) As Boolean
		  RestorePressed(btnRestore)
		  Return True
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub RestorePressed(sender As DesktopButton)
		  // Restore works over the MTP connections (Direct MTP, GVFS MTP, go-mtpfs), with the phone chosen here.
		  If mJob <> Nil Or mRestoreJob <> Nil Then Return
		  Var method As String = SelectedMethod
		  If method = "adb" Then
		    MessageBox("Restore works over File transfer (MTP) connections. Choose Direct MTP, MTP or go-mtpfs as the connection, click Find Phone, then try again.")
		    Return
		  End If
		  If popPhone.SelectedRowIndex < 0 Or popPhone.RowTagAt(popPhone.SelectedRowIndex).StringValue = "" Then
		    MessageBox("Connect the phone first: plug it in, unlock it, choose 'File transfer', then click Find Phone.")
		    Return
		  End If
		  Var tag As String = popPhone.RowTagAt(popPhone.SelectedRowIndex).StringValue
		  If method = "direct" And Not tag.BeginsWith("direct:") Then
		    MessageBox("Click Find Phone to connect with Direct MTP first.")
		    Return
		  End If
		  Var w As New RestoreWindow
		  w.Setup(mBackupFolder, method, tag, popPhone.SelectedRowText, MtpHelperPath)
		  w.MatchWindow(Self)
		  w.ShowModal(Self)
		  lblStatus.Text = "Ready."
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ShowPickTest()
		  Var method As String = ArgValue(System.CommandLine, "--method=")
		  If method = "" Then method = "direct"
		  For row As Integer = 0 To popMethod.LastRowIndex
		    If popMethod.RowTagAt(row).StringValue = method Then popMethod.SelectedRowIndex = row
		  Next
		  RefreshPhones(True)
		  AddFolderPressed(btnAddFolder)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ShowRestoreTest()
		  Var args As String = System.CommandLine
		  For row As Integer = 0 To popMethod.LastRowIndex
		    If popMethod.RowTagAt(row).StringValue = "direct" Then popMethod.SelectedRowIndex = row
		  Next
		  RefreshPhones(True)
		  // --no-phone: just show the window (to look at its layout); nothing on a phone is read
		  Var noPhone As Boolean = args.IndexOf("--no-phone") >= 0
		  If Not noPhone And (popPhone.SelectedRowIndex < 0 Or Not popPhone.RowTagAt(popPhone.SelectedRowIndex).StringValue.BeginsWith("direct:")) Then
		    lblStatus.Text = "Window test: no phone over Direct MTP"
		    Return
		  End If
		  Var w As New RestoreWindow
		  w.Setup(New FolderItem(ArgValue(args, "--show-restore="), FolderItem.PathModes.Native), "direct", _
		  If(noPhone, "direct:test", popPhone.RowTagAt(popPhone.SelectedRowIndex).StringValue), If(noPhone, "Test phone", popPhone.SelectedRowText), MtpHelperPath)
		  w.MatchWindow(Self)
		  If args.IndexOf("--show-pick=") < 0 Then w.AutoPreview(ArgValue(args, "--clashes="))
		  w.Show
		  If args.IndexOf("--show-pick=") >= 0 Then Timer.CallLater(500, AddressOf w.TestPick)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub StartRestoreSend()
		  // Self-test with --restore-send: send once the preview's thread has really finished.
		  If mRestoreJob = Nil Then Return
		  If mRestoreJob.ThreadState <> Thread.ThreadStates.NotRunning Then
		    Timer.CallLater(200, AddressOf StartRestoreSend)
		    Return
		  End If
		  mRestoreJob.Mode = "send"
		  mRestoreJob.Start
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub RunRestoreSelfTest(args As String)
		  // Runs the restore planner (preview only) and writes selftest.log into the log folder, then quits.
		  // Optional: --method=direct|mtp|gomtpfs (default direct) and --restore-send (really send after the
		  // preview; use a test folder!).
		  mBackupFolder = New FolderItem(ArgValue(args, "--selftest-restore="), FolderItem.PathModes.Native)
		  Var method As String = ArgValue(args, "--method=")
		  If method = "" Then method = "direct"
		  For row As Integer = 0 To popMethod.LastRowIndex
		    If popMethod.RowTagAt(row).StringValue = method Then popMethod.SelectedRowIndex = row
		  Next
		  RefreshPhones(True)
		  StartRunLog
		  If popPhone.SelectedRowIndex < 0 Or popPhone.RowTagAt(popPhone.SelectedRowIndex).StringValue = "" Then
		    AppendRunLog("Self-test: no phone found with " + method + " (" + lblStatus.Text + ")")
		    Quit
		    Return
		  End If
		  Var tag As String = popPhone.RowTagAt(popPhone.SelectedRowIndex).StringValue
		  mRestoreSendAfter = args.IndexOf("--restore-send") >= 0
		  mRestoreJob = New RestoreJob
		  mRestoreJob.Method = method
		  If method = "direct" Then
		    mRestoreJob.Storage = tag.Middle(7)
		  Else
		    mRestoreJob.PhonePath = tag
		    While mRestoreJob.PhonePath.Length > 1 And mRestoreJob.PhonePath.EndsWith("/")
		      mRestoreJob.PhonePath = mRestoreJob.PhonePath.Left(mRestoreJob.PhonePath.Length - 1)
		    Wend
		  End If
		  mRestoreJob.SourceRoot = New FolderItem(ArgValue(args, "--restore-source="), FolderItem.PathModes.Native)
		  For Each item As String In ArgValue(args, "--restore-only=").Split(",")
		    If item.Trim <> "" Then mRestoreJob.Selection.Add(item.Trim)
		  Next
		  Var clashes As String = ArgValue(args, "--clashes=")
		  mRestoreJob.PhoneFolder = RestoreJob.CleanFolder(ArgValue(args, "--restore-to=")) // folder on the phone
		  If clashes <> "" Then mRestoreJob.ClashChoice = clashes
		  mRestoreJob.HelperExe = MtpHelperPath
		  AddHandler mRestoreJob.UserInterfaceUpdate, WeakAddressOf JobUpdate
		  txtLog.Text = ""
		  SetRunning(True)
		  mRestoreJob.Start
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ComparePressed(sender As DesktopButton)
		  If mJob <> Nil Then Return
		  Var dlg As New SelectFolderDialog
		  dlg.Title = "Compare Folders: choose the ORIGINAL folder"
		  dlg.PromptText = "Choose the original backup folder."
		  If mBackupFolder <> Nil And mBackupFolder.Exists Then dlg.InitialFolder = mBackupFolder
		  Var original As FolderItem = dlg.ShowModal(Self)
		  If original = Nil Then Return
		  Var dlg2 As New SelectFolderDialog
		  dlg2.Title = "Compare Folders: choose the COPY to check"
		  dlg2.PromptText = "Choose the copy to check against " + original.Name + "."
		  If original.Parent <> Nil Then dlg2.InitialFolder = original.Parent
		  Var copy As FolderItem = dlg2.ShowModal(Self)
		  If copy = Nil Then Return
		  RunCompare(original, copy)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub RunCompare(original As FolderItem, copy As FolderItem)
		  Var pa As String = original.NativePath
		  Var pb As String = copy.NativePath
		  If Not pa.EndsWith("/") Then pa = pa + "/"
		  If Not pb.EndsWith("/") Then pb = pb + "/"
		  If pa = pb Then
		    MessageBox("Those are the same folder. Choose the original and then a different folder holding the copy.")
		    Return
		  End If
		  If pa.BeginsWith(pb) Or pb.BeginsWith(pa) Then
		    MessageBox("One folder is inside the other. Choose two separate folders.")
		    Return
		  End If
		  mJob = New BackupJob
		  mJob.CompareOnly = True
		  mJob.CompareA = original
		  mJob.CompareB = copy
		  AddHandler mJob.UserInterfaceUpdate, WeakAddressOf JobUpdate
		  txtLog.Text = ""
		  StartRunLog
		  SetRunning(True)
		  mJob.Start
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub VerifyPressed(sender As DesktopButton)
		  mVerifyRequested = True
		  StartPressed(sender)
		  mVerifyRequested = False
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub StartPressed(sender As DesktopButton)
		  If mJob <> Nil Then Return
		  
		  Var phoneTag As String = ""
		  If popPhone.SelectedRowIndex >= 0 Then phoneTag = popPhone.RowTagAt(popPhone.SelectedRowIndex).StringValue
		  If phoneTag = "" Then
		    If UsingAdb Then
		      MessageBox("No phone selected. Turn on USB debugging, allow this computer on the phone, then click Find Phone. See 'ADB Setup Help...'.")
		    Else
		      MessageBox("No phone selected. Connect the phone, unlock it, choose 'File transfer' and click Find Phone.")
		    End If
		    Return
		  End If
		  If mBackupFolder = Nil Or Not mBackupFolder.Exists Then
		    MessageBox("Please choose a backup folder first.")
		    Return
		  End If
		  If mBackupFolder.NativePath.IndexOf("/gvfs/") >= 0 Then
		    MessageBox("The backup folder must be on this computer, not on the phone.")
		    Return
		  End If
		  
		  // Drop any folder that sits inside another one in the list, so nothing is scanned twice
		  Var listed() As String = FolderList
		  Var folders() As String
		  For i As Integer = 0 To listed.LastIndex
		    Var nested As Boolean = False
		    For j As Integer = 0 To listed.LastIndex
		      If i <> j And IsInside(listed(i), listed(j)) And (listed(i) <> listed(j) Or j < i) Then nested = True
		    Next
		    If Not nested Then folders.Add(listed(i))
		  Next
		  Var files() As String = FileList
		  If folders.Count = 0 And files.Count = 0 Then
		    MessageBox("Enter at least one phone folder, for example DCIM.")
		    Return
		  End If
		  
		  If chkMirror.Value And Not chkDryRun.Value And Not chkMoveRemoved.Value And Not mVerifyRequested Then
		    Var d As New MessageDialog
		    d.Message = "Permanently delete backed-up files that are no longer on the phone?"
		    d.Explanation = "Files deleted from the phone will be deleted from the backup folder too. Tip: tick 'Preview only' first to see the list."
		    d.ActionButton.Caption = "Delete Them"
		    d.CancelButton.Visible = True
		    If d.ShowModal(Self) = d.CancelButton Then Return
		  End If
		  
		  SaveSettings
		  
		  mJob = New BackupJob
		  If phoneTag.BeginsWith("direct:") Then
		    mJob.UseDirect = True
		    mJob.DirectStorage = phoneTag.Middle(7)
		    mJob.HelperExe = MtpHelperPath
		  ElseIf phoneTag.BeginsWith("adb:") Then
		    mJob.UseAdb = True
		    mJob.AdbSerial = phoneTag.Middle(4)
		    mJob.AdbExe = AdbExePath
		  Else
		    mJob.UseAdb = False
		    mJob.UseGoMtpfs = (SelectedMethod = "gomtpfs")
		    mJob.PhoneRoot = New FolderItem(phoneTag, FolderItem.PathModes.Native)
		  End If
		  mJob.BackupRoot = mBackupFolder
		  mJob.SourceFolders = folders
		  mJob.SourceFiles = files
		  mJob.MediaOnly = chkMedia.Value
		  mJob.MirrorDeletes = chkMirror.Value
		  mJob.MoveDeletedToRemoved = chkMoveRemoved.Value
		  mJob.DryRun = chkDryRun.Value
		  mJob.VerifyOnly = mVerifyRequested
		  If mVerifyRequested Then
		    mJob.DryRun = False
		    mJob.MirrorDeletes = False
		  End If
		  mJob.DebugListing = mSelfTest
		  AddHandler mJob.UserInterfaceUpdate, WeakAddressOf JobUpdate
		  
		  txtLog.Text = ""
		  StartRunLog
		  SetRunning(True)
		  mJob.Start
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub JobUpdate(sender As Thread, data() As Dictionary)
		  For Each d As Dictionary In data
		    Var kind As String = d.Lookup("type", "").StringValue
		    Var v As Variant = d.Lookup("value", "")
		    Select Case kind
		    Case "log"
		      AppendRunLog(v.StringValue)
		      txtLog.AddText(v.StringValue + EndOfLine)
		      txtLog.SelectionStart = txtLog.Text.Length
		    Case "status"
		      lblStatus.Text = v.StringValue
		    Case "progress"
		      Var n As Integer = v.IntegerValue
		      If n < 0 Then
		        pbProgress.MaximumValue = 0 // indeterminate while scanning
		      Else
		        pbProgress.MaximumValue = 1000
		        pbProgress.Value = Min(n, 1000)
		      End If
		    Case "done"
		      If sender Is mJob And mJob <> Nil Then
		        RemoveHandler mJob.UserInterfaceUpdate, WeakAddressOf JobUpdate
		        mJob = Nil
		      End If
		      If sender Is mRestoreJob And mRestoreJob <> Nil Then
		        If mRestoreSendAfter And v.StringValue = "plan" And mRestoreJob.Planned Then
		          Timer.CallLater(200, AddressOf StartRestoreSend) // self-test: now send
		          Continue
		        End If
		        RemoveHandler mRestoreJob.UserInterfaceUpdate, WeakAddressOf JobUpdate
		        mRestoreJob = Nil
		      End If
		      SetRunning(False)
		      If mRunLog <> Nil Then txtLog.AddText("(This log is saved in " + mRunLog.NativePath + ")" + EndOfLine)
		      If mSelfTest Then
		        If mUsedGoMtpfs Then UnmountGoMtpfs
		        Quit
		      End If
		    End Select
		  Next
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub SetRunning(running As Boolean)
		  btnStart.Enabled = Not running
		  btnVerify.Enabled = Not running
		  btnCompare.Enabled = Not running
		  btnCancel.Enabled = running
		  btnRefresh.Enabled = Not running
		  btnChoose.Enabled = Not running
		  btnAddFolder.Enabled = Not running
		  popMethod.Enabled = Not running
		  popPhone.Enabled = Not running
		  txtFolders.Enabled = Not running
		  chkMedia.Enabled = Not running
		  chkMirror.Enabled = Not running
		  chkDryRun.Enabled = Not running
		  chkRelease.Enabled = Not running
		  btnRestore.Enabled = Not running
		  chkMoveRemoved.Enabled = chkMirror.Value And Not running
		  If Not running Then pbProgress.MaximumValue = 1000
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub StartRunLog()
		  // Each run's log is also written to last-run.log next to the settings, for troubleshooting.
		  Try
		    If mSelfTest Then
		      mRunLog = mBackupFolder.Child("selftest.log")
		    Else
		      mRunLog = SettingsFile.Parent.Child("last-run.log")
		    End If
		    Var ts As TextOutputStream = TextOutputStream.Create(mRunLog)
		    ts.Encoding = Encodings.UTF8
		    ts.WriteLine("Phone Photo Backup " + App.VersionText + ", run started " + DateTime.Now.SQLDateTime)
		    ts.Close
		  Catch err As IOException
		    mRunLog = Nil
		  End Try
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub AppendRunLog(line As String)
		  If mRunLog = Nil Then Return
		  Try
		    Var ts As TextOutputStream = TextOutputStream.Open(mRunLog)
		    ts.Encoding = Encodings.UTF8
		    ts.WriteLine(DateTime.Now.SQLDateTime.Right(8) + "  " + line)
		    ts.Close
		  Catch err As IOException
		  End Try
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function SettingsFile() As FolderItem
		  Var dir As FolderItem = SettingsFolder
		  If Not dir.Exists Then dir.CreateFolder
		  Return dir.Child("settings.json")
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub LoadSettings()
		  Try
		    Var f As FolderItem = SettingsFile
		    If Not f.Exists Then Return
		    Var ts As TextInputStream = TextInputStream.Open(f)
		    ts.Encoding = Encodings.UTF8
		    Var d As Dictionary = ParseJSON(ts.ReadAll)
		    ts.Close
		    
		    txtFolders.Text = d.Lookup("folders", txtFolders.Text).StringValue
		    chkMedia.Value = d.Lookup("mediaOnly", True).BooleanValue
		    chkMirror.Value = d.Lookup("mirror", False).BooleanValue
		    chkMoveRemoved.Value = d.Lookup("moveRemoved", True).BooleanValue
		    chkRelease.Value = d.Lookup("releaseFromDesktop", True).BooleanValue
		    ReleaseFromDesktop = chkRelease.Value
		    mSavedPhone = d.Lookup("phone", "").StringValue
		    Var savedMethod As String = d.Lookup("method", "").StringValue
		    For row As Integer = 0 To popMethod.LastRowIndex
		      Var rowMethod As String = popMethod.RowTextAt(row).Lowercase.NthField(" ", 1).ReplaceAll("-", "")
		      If savedMethod <> "" And rowMethod = savedMethod Then popMethod.SelectedRowIndex = row
		    Next
		    Var backupPath As String = d.Lookup("backup", "").StringValue
		    If backupPath <> "" Then
		      Var bf As New FolderItem(backupPath, FolderItem.PathModes.Native)
		      If bf.Exists Then
		        mBackupFolder = bf
		        txtBackup.Text = bf.NativePath
		      End If
		    End If
		    MirrorChanged(chkMirror)
		  Catch err As RuntimeException
		    // unreadable settings: keep defaults
		  End Try
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub SaveSettings()
		  If mSelfTest Then Return
		  Try
		    Var d As New Dictionary
		    d.Value("folders") = txtFolders.Text
		    d.Value("mediaOnly") = chkMedia.Value
		    d.Value("mirror") = chkMirror.Value
		    d.Value("moveRemoved") = chkMoveRemoved.Value
		    d.Value("releaseFromDesktop") = chkRelease.Value
		    d.Value("method") = SelectedMethod
		    If popPhone.SelectedRowIndex >= 0 And popPhone.RowTagAt(popPhone.SelectedRowIndex).StringValue <> "" Then
		      d.Value("phone") = popPhone.SelectedRowText
		    Else
		      d.Value("phone") = mSavedPhone
		    End If
		    If mBackupFolder <> Nil Then d.Value("backup") = mBackupFolder.NativePath
		    Var ts As TextOutputStream = TextOutputStream.Create(SettingsFile)
		    ts.Encoding = Encodings.UTF8
		    ts.Write(GenerateJSON(d))
		    ts.Close
		  Catch err As IOException
		  End Try
		End Sub
	#tag EndMethod


	#tag Property, Flags = &h21
		Private btnAdbHelp As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnAddFolder As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnCancel As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnChoose As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnRefresh As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnStart As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnVerify As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnCompare As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mVerifyRequested As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private chkDryRun As DesktopCheckBox
	#tag EndProperty

	#tag Property, Flags = &h21
		Private chkRelease As DesktopCheckBox
	#tag EndProperty

	#tag Property, Flags = &h21
		Private chkMedia As DesktopCheckBox
	#tag EndProperty

	#tag Property, Flags = &h21
		Private chkMirror As DesktopCheckBox
	#tag EndProperty

	#tag Property, Flags = &h21
		Private chkMoveRemoved As DesktopCheckBox
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lblStatus As DesktopLabel
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mBackupFolder As FolderItem
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mJob As BackupJob
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mRestoreJob As RestoreJob
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mRestoreSendAfter As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnRestore As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mRunLog As FolderItem
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mSelfTest As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mUsedGoMtpfs As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mSavedPhone As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private pbProgress As DesktopProgressBar
	#tag EndProperty

	#tag Property, Flags = &h21
		Private popMethod As DesktopPopupMenu
	#tag EndProperty

	#tag Property, Flags = &h21
		Private popPhone As DesktopPopupMenu
	#tag EndProperty

	#tag Property, Flags = &h21
		Private txtBackup As DesktopTextField
	#tag EndProperty

	#tag Property, Flags = &h21
		Private txtFolders As DesktopTextField
	#tag EndProperty

	#tag Property, Flags = &h21
		Private txtLog As DesktopTextArea
	#tag EndProperty


#tag EndWindowCode
