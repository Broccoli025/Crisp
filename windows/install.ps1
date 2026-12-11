# Crisp for Windows 安装 / installer
# 在桌面放两个快捷方式：切到 Mac（Ctrl + Alt + 1）、切到这台电脑（Ctrl + Alt + 2）
# Creates two desktop shortcuts: switch to the Mac (Ctrl+Alt+1) and to this PC (Ctrl+Alt+2)
param(
    [int]$MacSource = 0,
    [int]$PcSource = 0
)
$ErrorActionPreference = "Stop"
$zh = (Get-Culture).Name -like "zh*"
function T($cn, $en) { if ($zh) { $cn } else { $en } }

$dest = Join-Path $env:LOCALAPPDATA "Crisp"
New-Item -ItemType Directory -Force -Path $dest | Out-Null
$script = Join-Path $dest "switch-input.ps1"
Copy-Item -Force (Join-Path $PSScriptRoot "switch-input.ps1") $script
Unblock-File $script -ErrorAction SilentlyContinue

# 这台电脑的代码：安装时显示器正在显示这台电脑，直接读出来
if ($PcSource -le 0) {
    Write-Host (T "正在读取这台电脑在显示器上的信号源…" "Reading this PC's input code from the monitor…")
    $detected = & powershell -NoProfile -ExecutionPolicy Bypass -File $script -Detect | Select-Object -Last 1
    if ([int]$detected -gt 0) {
        $PcSource = [int]$detected
        Write-Host ((T "  这台电脑的代码：" "  This PC's code: ") + $PcSource)
    } else {
        $PcSource = [int](Read-Host (T "  没读到。请输入这台电脑的代码" "  Could not read it. Enter this PC's code"))
    }
}

# Mac 的代码：在 Mac 的 Crisp 菜单“画面来源设置”最下面可以看到
if ($MacSource -le 0) {
    Write-Host ""
    Write-Host (T "请在 Mac 上打开 Crisp 菜单 →“画面来源设置”，最下面一行写着“Windows 端安装时填写的代码”。" "On the Mac, open Crisp → Input Source Settings. The last line shows the code for the Windows helper.")
    $MacSource = [int](Read-Host (T "  请输入这个代码" "  Enter that code"))
}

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
    $lnk.Description = "Crisp: $name"
    $lnk.IconLocation = (Join-Path $env:SystemRoot "System32\imageres.dll") + ",$icon"
    $lnk.Save()
}

$macName = T "切到 Mac" "Switch to Mac"
$pcName = T "切到这台电脑" "Switch to This PC"
New-CrispShortcut $macName $MacSource "CTRL+ALT+1" 104
New-CrispShortcut $pcName $PcSource "CTRL+ALT+2" 109

Write-Host ""
Write-Host (T "安装完成。" "Done.") -ForegroundColor Green
Write-Host (T "桌面上多了两个图标：“切到 Mac”（Ctrl + Alt + 1）和“切到这台电脑”（Ctrl + Alt + 2）。" "Two desktop shortcuts were added: Switch to Mac (Ctrl+Alt+1) and Switch to This PC (Ctrl+Alt+2).")
Write-Host (T "快捷方式要留在桌面上，快捷键才有效。" "Keep them on the desktop for the hotkeys to work.")
