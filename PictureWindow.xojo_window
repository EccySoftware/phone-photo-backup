#tag DesktopWindow
Begin DesktopWindow PictureWindow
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
   Height          =   640
   ImplicitInstance=   False
   MacProcID       =   0
   MaximumHeight   =   32000
   MaximumWidth    =   32000
   MenuBar         =   0
   MenuBarVisible  =   False
   MinimumHeight   =   300
   MinimumWidth    =   400
   Resizeable      =   True
   Title           =   "Picture"
   Type            =   0
   Visible         =   True
   Width           =   800
End
#tag EndDesktopWindow

#tag WindowCode
	#tag Event
		Sub Closing()
		  // A temporary copy fetched from the phone is not kept.
		  If Not DeleteWhenClosed Or mFile = Nil Then Return
		  Try
		    If mFile.Exists Then mFile.Remove
		  Catch err As IOException
		  End Try
		End Sub
	#tag EndEvent

	#tag Event
		Sub Opening()
		  // Built in code, like the other windows. ShowFile fills it in.
		  lblName = MakeLabel("", 20, 10, 760)
		  lblName.Bold = True
		  lblName.LockRight = True
		  lblInfo = MakeLabel("", 20, 32, 760)
		  lblInfo.FontSize = 11
		  lblInfo.TextColor = &c909090
		  lblInfo.LockRight = True

		  cnvPicture = New DesktopCanvas
		  Place(cnvPicture, 20, 60, 760, 510, True, True)
		  AddHandler cnvPicture.Paint, WeakAddressOf PaintPicture
		  AddHandler cnvPicture.DoublePressed, WeakAddressOf PictureDoublePressed

		  btnOpen = MakeButton("Open in Usual Program", 20, 590, 200)
		  btnOpen.Tooltip = "Open the file in the program your desktop uses for it (for example, to play a video)."
		  AddHandler btnOpen.Pressed, WeakAddressOf OpenPressed
		  Var b As DesktopButton = MakeButton("Close", 660, 590, 120)
		  b.LockLeft = False
		  b.LockRight = True
		  AddHandler b.Pressed, WeakAddressOf ClosePressed
		End Sub
	#tag EndEvent


	#tag Method, Flags = &h0
		Sub ShowFile(rel As String, f As FolderItem, note As String, place As String = "Goes to the phone's folder: ")
		  // Shows one file on this computer; place says what the folder in rel is.
		  mFile = f
		  Self.Title = "Picture: " + rel
		  Var slash As Integer = -1
		  While rel.IndexOf(slash + 1, "/") >= 0
		    slash = rel.IndexOf(slash + 1, "/")
		  Wend
		  lblName.Text = rel.Middle(slash + 1)
		  Var info As String = place + If(slash >= 0, rel.Left(slash + 1), "(top level)")
		  If f <> Nil And f.Exists Then
		    info = info + "   " + FormatBytes(f.Length)
		    If Not DeleteWhenClosed Then // (a temporary copy has the time it was fetched)
		    Try
		      info = info + ", modified " + f.ModificationDateTime.ToString(Locale.Current, DateTime.FormatStyles.Medium, DateTime.FormatStyles.Short)
		    Catch err As RuntimeException
		    End Try
		    End If
		  End If
		  If note <> "" Then info = info + "   " + note
		  lblInfo.Text = info
		  mPic = Nil
		  If f <> Nil And f.Exists Then
		    Try
		      mPic = Picture.Open(f)
		    Catch err As RuntimeException
		      mPic = Nil
		    End Try
		  End If
		  btnOpen.Enabled = f <> Nil And f.Exists
		  cnvPicture.Refresh
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub PaintPicture(sender As DesktopCanvas, g As Graphics, areas() As Rect)
		  g.DrawingColor = If(Color.IsDarkMode, &c2A2A2A, &cF0F0F0)
		  g.FillRectangle(0, 0, g.Width, g.Height)
		  If mPic = Nil Or mPic.Width <= 0 Or mPic.Height <= 0 Then
		    g.DrawingColor = &c909090
		    g.DrawText("No picture to show here (a video, or not a photo). 'Open in Usual Program' can play or show it.", 12, g.Height / 2)
		    Return
		  End If
		  Var scale As Double = Min(1.0, Min(g.Width / mPic.Width, g.Height / mPic.Height))
		  Var w As Double = mPic.Width * scale
		  Var h As Double = mPic.Height * scale
		  g.DrawPicture(mPic, (g.Width - w) / 2, (g.Height - h) / 2, w, h, 0, 0, mPic.Width, mPic.Height)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub PictureDoublePressed(sender As DesktopCanvas, x As Integer, y As Integer)
		  OpenPressed(btnOpen)
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub OpenPressed(sender As DesktopButton)
		  If mFile = Nil Or Not mFile.Exists Then Return
		  #If TargetMacOS Then
		    mFile.Open
		  #Else
		    // xdg-open picks the desktop's usual program; run in the background so this window stays usable
		    Var sh As New Shell
		    sh.ExecuteMode = Shell.ExecuteModes.Asynchronous
		    sh.Execute("xdg-open " + ShellQuote(mFile.NativePath) + " >/dev/null 2>&1 &")
		    mOpener = sh
		  #EndIf
		End Sub
	#tag EndMethod

	#tag Method, Flags = &h21
		Private Sub ClosePressed(sender As DesktopButton)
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
		DeleteWhenClosed As Boolean
	#tag EndProperty

	#tag Property, Flags = &h21
		Private btnOpen As DesktopButton
	#tag EndProperty

	#tag Property, Flags = &h21
		Private cnvPicture As DesktopCanvas
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lblInfo As DesktopLabel
	#tag EndProperty

	#tag Property, Flags = &h21
		Private lblName As DesktopLabel
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mFile As FolderItem
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mOpener As Shell
	#tag EndProperty

	#tag Property, Flags = &h21
		Private mPic As Picture
	#tag EndProperty


#tag EndWindowCode
