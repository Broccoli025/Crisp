# Crisp for Windows 安装：在桌面放两个快捷方式
#   “切到 Mac”      Ctrl + Alt + 1
#   “切到这台电脑”  Ctrl + Alt + 2
# 用法：双击 install.bat；编号不同时可以运行 install.ps1 -MacSource 15 -PcSource 18
param(
    [int]$MacSource = 15,
    [int]$PcSource = 18
)
$ErrorActionPreference = "Stop"
$dest = Join-Path $env:LOCALAPPDATA "Crisp"
New-Item -ItemType Directory -Force -Path $dest | Out-Null
$script = Join-Path $dest "switch-input.ps1"
Copy-Item -Force (Join-Path $PSScriptRoot "switch-input.ps1") $script
Unblock-File $script -ErrorAction SilentlyContinue

$desktop = [Environment]::GetFolderPath("Desktop")
Remove-Item -ErrorAction SilentlyContinue (Join-Path $desktop "切回 Mac.lnk")
$shell = New-Object -ComObject WScript.Shell

function New-CrispShortcut($name, $source, $hotkey, $icon) {
    $lnk = $shell.CreateShortcut((Join-Path $desktop "$name.lnk"))
    $lnk.TargetPath = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
    $lnk.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`" -Source $source"
    $lnk.WorkingDirectory = $dest
    $lnk.Hotkey = $hotkey
    $lnk.WindowStyle = 7
    $lnk.Description = "Crisp：$name（信号源编号 $source）"
    $lnk.IconLocation = (Join-Path $env:SystemRoot "System32\imageres.dll") + ",$icon"
    $lnk.Save()
}

New-CrispShortcut "切到 Mac" $MacSource "CTRL+ALT+1" 104
New-CrispShortcut "切到这台电脑" $PcSource "CTRL+ALT+2" 109

Write-Host ""
Write-Host "安装完成。" -ForegroundColor Green
Write-Host "桌面上多了两个图标：“切到 Mac”（Ctrl + Alt + 1）和“切到这台电脑”（Ctrl + Alt + 2）。"
Write-Host "双击图标或按快捷键都可以。快捷方式要留在桌面上，快捷键才有效。"
