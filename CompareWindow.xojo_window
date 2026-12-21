#tag DesktopWindow
Begin DesktopWindow CompareWindow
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
   MinimumHeight   =   420
   MinimumWidth    =   640
   Resizeable      =   True
   Title           =   "Name Clash"
   Type            =   1
   Visible         =   True
   Width           =   900
End
#tag EndDesktopWindow

#tag WindowCode
	#tag Event
		Sub Opening()
		  // Built in code, like the other windows. Setup fills it in.
		  lblTitle = MakeLabel("", 20, 8, 860)
		  lblTitle.Bold = True
		  lblTitle.LockRight = True
		  lblPath = MakeLabel("", 20, 28, 860)
		  lblPath.FontSize = 11
		  lblPath.TextColor = &c909090
		  lblPath.LockRight = True

		  Var h1 As DesktopLabel = MakeLabel("On the phone now", 20, 50, 420)
		  h1.Bold = True
		  Var h2 As DesktopLabel = MakeLabel("In the backup (would be sent)", 460, 50, 420)
		  h2.Bold = True
		  h2.LockLeft = False
		  h2.LockRight = True

		  cnvPhone = New DesktopCanvas
		  Place(cnvPhone, 20, 74, 420, 376, False, True)
		  AddHandler cnvPhone.Paint, WeakAddressOf PaintPhone
		  cnvBackup = New DesktopCanvas
		  Place(cnvBackup, 460, 74, 420, 376, True, True)
		  AddHandler cnvBackup.Paint, WeakAddressOf PaintBackup

		  lblPhoneInfo = MakeLabel("", 20, 458, 420)
		  lblPhoneInfo.Height = 44
		  lblPhoneInfo.LockTop = False
		  lblPhoneInfo.LockBottom = True
		  lblBackupInfo = MakeLabel("", 460, 458, 420)
		  lblBackupInfo.Height = 44
		  lblBackupInfo.LockTop = False
		  lblBackupInfo.LockBottom = True
		  lblBackupInfo.LockRight = True

		  Var by As Integer = 548
		  Var b As DesktopButton = MakeButton("Replace", 20, by, 120)
		  b.Tooltip = "Send the backup copy; the phone's copy is renamed 'name.old' and kept."
		  AddHandler b.Pressed, WeakAddressOf ReplacePressed
		  b = MakeButton("Keep Both", 150, by, 120)
		  b.Tooltip = "Send the backup copy under a new name such as 'name (2).jpg'."
		  AddHandler b.Pressed, WeakAddressOf KeepBothPressed
		  b = MakeButton("Skip", 280, by, 100)
		  b.Tooltip = "Leave the phone's copy as it is and do not send this file."
		  AddHandler b.Pressed, WeakAddressOf SkipPressed
		  b = MakeButton("Cancel", 760, by, 120)
		  b.LockLeft = False
		  b.LockRight = True
		  AddHandler b.Pressed, WeakAddressOf CancelPressed
		  Var hint As DesktopLabel = MakeLabel("Replace never deletes: the phone's copy is renamed .old.", 392, by + 6, 360)
		  hint.FontSize = 11
		  hint.TextColor = &c808080
		  hint.LockTop = False
		  hint.LockBottom = True
		End Sub
	#tag EndEvent


	#tag Method, Flags = &h0
		Sub Setup(rel As String, backupFile As FolderItem, phoneFile As FolderItem, backupCut As Boolean, phoneCut As Boolean)
		  Var cut As Integer = rel.IndexOf("/")
		  Var nameOnly As String = rel
		  Var folder As String = ""
		  While rel.IndexOf(cut + 1, "/") >= 0
		    cut = rel.IndexOf(cut + 1, "/")
		  Wend
		  If cut >= 0 Then
		    nameOnly = rel.Middle(cut + 1)
		    folder = rel.Left(cut + 1)
		  End If
		  lblTitle.Text = nameOnly + " is on the phone already, but different. Which should the phone have?"
		  lblPath.Text = "In the phone's folder: " + If(folder = "", "(top level)", folder)
		  mBackupPic = LoadPicture(backupFile)
		  mPhonePic = LoadPicture(phoneFile)
		  If phoneFile = Nil Then
		    lblPhoneInfo.Text = "The phone's copy could not be fetched for viewing."
		  Else
		    lblPhoneInfo.Text = Describe(phoneFile, phoneCut)
		  End If
		  lblBackupInfo.Text = Describe(backupFile, backupCut)
		  cnvPhone.Refresh
		  cnvBackup.Refresh
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function Describe(f As FolderItem, cut As Boolean) As String
		  Var s As String = FormatBytes(f.Length)
		  Try
		    s = s + ", modified " + f.ModificationDateTime.ToString(Locale.Current, DateTime.FormatStyles.Medium, DateTime.FormatStyles.Short)
		  Catch err As RuntimeException
		  End Try
		  If cut Then s = s + EndOfLine + "⚠ Looks cut short (the end of the photo is missing)."
		  Return s
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Function LoadPicture(f As FolderItem) As Picture
		  If f = Nil Or Not f.Exists Then Return Nil
		  Try
		    Return Picture.Open(f)
		  Catch err As RuntimeException
		    Return Nil
		  End Try
		End Function
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub DrawFitted(g As Graphics, p As Picture)
		  g.DrawingColor = If(Color.IsDarkMode, &c2A2A2A, &cF0F0F0)
		  g.FillRectangle(0, 0, g.Width, g.Height)
		  If p = Nil Or p.Width <= 0 Or p.Height <= 0 Then
		    g.DrawingColor = &c909090
		    g.DrawText("No picture to show (not a photo, or it could not be read)", 12, g.Height / 2)
		    Return
		  End If
		  Var scale As Double = Min(g.Width / p.Width, g.Height / p.Height)
		  Var w As Double = p.Width * scale
		  Var h As Double = p.Height * scale
		  g.DrawPicture(p, (g.Width - w) / 2, (g.Height - h) / 2, w, h, 0, 0, p.Width, p.Height)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub PaintPhone(sender As DesktopCanvas, g As Graphics, areas() As Rect)
		  DrawFitted(g, mPhonePic)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub PaintBackup(sender As DesktopCanvas, g As Graphics, areas() As Rect)
		  DrawFitted(g, mBackupPic)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ReplacePressed(sender As DesktopButton)
		  Choice = "replace"
		  Self.Close
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub KeepBothPressed(sender As DesktopButton)
		  Choice = "keepboth"
		  Self.Close
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub SkipPressed(sender As DesktopButton)
		  Choice = "skip"
		  Self.Close
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub CancelPressed(sender As DesktopButton)
		  Choice = ""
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
		  b.LockTop = False
		  b.LockBottom = True
		  Return b
		End Function
	#tag EndMethod


	#tag Property, Flags = &h0
		Choice As String
	#tag EndProperty

	#tag Property, Flags = &h21
		Private cnvBackup As DesktopCanvas
	#tag EndProperty

	#tag Property, Flags = &h21
		Private cnvPhone As DesktopCanvas
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lblBackupInfo As DesktopLabel
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lblPhoneInfo As DesktopLabel
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lblPath As DesktopLabel
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lblTitle As DesktopLabel
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mBackupPic As Picture
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPhonePic As Picture
	#tag EndProperty


#tag EndWindowCode
