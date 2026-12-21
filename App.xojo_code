#tag Class
Protected Class App
Inherits DesktopApplication
	#tag Constant, Name = kBuildStamp, Type = String, Dynamic = False, Default = \"2026-12-21 17:41", Scope = Public
	#tag EndConstant

	#tag Constant, Name = kAppName, Type = String, Dynamic = False, Default = \"Phone Photo Backup", Scope = Public
	#tag EndConstant


	#tag Method, Flags = &h0
		Function VersionText() As String
		  // e.g. "1.1.0 (built 2026-12-14 12:20)". tools/build.sh writes the build time into kBuildStamp.
		  Return Self.MajorVersion.ToString + "." + Self.MinorVersion.ToString + "." + Self.BugVersion.ToString + " (built " + kBuildStamp + ")"
		End Function
	#tag EndMethod


End Class
#tag EndClass
