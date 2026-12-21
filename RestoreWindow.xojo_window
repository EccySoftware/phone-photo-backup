#tag DesktopWindow
Begin DesktopWindow RestoreWindow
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
   Height          =   770
   ImplicitInstance=   False
   MacProcID       =   0
   MaximumHeight   =   32000
   MaximumWidth    =   32000
   MenuBar         =   0
   MenuBarVisible  =   False
   MinimumHeight   =   580
   MinimumWidth    =   760
   Resizeable      =   True
   Title           =   "Restore to Phone"
   Type            =   0
   Visible         =   True
   Width           =   900
End
#tag EndDesktopWindow

#tag WindowCode
	#tag Event
		Function CancelClosing(appQuitting As Boolean) As Boolean
		  If mJob <> Nil And mJob.ThreadState <> Thread.ThreadStates.NotRunning Then
		    Var d As New MessageDialog
		    d.Message = "A restore is running. Stop it and close?"
		    d.Explanation = "Files sent so far stay on the phone; a new preview finds them and skips them."
		    d.ActionButton.Caption = "Stop and Close"
		    d.CancelButton.Visible = True
		    If d.ShowModal(Self) = d.CancelButton Then Return True
		    mJob.Cancel
		  End If
		  Return False
		End Function
	#tag EndEvent

	#tag Event
		Sub Opening()
		  BuildUI
		  UpdateButtons
		End Sub
	#tag EndEvent


	#tag Method, Flags = &h0
		Sub Setup(source As FolderItem, method As String, phoneTag As String, phoneName As String, helper As String)
		  // Called by the main window before ShowModal. phoneTag is "direct:<storage>" for Direct MTP,
		  // or the phone's mounted folder for MTP (GVFS) and go-mtpfs.
		  // (The window's controls already exist: Opening runs when the window is created.)
		  mSource = source
		  mMethod = method
		  mPhoneTag = phoneTag
		  mPhoneName = phoneName
		  mHelper = helper
		  lblPhone.Text = phoneName
		  If mSource <> Nil Then
		    txtSource.Text = mSource.NativePath
		    txtPhoneFolder.Text = SuggestFolder(mSource)
		  End If
		  If method = "direct" Then
		    lblNote.Text = "Direct MTP keeps the original date of every file it sends."
		  Else
		    lblNote.Text = "This connection may give sent files today's date (photos still sort by the date inside them). Direct MTP keeps dates."
		  End If
		  UpdateButtons
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub BuildUI()
		  Var y As Integer = 14
		  Var lbl As DesktopLabel = MakeLabel("Phone:", 20, y, 125)
		  lblPhone = MakeLabel("", 150, y, 730)
		  lblPhone.LockRight = True
		  y = y + 22
		  lblNote = MakeLabel("", 150, y, 730)
		  lblNote.FontSize = 11
		  lblNote.TextColor = &c808080
		  lblNote.LockRight = True

		  y = y + 34
		  lbl = MakeLabel("Restore from:", 20, y + 2, 125)
		  txtSource = New DesktopTextField
		  txtSource.HasBorder = True // made in code it has no outline in some themes (GNOME)
		  txtSource.ReadOnly = True
		  Place(txtSource, 150, y - 3, 590, 32, True, False) // 32 high: many themes draw text boxes that tall
		  btnSource = MakeButton("Choose...", 750, y - 2, 130, True)
		  AddHandler btnSource.Pressed, WeakAddressOf SourcePressed

		  y = y + 38
		  lbl = MakeLabel("Phone folder:", 20, y + 2, 125)
		  txtPhoneFolder = New DesktopTextField
		  txtPhoneFolder.HasBorder = True // made in code it has no outline in some themes (GNOME)
		  Place(txtPhoneFolder, 150, y - 3, 590, 32, True, False)
		  txtPhoneFolder.Tooltip = "Where on the phone the files go. Empty: the same places as in the backup (right for a backup of the whole phone). DCIM/Camera: the camera's own folder."
		  AddHandler txtPhoneFolder.TextChanged, WeakAddressOf PhoneFolderChanged
		  btnPhoneFolder = MakeButton("Choose...", 750, y - 2, 130, True)
		  btnPhoneFolder.Tooltip = "Choose a folder on the phone, or make a new one."
		  AddHandler btnPhoneFolder.Pressed, WeakAddressOf PhoneFolderPressed

		  y = y + 40
		  lbl = MakeLabel("What:", 20, y + 2, 125)
		  popWhat = New DesktopPopupMenu
		  Place(popWhat, 150, y - 3, 590, 34, True, False) // and menus 34
		  popWhat.AddRow("Everything in that folder that is not on the phone")
		  popWhat.AddRow("Only the folders and files listed below")
		  popWhat.SelectedRowIndex = 0
		  AddHandler popWhat.SelectionChanged, WeakAddressOf WhatChanged

		  y = y + 36
		  lstItems = New DesktopListBox
		  lstItems.HasVerticalScrollbar = True
		  Place(lstItems, 150, y, 590, 74, True, False)
		  lstItems.ColumnCount = 1
		  lstItems.HasHeader = False
		  lstItems.RowSelectionType = DesktopListBox.RowSelectionTypes.Multiple
		  lstItems.DefaultRowHeight = 24
		  btnAddFolder = MakeButton("Add Folder...", 750, y - 2, 130, True)
		  AddHandler btnAddFolder.Pressed, WeakAddressOf AddFolderPressed
		  btnAddFiles = MakeButton("Add Files...", 750, y + 34, 130, True)
		  AddHandler btnAddFiles.Pressed, WeakAddressOf AddFilesPressed
		  btnRemoveItem = MakeButton("Remove", 20, y + 34, 120, False)
		  AddHandler btnRemoveItem.Pressed, WeakAddressOf RemoveItemPressed

		  y = y + 82
		  lbl = MakeLabel("Name clashes:", 20, y + 2, 125)
		  popClash = New DesktopPopupMenu
		  Place(popClash, 150, y - 3, 590, 34, True, False)
		  popClash.AddRow("Skip them (leave the phone's copy alone)")
		  popClash.RowTagAt(0) = "skip"
		  popClash.AddRow("Keep both (send as 'name (2).jpg')")
		  popClash.RowTagAt(1) = "keepboth"
		  popClash.AddRow("Replace only where the phone's copy looks damaged (old copy kept)")
		  popClash.RowTagAt(2) = "damaged"
		  popClash.AddRow("Ask for each one")
		  popClash.RowTagAt(3) = "ask"
		  popClash.SelectedRowIndex = 0
		  AddHandler popClash.SelectionChanged, WeakAddressOf ClashChanged
		  popClash.Tooltip = "A clash is a different file with the same name already on the phone. Replace never deletes: the phone's copy is renamed 'name.old.jpg'."

		  y = y + 40
		  chkVerify = New DesktopCheckBox
		  chkVerify.Caption = "Check every sent file byte for byte afterwards (slower, safest)"
		  chkVerify.Value = True
		  Place(chkVerify, 150, y, 600, 22, False, False)

		  y = y + 32
		  btnPreview = MakeButton("Preview", 20, y, 120, False)
		  AddHandler btnPreview.Pressed, WeakAddressOf PreviewPressed
		  btnRestore = MakeButton("Restore to Phone", 150, y, 160, False)
		  AddHandler btnRestore.Pressed, WeakAddressOf RestorePressed
		  btnStop = MakeButton("Stop", 320, y, 80, False)
		  AddHandler btnStop.Pressed, WeakAddressOf StopPressed
		  pbProgress = New DesktopProgressBar
		  pbProgress.MaximumValue = 1000
		  Place(pbProgress, 412, y + 6, 330, 20, True, False)
		  btnClose = MakeButton("Close", 750, y, 130, True)
		  AddHandler btnClose.Pressed, WeakAddressOf ClosePressed

		  y = y + 40
		  lblStatus = MakeLabel("Choose what to restore, then click Preview. Nothing is sent until you click Restore to Phone.", 20, y, 860)
		  lblStatus.LockRight = True

		  y = y + 28
		  mPlanTop = y
		  // On Linux a list made in code must be added to the window BEFORE its columns and headings
		  // are set: set earlier, the headings showed as 0 1 2 3 and the rows were invisible.
		  lstPlan = New DesktopListBox
		  lstPlan.HasVerticalScrollbar = True // made in code: no scroll bar unless asked for
		  Place(lstPlan, 20, y, 860, 770 - y - 170, True, True)
		  lstPlan.ColumnCount = 4
		  lstPlan.HasHeader = True
		  lstPlan.HeaderAt(0) = "What happens"
		  lstPlan.HeaderAt(1) = "Goes to (on the phone)"
		  lstPlan.HeaderAt(2) = "Size"
		  lstPlan.HeaderAt(3) = "Details"
		  lstPlan.ColumnWidths = "200,*,80,230"
		  lstPlan.RowSelectionType = DesktopListBox.RowSelectionTypes.Multiple
		  lstPlan.DefaultRowHeight = 24 // made in code, the row height was 0 on Linux: rows invisible
		  AddHandler lstPlan.SelectionChanged, WeakAddressOf PlanSelectionChanged
		  AddHandler lstPlan.DoublePressed, WeakAddressOf PlanDoublePressed

		  Var by As Integer = 770 - 160
		  btnReplace = MakeButton("Replace", 20, by, 110, False)
		  btnReplace.LockTop = False
		  btnReplace.LockBottom = True
		  AddHandler btnReplace.Pressed, WeakAddressOf ReplacePressed
		  btnKeepBoth = MakeButton("Keep Both", 140, by, 110, False)
		  btnKeepBoth.LockTop = False
		  btnKeepBoth.LockBottom = True
		  AddHandler btnKeepBoth.Pressed, WeakAddressOf KeepBothPressed
		  btnSkip = MakeButton("Skip", 260, by, 90, False)
		  btnSkip.LockTop = False
		  btnSkip.LockBottom = True
		  AddHandler btnSkip.Pressed, WeakAddressOf SkipPressed
		  btnCompare = MakeButton("Compare...", 360, by, 120, False)
		  btnCompare.LockTop = False
		  btnCompare.LockBottom = True
		  AddHandler btnCompare.Pressed, WeakAddressOf ComparePressed
		  Var clashHint As DesktopLabel = MakeLabel("Double-click a row to see the picture." + EndOfLine + "Clashes: select rows, then choose.", 492, by - 3, 390)
		  clashHint.Multiline = True
		  clashHint.Height = 40
		  clashHint.FontSize = 11
		  clashHint.TextColor = &c808080
		  clashHint.LockTop = False
		  clashHint.LockBottom = True
		  clashHint.LockRight = True

		  txtLog = New DesktopTextArea
		  txtLog.MultiLine = True // must be set before it is added: made in code it is one line by default
		  txtLog.HasVerticalScrollbar = True
		  txtLog.ReadOnly = True
		  txtLog.FontName = "Monospace"
		  txtLog.FontSize = 10
		  Place(txtLog, 20, by + 40, 860, 100, True, False)
		  txtLog.LockTop = False
		  txtLog.LockBottom = True

		  // Everything below the item list moves up while the list is hidden ("Everything ..."), so the
		  // preview list and the log fit in a window the size of the main one.
		  mItemsGap = 82
		  For i As Integer = 0 To Self.ControlCount - 1
		    Var c As DesktopUIControl = DesktopUIControl(Self.ControlAt(i))
		    If c <> Nil And c <> lstPlan And c.LockTop And Not c.LockBottom And c.Top >= lstItems.Top + lstItems.Height Then mBelowItems.Add(c)
		  Next
		  mItemsShown = True
		  WhatChanged(popWhat, Nil)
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
		Private Sub UpdateButtons()
		  Var running As Boolean = mJob <> Nil And mJob.ThreadState <> Thread.ThreadStates.NotRunning
		  Var planned As Boolean = mJob <> Nil And mJob.Planned
		  btnSource.Enabled = Not running
		  txtPhoneFolder.Enabled = Not running
		  btnPhoneFolder.Enabled = Not running
		  popWhat.Enabled = Not running
		  Var listed As Boolean = popWhat.SelectedRowIndex = 1
		  lstItems.Enabled = listed And Not running
		  btnAddFolder.Enabled = listed And Not running
		  btnAddFiles.Enabled = listed And Not running
		  btnRemoveItem.Enabled = listed And Not running And lstItems.SelectedRowCount > 0
		  popClash.Enabled = Not running
		  chkVerify.Enabled = Not running
		  btnPreview.Enabled = Not running
		  btnRestore.Enabled = Not running And planned
		  btnStop.Enabled = running
		  btnClose.Enabled = Not running

		  Var clashSelected, oneClash As Boolean
		  If planned And Not running Then
		    Var n As Integer
		    For row As Integer = 0 To lstPlan.LastRowIndex
		      If lstPlan.RowSelectedAt(row) And IsClashRow(row) Then n = n + 1
		    Next
		    clashSelected = n > 0
		    oneClash = n = 1
		  End If
		  btnReplace.Enabled = clashSelected
		  btnKeepBoth.Enabled = clashSelected
		  btnSkip.Enabled = clashSelected
		  btnCompare.Enabled = oneClash
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function IsClashRow(row As Integer) As Boolean
		  If mJob = Nil Or row < 0 Or row > lstPlan.LastRowIndex Then Return False
		  Var i As Integer = lstPlan.RowTagAt(row).IntegerValue
		  Return i >= 0 And i <= mJob.PlanKind.LastIndex And mJob.PlanKind(i) = "clash"
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function SuggestFolder(f As FolderItem) As String
		  // A copy of the phone's own layout (DCIM, Pictures, Download ...) goes back to the same places.
		  // Anything else (a year folder of photos, say) goes to the camera folder, which Google Photos shows
		  // in its main timeline, sorted by the date inside each photo; never the phone's top level.
		  If f = Nil Then Return ""
		  For Each name As String In Array("DCIM", "Pictures", "Download", "Movies", "Music", "Documents", _
		    "Recordings", "Podcasts", "Audiobooks", "Alarms", "Ringtones", "Notifications")
		    Try
		      Var c As FolderItem = f.Child(name)
		      If c <> Nil And c.Exists And c.IsFolder Then Return ""
		    Catch err As RuntimeException
		    End Try
		  Next
		  Return "DCIM/Camera"
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub PhoneFolderPressed(sender As DesktopButton)
		  Var was As String = lblStatus.Text
		  lblStatus.Text = "Reading the phone's folders ..."
		  lblStatus.Refresh(True)
		  Var w As New FolderPickWindow
		  w.SetupPhone(mMethod, mPhoneTag, mHelper, RestoreJob.CleanFolder(txtPhoneFolder.Text))
		  lblStatus.Text = was
		  w.ShowModal(Self)
		  If w.Accepted And w.Chosen.Count > 0 Then txtPhoneFolder.Text = w.Chosen(0)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub TestPick()
		  // Window test (--show-pick=phone or --show-pick=backup): open the folder window.
		  If System.CommandLine.IndexOf("--show-pick=phone") >= 0 Then
		    PhoneFolderPressed(btnPhoneFolder)
		  Else
		    popWhat.SelectedRowIndex = 1
		    AddFolderPressed(btnAddFolder)
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub PhoneFolderChanged(sender As DesktopTextField)
		  InvalidatePlan
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ShowItems(show As Boolean)
		  // Show or hide the list of folders and files to restore, moving what is below it.
		  If show = mItemsShown Or lstItems = Nil Then Return
		  mItemsShown = show
		  lstItems.Visible = show
		  btnAddFolder.Visible = show
		  btnAddFiles.Visible = show
		  btnRemoveItem.Visible = show
		  Var d As Integer = If(show, mItemsGap, -mItemsGap)
		  For Each c As DesktopUIControl In mBelowItems
		    c.Top = c.Top + d
		  Next
		  Var bottom As Integer = lstPlan.Top + lstPlan.Height
		  lstPlan.Top = lstPlan.Top + d
		  lstPlan.Height = Max(60, bottom - lstPlan.Top)
		  mPlanTop = lstPlan.Top
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub MatchWindow(other As DesktopWindow)
		  // Open at the same size and place as the main window, so the log at the bottom is on screen.
		  Self.Width = Max(Self.MinimumWidth, other.Width)
		  Self.Height = Max(Self.MinimumHeight, other.Height)
		  Self.Left = other.Left
		  Self.Top = other.Top
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub WhatChanged(sender As DesktopPopupMenu, item As DesktopMenuItem)
		  ShowItems(popWhat.SelectedRowIndex = 1)
		  UpdateButtons
		  InvalidatePlan
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub InvalidatePlan()
		  // What to restore changed: the old preview no longer applies.
		  If mJob <> Nil And mJob.ThreadState = Thread.ThreadStates.NotRunning And mJob.Planned Then
		    mJob.Planned = False
		    lstPlan.RemoveAllRows
		    lblStatus.Text = "Click Preview to see what would be restored."
		  End If
		  If lstItems <> Nil Then UpdateButtons
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub SourcePressed(sender As DesktopButton)
		  Var dlg As New SelectFolderDialog
		  dlg.Title = "Folder to restore from"
		  If mSource <> Nil And mSource.Exists Then dlg.InitialFolder = mSource
		  Var f As FolderItem = dlg.ShowModal(Self)
		  If f = Nil Then Return
		  mSource = f
		  txtSource.Text = f.NativePath
		  txtPhoneFolder.Text = SuggestFolder(f)
		  lstItems.RemoveAllRows
		  InvalidatePlan
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function RelativeToSource(f As FolderItem) As String
		  // f's path inside the source folder, or "" if it is not inside it.
		  If mSource = Nil Or f = Nil Then Return ""
		  Var root As String = mSource.NativePath
		  While root.EndsWith("/")
		    root = root.Left(root.Length - 1)
		  Wend
		  Var p As String = f.NativePath
		  While p.EndsWith("/")
		    p = p.Left(p.Length - 1)
		  Wend
		  If Not p.BeginsWith(root + "/", ComparisonOptions.CaseSensitive) Then Return ""
		  Return p.Middle(root.Length + 1)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub AddItem(rel As String)
		  For row As Integer = 0 To lstItems.LastRowIndex
		    If lstItems.CellTextAt(row, 0).Compare(rel, ComparisonOptions.CaseSensitive) = 0 Then Return
		  Next
		  lstItems.AddRow(rel)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub AddFolderPressed(sender As DesktopButton)
		  If mSource = Nil Then Return
		  Var w As New FolderPickWindow
		  w.SetupLocal(mSource)
		  w.ShowModal(Self)
		  If Not w.Accepted Then Return
		  For Each rel As String In w.Chosen
		    AddItem(rel)
		  Next
		  InvalidatePlan
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub AddFilesPressed(sender As DesktopButton)
		  If mSource = Nil Then Return
		  Var dlg As New OpenFileDialog
		  dlg.Title = "Files to restore"
		  dlg.InitialFolder = mSource
		  dlg.AllowMultipleSelections = True
		  Call dlg.ShowModal(Self)
		  Var added, outside As Integer
		  For Each f As FolderItem In dlg.SelectedFiles
		    Var rel As String = RelativeToSource(f)
		    If rel = "" Then
		      outside = outside + 1
		    Else
		      AddItem(rel)
		      added = added + 1
		    End If
		  Next
		  If outside > 0 Then MessageBox(outside.ToString + " file(s) were not inside " + mSource.NativePath + " and were not added.")
		  If added > 0 Then
		    // single files are usually restored to fix a faulty picture: ask about clashes by default
		    Var onlyFiles As Boolean = True
		    For row As Integer = 0 To lstItems.LastRowIndex
		      Var f As FolderItem = JoinPath(mSource, lstItems.CellTextAt(row, 0))
		      If f <> Nil And f.IsFolder Then onlyFiles = False
		    Next
		    If onlyFiles Then popClash.SelectedRowIndex = 3
		  End If
		  InvalidatePlan
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub RemoveItemPressed(sender As DesktopButton)
		  For row As Integer = lstItems.LastRowIndex DownTo 0
		    If lstItems.RowSelectedAt(row) Then lstItems.RemoveRowAt(row)
		  Next
		  InvalidatePlan
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function ClashTag() As String
		  Return popClash.RowTagAt(popClash.SelectedRowIndex).StringValue
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ClashChanged(sender As DesktopPopupMenu, item As DesktopMenuItem)
		  // After a preview the new setting applies straight away (no need to read the phone again).
		  If mJob <> Nil And mJob.Planned And mJob.ThreadState = Thread.ThreadStates.NotRunning Then
		    mJob.ApplyClashChoice(ClashTag)
		    FillPlan
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h0
		Sub AutoPreview(clashes As String)
		  // For the window test (--show-restore): choose the clash setting and press Preview.
		  If clashes <> "" Then
		    For row As Integer = 0 To popClash.LastRowIndex
		      If popClash.RowTagAt(row).StringValue = clashes Then popClash.SelectedRowIndex = row
		    Next
		  End If
		  PreviewPressed(btnPreview)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub PreviewPressed(sender As DesktopButton)
		  If mSource = Nil Or Not mSource.Exists Then
		    MessageBox("Choose the folder to restore from first.")
		    Return
		  End If
		  If popWhat.SelectedRowIndex = 1 And lstItems.RowCount = 0 Then
		    MessageBox("Add the folders or files to restore, or choose 'Everything in that folder'.")
		    Return
		  End If
		  mJob = New RestoreJob
		  mJob.SourceRoot = mSource
		  If popWhat.SelectedRowIndex = 1 Then
		    For row As Integer = 0 To lstItems.LastRowIndex
		      mJob.Selection.Add(lstItems.CellTextAt(row, 0))
		    Next
		  End If
		  mJob.ClashChoice = ClashTag
		  mJob.PhoneFolder = RestoreJob.CleanFolder(txtPhoneFolder.Text)
		  txtPhoneFolder.Text = mJob.PhoneFolder
		  mJob.Method = mMethod
		  If mMethod = "direct" Then
		    mJob.Storage = mPhoneTag.Middle(7)
		  Else
		    mJob.PhonePath = mPhoneTag
		    While mJob.PhonePath.Length > 1 And mJob.PhonePath.EndsWith("/")
		      mJob.PhonePath = mJob.PhonePath.Left(mJob.PhonePath.Length - 1)
		    Wend
		  End If
		  mJob.HelperExe = mHelper
		  AddHandler mJob.UserInterfaceUpdate, WeakAddressOf JobUpdate
		  lstPlan.RemoveAllRows
		  txtLog.Text = ""
		  StartLog
		  mJob.Mode = "plan"
		  mJob.Start
		  UpdateButtons
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub RestorePressed(sender As DesktopButton)
		  If mJob = Nil Or Not mJob.Planned Then Return
		  // "Ask for each one": go through the undecided clashes first
		  If mJob.CountOf("ask") > 0 Then
		    For i As Integer = 0 To mJob.PlanAction.LastIndex
		      If mJob.PlanAction(i) <> "ask" Then Continue
		      Var choice As String = AskAbout(i)
		      If choice = "" Then
		        lblStatus.Text = "Restore not started: " + mJob.CountOf("ask").ToString + " name clash(es) still to decide."
		        FillPlan
		        Return
		      End If
		      mJob.SetAction(i, choice)
		    Next
		    FillPlan
		  End If
		  If Not mJob.SpaceOK Then
		    MessageBox("There is not enough free space on the phone for this restore. Restore a smaller selection.")
		    Return
		  End If
		  Var n As Integer = mJob.CountOf("send") + mJob.CountOf("keepboth") + mJob.CountOf("replace")
		  If n = 0 Then
		    MessageBox("Nothing to send: everything chosen is already on the phone or skipped.")
		    Return
		  End If
		  Var d As New MessageDialog
		  d.Message = "Send " + n.ToString + " file(s) (" + FormatBytes(mJob.BytesToSend) + ") to the phone?"
		  d.Explanation = "Nothing on the phone is deleted."
		  If mJob.PhoneFolder <> "" Then d.Explanation = "They go to " + mJob.PhoneFolder + If(mJob.FolderInUse, ".", " (a new or empty folder; it is made if it is not there).") + " " + d.Explanation
		  If mJob.CountOf("replace") > 0 Then d.Explanation = d.Explanation + " " + mJob.CountOf("replace").ToString + " phone cop(ies) will be renamed '.old' and kept."
		  d.ActionButton.Caption = "Restore"
		  d.CancelButton.Visible = True
		  If d.ShowModal(Self) = d.CancelButton Then Return
		  mJob.VerifyAfter = chkVerify.Value
		  mJob.Mode = "send"
		  AppendLog("")
		  mJob.Start
		  UpdateButtons
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub StopPressed(sender As DesktopButton)
		  If mJob <> Nil Then
		    mJob.Cancel
		    lblStatus.Text = "Stopping ..."
		  End If
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ClosePressed(sender As DesktopButton)
		  Self.Close
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub JobUpdate(sender As Thread, data() As Dictionary)
		  For Each d As Dictionary In data
		    Var kind As String = d.Lookup("type", "").StringValue
		    Var v As Variant = d.Lookup("value", "")
		    Select Case kind
		    Case "log"
		      AppendLog(v.StringValue)
		    Case "status"
		      lblStatus.Text = v.StringValue
		    Case "progress"
		      Var n As Integer = v.IntegerValue
		      If n < 0 Then
		        pbProgress.MaximumValue = 0
		      Else
		        pbProgress.MaximumValue = 1000
		        pbProgress.Value = Min(n, 1000)
		      End If
		    Case "done"
		      pbProgress.MaximumValue = 1000
		      pbProgress.Value = 0
		      If v.StringValue = "plan" Then FillPlan
		      If mLogFile <> Nil Then AppendLog("(This log is saved in " + mLogFile.NativePath + ")")
		      Timer.CallLater(100, AddressOf UpdateButtons) // the thread is just finishing
		    End Select
		  Next
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub FillPlan()
		  // The preview list: every file except those already on the phone at the same place.
		  lstPlan.RemoveAllRows
		  If mJob = Nil Or Not mJob.Planned Then
		    UpdateButtons
		    Return
		  End If
		  Var same As Integer
		  For i As Integer = 0 To mJob.PlanAction.LastIndex
		    Var a As String = mJob.PlanAction(i)
		    If a = "same" Then
		      same = same + 1
		      Continue
		    End If
		    lstPlan.AddRow(ActionText(i), mJob.PlanLocal(i), FormatBytes(mJob.PlanSize(i)), mJob.PlanNote(i))
		    lstPlan.RowTagAt(lstPlan.LastAddedRowIndex) = i
		  Next
		  If System.CommandLine.IndexOf("--show-picture") >= 0 And lstPlan.RowCount > 0 Then
		    lstPlan.SelectedRowIndex = 0 // window test: show the first row's picture
		    PlanDoublePressed(lstPlan)
		  End If
		  If System.CommandLine.IndexOf("--show-compare") >= 0 And lstPlan.RowCount > 0 Then
		    // window test: open Compare for the last row
		    lstPlan.SelectedRowIndex = lstPlan.LastRowIndex
		    Timer.CallLater(300, AddressOf TestCompare)
		  End If
		  Var toSend As Integer = mJob.CountOf("send") + mJob.CountOf("keepboth") + mJob.CountOf("replace")
		  Var s As String = toSend.ToString + " file(s) to send (" + FormatBytes(mJob.BytesToSend) + ")"
		  If mJob.CountOf("ask") > 0 Then s = s + ", " + mJob.CountOf("ask").ToString + " clash(es) to decide"
		  If same > 0 Then s = s + "; " + same.ToString + " already on the phone (not listed)"
		  If mJob.PhoneCapacity > 0 Then s = s + ". Phone free: " + FormatBytes(mJob.PhoneFree)
		  If Not mJob.SpaceOK Then s = s + ". NOT ENOUGH SPACE"
		  lblStatus.Text = s + "."
		  UpdateButtons
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function ActionText(i As Integer) As String
		  Select Case mJob.PlanAction(i)
		  Case "send"
		    Return "Send"
		  Case "keepboth"
		    Return "Send as " + mJob.FileName(mJob.PlanPhone(i))
		  Case "replace"
		    Return "Replace (old → " + mJob.FileName(mJob.PlanOld(i)) + ")"
		  Case "ask"
		    Return "Clash: decide"
		  Case "skip"
		    Return "Skip (name clash)"
		  Case "badsource"
		    Return "Skip: backup copy damaged"
		  Case "elsewhere"
		    Return "Skip: on phone elsewhere"
		  End Select
		  Return mJob.PlanAction(i)
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub PlanSelectionChanged(sender As DesktopListBox)
		  UpdateButtons
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub PlanDoublePressed(sender As DesktopListBox)
		  // A name clash: compare the two copies. Any other row: show the picture from the folder.
		  Var row As Integer = lstPlan.SelectedRowIndex
		  If row < 0 Or mJob = Nil Then Return
		  If IsClashRow(row) Then
		    If btnCompare.Enabled Then ComparePressed(btnCompare)
		    Return
		  End If
		  Var i As Integer = lstPlan.RowTagAt(row).IntegerValue
		  Var w As New PictureWindow
		  w.ShowFile(mJob.PlanLocal(i), mJob.LocalFile(i), lstPlan.CellTextAt(row, 0))
		  w.Show
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub SetSelected(action As String)
		  For row As Integer = 0 To lstPlan.LastRowIndex
		    If lstPlan.RowSelectedAt(row) And IsClashRow(row) Then
		      Var i As Integer = lstPlan.RowTagAt(row).IntegerValue
		      mJob.SetAction(i, action)
		      lstPlan.CellTextAt(row, 0) = ActionText(i)
		    End If
		  Next
		  Var keep As Integer = lstPlan.SelectedRowIndex
		  FillPlan
		  If keep >= 0 And keep <= lstPlan.LastRowIndex Then lstPlan.SelectedRowIndex = keep
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ReplacePressed(sender As DesktopButton)
		  SetSelected("replace")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub KeepBothPressed(sender As DesktopButton)
		  SetSelected("keepboth")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub SkipPressed(sender As DesktopButton)
		  SetSelected("skip")
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub TestCompare()
		  ComparePressed(btnCompare)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ComparePressed(sender As DesktopButton)
		  For row As Integer = 0 To lstPlan.LastRowIndex
		    If lstPlan.RowSelectedAt(row) And IsClashRow(row) Then
		      Var i As Integer = lstPlan.RowTagAt(row).IntegerValue
		      Var choice As String = AskAbout(i)
		      If choice <> "" Then SetSelected(choice)
		      Return
		    End If
		  Next
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function AskAbout(i As Integer) As String
		  // Shows the phone's copy and the backup copy side by side; returns "replace", "keepboth",
		  // "skip", or "" if the user cancelled.
		  Var rel As String = mJob.PlanLocal(i)
		  lblStatus.Text = "Fetching the phone's copy of " + mJob.FileName(rel) + " ..."
		  lblStatus.Refresh(True)
		  Var phoneCopy As FolderItem = FetchPhoneCopy(rel)
		  Var w As New CompareWindow
		  w.Setup(rel, mJob.LocalFile(i), phoneCopy, mJob.PlanLocalCut(i), mJob.PlanPhoneCut(i))
		  w.ShowModal(Self)
		  Var choice As String = w.Choice
		  If phoneCopy <> Nil Then
		    Try
		      If phoneCopy.Exists Then phoneCopy.Remove
		    Catch err As IOException
		    End Try
		  End If
		  lblStatus.Text = ""
		  Return choice
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function FetchPhoneCopy(rel As String) As FolderItem
		  // A temporary local copy of the phone's file, for showing it. Nil if it could not be read.
		  Var dot As String = ""
		  Var name As String = rel.NthField("/", rel.CountFields("/"))
		  If name.IndexOf(".") >= 0 Then dot = "." + name.NthField(".", name.CountFields("."))
		  Var tmp As FolderItem = SpecialFolder.Temporary.Child("phonephotobackup-phonecopy-" + Format(System.Microseconds, "0") + dot)
		  Var sh As New Shell
		  sh.TimeOut = -1
		  If mMethod = "direct" Then
		    Var listFile As FolderItem = SpecialFolder.Temporary.Child("phonephotobackup-fetch-" + Format(System.Microseconds, "0") + ".txt")
		    Try
		      Var ts As TextOutputStream = TextOutputStream.Create(listFile)
		      ts.Encoding = Encodings.UTF8
		      ts.Write(rel + Chr(9) + tmp.NativePath + EndOfLine.UNIX)
		      ts.Close
		    Catch err As IOException
		      Return Nil
		    End Try
		    If ReleaseFromDesktop Then ReleasePhoneFromDesktop
		    sh.Execute(TimeLimit(300) + ShellQuote(mHelper) + " pull " + ShellQuote(mPhoneTag.Middle(7)) + " < " + ShellQuote(listFile.NativePath))
		    Try
		      listFile.Remove
		    Catch err As IOException
		    End Try
		  Else
		    Var root As String = mPhoneTag
		    While root.EndsWith("/")
		      root = root.Left(root.Length - 1)
		    Wend
		    sh.Execute(TimeLimit(300) + "cp " + ShellQuote(root + "/" + rel) + " " + ShellQuote(tmp.NativePath))
		  End If
		  If tmp.Exists And tmp.Length > 0 Then Return tmp
		  Return Nil
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub StartLog()
		  // The restore log is also kept in last-restore.log next to the settings.
		  Try
		    Var dir As FolderItem = SettingsFolder
		    If Not dir.Exists Then dir.CreateFolder
		    mLogFile = dir.Child("last-restore.log")
		    Var ts As TextOutputStream = TextOutputStream.Create(mLogFile)
		    ts.Encoding = Encodings.UTF8
		    ts.WriteLine("Phone Photo Backup " + App.VersionText + ", restore started " + DateTime.Now.SQLDateTime)
		    ts.Close
		  Catch err As IOException
		    mLogFile = Nil
		  End Try
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub AppendLog(line As String)
		  txtLog.AddText(line + EndOfLine)
		  txtLog.SelectionStart = txtLog.Text.Length
		  txtLog.VerticalScrollPosition = txtLog.LineNumber(txtLog.Text.Length) // follow the newest line
		  If mLogFile = Nil Then Return
		  Try
		    Var ts As TextOutputStream = TextOutputStream.Open(mLogFile)
		    ts.Encoding = Encodings.UTF8
		    ts.WriteLine(DateTime.Now.SQLDateTime.Right(8) + "  " + line)
		    ts.Close
		  Catch err As IOException
		  End Try
		End Sub
	#tag EndMethod


	#tag Property, Flags = &h21
		Private btnAddFiles As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnAddFolder As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnClose As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnCompare As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnKeepBoth As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnPreview As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnRemoveItem As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnReplace As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnRestore As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnSkip As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnSource As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnStop As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private chkVerify As DesktopCheckBox
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lblNote As DesktopLabel
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lblPhone As DesktopLabel
	#tag EndProperty

	#tag Property, Flags = &h21
		Private txtPhoneFolder As DesktopTextField
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnPhoneFolder As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lblStatus As DesktopLabel
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lstItems As DesktopListBox
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lstPlan As DesktopListBox
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mHelper As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mJob As RestoreJob
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mLogFile As FolderItem
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mMethod As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPhoneName As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPhoneTag As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPlanTop As Integer
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mBelowItems() As DesktopUIControl
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mItemsGap As Integer
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mItemsShown As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mSource As FolderItem
	#tag EndProperty

	#tag Property, Flags = &h21
		Private pbProgress As DesktopProgressBar
	#tag EndProperty

	#tag Property, Flags = &h21
		Private popClash As DesktopPopupMenu
	#tag EndProperty

	#tag Property, Flags = &h21
		Private popWhat As DesktopPopupMenu
	#tag EndProperty

	#tag Property, Flags = &h21
		Private txtLog As DesktopTextArea
	#tag EndProperty

	#tag Property, Flags = &h21
		Private txtSource As DesktopTextField
	#tag EndProperty


#tag EndWindowCode
