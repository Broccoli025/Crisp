# Crisp for Windows：把显示器切到指定的信号源（通过 DDC/CI，Windows 自带的 dxva2 接口）
# 用法：powershell -ExecutionPolicy Bypass -File switch-input.ps1 -Source 15
#   -Source 信号源编号。注意：有些显示器的编号和接口名称对不上，以实际测试为准。
#           例如盛色 G52E Max：Mac 接 HDMI 2 时显示器报告 15，游戏本接 HDMI 1 时报告 18。
#           在 Mac 上可以从 Crisp 菜单“信号源设置”里看到“显示器当前：编号 N”。
#   -Model  优先匹配显示器能力说明里的这段文字（这台盛色 G52E Max 报告的是 HISENSE）
param(
    [Parameter(Mandatory = $true)][int]$Source,
    [string]$Model = "HISENSE"
)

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

    // 返回成功切换的显示器数量
    public static int SwitchInput(uint value, string model) {
        List<IntPtr> hmons = new List<IntPtr>();
        MonitorEnumProc proc = delegate (IntPtr hm, IntPtr hdc, ref RECT r, IntPtr d) { hmons.Add(hm); return true; };
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, proc, IntPtr.Zero);
        GC.KeepAlive(proc);

        List<PHYSICAL_MONITOR[]> owned = new List<PHYSICAL_MONITOR[]>();
        List<IntPtr> all = new List<IntPtr>();
        List<IntPtr> byModel = new List<IntPtr>();
        List<IntPtr> byInput = new List<IntPtr>();
        string want = "60(";
        string inputHex = value.ToString("X2");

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
                int i = caps.IndexOf(want);
                if (i >= 0) {
                    int j = caps.IndexOf(")", i);
                    if (j > i && caps.Substring(i, j - i).ToUpper().Contains(inputHex)) byInput.Add(pm.hPhysicalMonitor);
                }
            }
        }

        // 先按型号找；找不到再找“有这个输入口”的显示器；都找不到且只接了一台显示器时，就用那一台
        List<IntPtr> targets = byModel.Count > 0 ? byModel : (byInput.Count == 1 ? byInput : (all.Count == 1 ? all : new List<IntPtr>()));
        int ok = 0;
        foreach (IntPtr h in targets) {
            if (SetVCPFeature(h, 0x60, value)) ok++;
        }
        foreach (PHYSICAL_MONITOR[] arr in owned) DestroyPhysicalMonitors((uint)arr.Length, arr);
        return ok;
    }
}
"@

if (-not ("CrispDDC" -as [type])) { Add-Type -TypeDefinition $code -Language CSharp }
$n = [CrispDDC]::SwitchInput([uint32]$Source, $Model)
if ($n -eq 0) {
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show("没有找到可以切换的显示器。请确认显示器菜单里的 DDC/CI 已打开。", "Crisp") | Out-Null
    exit 1
}
