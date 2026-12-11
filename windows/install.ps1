# Crisp for Windows 安装：把切换脚本复制到本机，并在桌面放一个“切回 Mac”快捷方式，快捷键 Ctrl + Alt + I
$ErrorActionPreference = "Stop"
$dest = Join-Path $env:LOCALAPPDATA "Crisp"
New-Item -ItemType Directory -Force -Path $dest | Out-Null
$script = Join-Path $dest "switch-to-mac.ps1"
Copy-Item -Force (Join-Path $PSScriptRoot "switch-to-mac.ps1") $script
Unblock-File $script -ErrorAction SilentlyContinue

$shell = New-Object -ComObject WScript.Shell
$lnkPath = Join-Path ([Environment]::GetFolderPath("Desktop")) "切回 Mac.lnk"
$lnk = $shell.CreateShortcut($lnkPath)
$lnk.TargetPath = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
$lnk.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`""
$lnk.WorkingDirectory = $dest
$lnk.Hotkey = "CTRL+ALT+I"
$lnk.WindowStyle = 7
$lnk.Description = "Crisp：把显示器切回 Mac（DisplayPort 1）"
$lnk.IconLocation = (Join-Path $env:SystemRoot "System32\imageres.dll") + ",104"
$lnk.Save()

Write-Host ""
Write-Host "安装完成。" -ForegroundColor Green
Write-Host "桌面上多了一个“切回 Mac”图标：双击它，或者按 Ctrl + Alt + I，显示器就会切回 Mac。"
Write-Host "（快捷方式要留在桌面上，快捷键才有效。）"
