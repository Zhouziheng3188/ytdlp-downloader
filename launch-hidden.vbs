' ============================================================
'  静默启动 yt-dlp 下载台（不弹黑窗口）
'  由「启动下载台.bat」调用
' ============================================================
Option Explicit

Dim fso, sh, dir, exe, cmd, pwsh7

Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")

dir = fso.GetParentFolderName(WScript.ScriptFullName)
pwsh7 = sh.ExpandEnvironmentStrings("%ProgramFiles%\PowerShell\7\pwsh.exe")

If fso.FileExists(pwsh7) Then
    exe = """" & pwsh7 & """"
Else
    exe = "powershell.exe"
End If

cmd = exe & " -NoProfile -ExecutionPolicy Bypass -File """ & dir & "\server.ps1"""
sh.Run cmd, 0, False
