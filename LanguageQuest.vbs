' Open Language Quest with one click (no terminal window)
' 1. Serve build\web with a small Python server (reuse it if already running)
' 2. Open it in a Chrome app window (default browser if Chrome is missing)
Option Explicit
Const PORT = 8090
Dim sh, fso, baseDir, webDir, url, running, http, chrome, candidates, c
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
baseDir = fso.GetParentFolderName(WScript.ScriptFullName)
webDir = baseDir & "\build\web"
url = "http://localhost:" & PORT & "/"

If Not fso.FileExists(webDir & "\index.html") Then
  MsgBox "build\web was not found. Please run prepare-apps.bat first.", vbExclamation, "Language Quest"
  WScript.Quit
End If

running = False
On Error Resume Next
Set http = CreateObject("MSXML2.ServerXMLHTTP")
http.setTimeouts 500, 500, 500, 500
http.Open "GET", url, False
http.Send
If Err.Number = 0 Then
  If http.Status = 200 Then running = True
End If
Err.Clear
On Error GoTo 0

If Not running Then
  sh.Run "python -m http.server " & PORT & " --bind 127.0.0.1 --directory """ & webDir & """", 0, False
  WScript.Sleep 1500
End If

chrome = ""
candidates = Array( _
  sh.ExpandEnvironmentStrings("%ProgramFiles%") & "\Google\Chrome\Application\chrome.exe", _
  sh.ExpandEnvironmentStrings("%ProgramFiles(x86)%") & "\Google\Chrome\Application\chrome.exe", _
  sh.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\Google\Chrome\Application\chrome.exe")
For Each c In candidates
  If chrome = "" And fso.FileExists(c) Then chrome = c
Next

If chrome <> "" Then
  sh.Run """" & chrome & """ --app=" & url, 1, False
Else
  sh.Run url, 1, False
End If
