"""Build a Xojo project through the running Xojo IDE (IDE scripting over its IPC socket).

Scripts sent over /tmp/XojoIDE run immediately; opening a .xojo_script file instead makes the
IDE wait for someone to click Run. Based on accounts-package/tools/xojo_ide_build.py.

Start the IDE first (~/xojo2025r2/Xojo), or use tools/build.sh, then:
    python3 -I tools/xojo_ide_build.py <absolute path to the .xojo_project> [buildType]
buildType 17 = Linux x86 64-bit (default). Prints the built app path; empty means the build
failed (look at the Errors pane in the IDE).
"""
import json, socket, sys

project = sys.argv[1]
build_type = int(sys.argv[2]) if len(sys.argv) > 2 else 17
script = ('OpenFile(%s)\nVar r As String = BuildApp(%d, False)\n'
          'Print("BUILD RESULT: [" + r + "]")\nCloseProject(False)\n') % (json.dumps(project), build_type)

s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.settimeout(900)
s.connect('/tmp/XojoIDE')
s.sendall(b'{"protocol":2}\x00')
s.sendall(json.dumps({"tag": "build", "script": script}).encode() + b'\x00')
buf = b''
while not buf.endswith(b'\x00'):
    chunk = s.recv(65536)
    if not chunk:
        break
    buf += chunk
print(buf.rstrip(b'\x00').decode(errors='replace'))
