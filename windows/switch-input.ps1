# Crisp for Windows: switch the monitor to a given input (DDC/CI via the built-in dxva2 API)
# Crisp for Windows：把显示器切到指定的那一路信号（通过 Windows 自带的 dxva2 接口）
#
# switch-input.ps1 -Source 15     切到代码为 15 的那一路 / switch to input code 15
# switch-input.ps1 -Detect        输出显示器当前那一路的代码 / print the current input code
#
# 不同品牌显示器的代码不统一。Mac 的代码可以在 Crisp 菜单“画面来源设置”最下面看到。
# Input codes differ between monitor brands. The Mac's code is shown at the bottom of Crisp's Input Source Settings menu.
param(
    [int]$Source = 0,
    [switch]$Detect,
    [string]$Model = ""
)

$zh = (Get-Culture).Name -like "zh*"
function T($cn, $en) { if ($zh) { $cn } else { $en } }

$code = @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class CrispDDC {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct PHYSICAL_MONITOR {
        public IntPtr hPhysicalMonitor;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
        public string szPhysicalMonitorDescription;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int left, top, right, bottom; }

    public delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdc, ref RECT rect, IntPtr data);

    [DllImport("user32.dll")]
    static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, MonitorEnumProc proc, IntPtr data);
    [DllImport("dxva2.dll", SetLastError = true)]
    static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, out uint count);
    [DllImport("dxva2.dll", SetLastError = true)]
    static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, uint count, [Out] PHYSICAL_MONITOR[] monitors);
    [DllImport("dxva2.dll", SetLastError = true)]
    static extern bool DestroyPhysicalMonitors(uint count, PHYSICAL_MONITOR[] monitors);
    [DllImport("dxva2.dll", SetLastError = true)]
    static extern bool SetVCPFeature(IntPtr monitor, byte code, uint value);
    [DllImport("dxva2.dll", SetLastError = true)]
    static extern bool GetVCPFeatureAndVCPFeatureReply(IntPtr monitor, byte code, out uint codeType, out uint current, out uint maximum);
    [DllImport("dxva2.dll", SetLastError = true)]
    static extern bool GetCapabilitiesStringLength(IntPtr monitor, out uint length);
    [DllImport("dxva2.dll", SetLastError = true, CharSet = CharSet.Ansi)]
    static extern bool CapabilitiesRequestAndCapabilitiesReply(IntPtr monitor, StringBuilder caps, uint length);

    static string Caps(IntPtr h) {
        uint len;
        if (!GetCapabilitiesStringLength(h, out len) || len == 0) return "";
        StringBuilder sb = new StringBuilder((int)len + 1);
        if (!CapabilitiesRequestAndCapabilitiesReply(h, sb, len)) return "";
        return sb.ToString();
    }

    // 找出要操作的显示器：先按 model 文字匹配；否则选能力说明里带“60(...)”（支持切换信号源）的那一台；
    // 都没有且只接了一台显示器时，就用那一台。
    static List<IntPtr> Targets(string model, List<PHYSICAL_MONITOR[]> owned) {
        List<IntPtr> hmons = new List<IntPtr>();
        MonitorEnumProc proc = delegate (IntPtr hm, IntPtr hdc, ref RECT r, IntPtr d) { hmons.Add(hm); return true; };
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, proc, IntPtr.Zero);
        GC.KeepAlive(proc);

        List<IntPtr> all = new List<IntPtr>();
        List<IntPtr> byModel = new List<IntPtr>();
        List<IntPtr> canSwitch = new List<IntPtr>();
        foreach (IntPtr hm in hmons) {
            uint n;
            if (!GetNumberOfPhysicalMonitorsFromHMONITOR(hm, out n) || n == 0) continue;
            PHYSICAL_MONITOR[] arr = new PHYSICAL_MONITOR[n];
            if (!GetPhysicalMonitorsFromHMONITOR(hm, n, arr)) continue;
            owned.Add(arr);
            foreach (PHYSICAL_MONITOR pm in arr) {
                all.Add(pm.hPhysicalMonitor);
                string caps = Caps(pm.hPhysicalMonitor);
                if (model.Length > 0 && caps.IndexOf(model, StringComparison.OrdinalIgnoreCase) >= 0) byModel.Add(pm.hPhysicalMonitor);
                if (caps.IndexOf(" 60(") >= 0 || caps.IndexOf("(60(") >= 0) canSwitch.Add(pm.hPhysicalMonitor);
            }
        }
        if (byModel.Count > 0) return byModel;
        if (canSwitch.Count == 1) return canSwitch;
        if (all.Count == 1) return all;
        return new List<IntPtr>();
    }

    static void Release(List<PHYSICAL_MONITOR[]> owned) {
        foreach (PHYSICAL_MONITOR[] arr in owned) DestroyPhysicalMonitors((uint)arr.Length, arr);
    }

    // 切换信号源，返回成功的显示器数量
    public static int SwitchInput(uint value, string model) {
        List<PHYSICAL_MONITOR[]> owned = new List<PHYSICAL_MONITOR[]>();
        int ok = 0;
        foreach (IntPtr h in Targets(model, owned)) {
            if (SetVCPFeature(h, 0x60, value)) ok++;
        }
        Release(owned);
        return ok;
    }

    // 读取当前信号源代码；读不到时返回 -1
    public static int CurrentInput(string model) {
        List<PHYSICAL_MONITOR[]> owned = new List<PHYSICAL_MONITOR[]>();
        int result = -1;
        foreach (IntPtr h in Targets(model, owned)) {
            uint t, cur, max;
            if (GetVCPFeatureAndVCPFeatureReply(h, 0x60, out t, out cur, out max)) { result = (int)(cur & 0xFF); break; }
        }
        Release(owned);
        return result;
    }
}
"@

if (-not ("CrispDDC" -as [type])) { Add-Type -TypeDefinition $code -Language CSharp }

if ($Detect) {
    [CrispDDC]::CurrentInput($Model)
    exit 0
}

if ($Source -le 0) {
    Write-Host (T "请用 -Source 指定要切到的那一路代码。" "Specify the input code with -Source.")
    exit 2
}

$n = [CrispDDC]::SwitchInput([uint32]$Source, $Model)
if ($n -eq 0) {
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show((T "没有找到可以切换的显示器。请确认显示器菜单里的 DDC/CI 已打开。" "No monitor could be switched. Make sure DDC/CI is enabled in the monitor's menu."), "Crisp") | Out-Null
    exit 1
}
