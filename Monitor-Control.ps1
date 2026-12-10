if (-not ('DDC' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;


public class DDC {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct PHYSICAL_MONITOR {
        public IntPtr h;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string desc;
    }
    public delegate bool EnumProc(IntPtr hMon, IntPtr hdc, IntPtr rc, IntPtr data);

    [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, EnumProc cb, IntPtr data);
    [DllImport("dxva2.dll")] static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr h, out uint n);
    [DllImport("dxva2.dll")] static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr h, uint n, [Out] PHYSICAL_MONITOR[] arr);
    [DllImport("dxva2.dll")] static extern bool DestroyPhysicalMonitor(IntPtr h);
    [DllImport("dxva2.dll")] static extern bool SetVCPFeature(IntPtr h, byte code, uint val);
    [DllImport("dxva2.dll")] static extern bool GetVCPFeatureAndVCPFeatureReply(IntPtr h, byte code, IntPtr type, out uint cur, out uint max);

    static List<PHYSICAL_MONITOR> Get() {
        var list = new List<PHYSICAL_MONITOR>();
        EnumProc cb = delegate(IntPtr hMon, IntPtr hdc, IntPtr rc, IntPtr data) {
            uint n;
            if (GetNumberOfPhysicalMonitorsFromHMONITOR(hMon, out n) && n > 0) {
                var arr = new PHYSICAL_MONITOR[n];
                if (GetPhysicalMonitorsFromHMONITOR(hMon, n, arr)) list.AddRange(arr);
            }
            return true;
        };
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, cb, IntPtr.Zero);
        return list;
    }

    // Every handle from Get() must be released with DestroyPhysicalMonitor.
    static void Free(List<PHYSICAL_MONITOR> m) {
        foreach (var p in m) DestroyPhysicalMonitor(p.h);
    }

    public static int Count() {
        var m = Get();
        try { return m.Count; }
        finally { Free(m); }
    }

    public static string Current() {
        var m = Get();
        try {
            if (m.Count == 0) return "unknown";
            uint cur, max;
            return GetVCPFeatureAndVCPFeatureReply(m[0].h, 0x60, IntPtr.Zero, out cur, out max)
                ? "0x" + (cur & 0xFF).ToString("X2") : "unreadable";
        }
        finally { Free(m); }
    }

    public static bool SetInput(uint value) {
        var m = Get();
        try { return m.Count > 0 && SetVCPFeature(m[0].h, 0x60, value); }
        finally { Free(m); }
    }
}
'@

}

if ([DDC]::Count() -eq 0) {
    Write-Host "No DDC/CI-capable monitor found." -ForegroundColor Red
    return
}

$inputs = [ordered]@{
    '1' = @{ Name = 'USB-C';         Code = 0x1B }
    '2' = @{ Name = 'DisplayPort 1'; Code = 0x0F }
    '3' = @{ Name = 'HDMI 1';        Code = 0x11 }
    '4' = @{ Name = 'HDMI 2';        Code = 0x12 }
}

Write-Host ""
Write-Host "Current input: $([DDC]::Current())"
Write-Host ""
foreach ($k in $inputs.Keys) {
    Write-Host ("  [{0}] {1} (0x{2:X2})" -f $k, $inputs[$k].Name, $inputs[$k].Code)
}
Write-Host "  [0] Exit without changing"
Write-Host ""

$choice = Read-Host "Select"

if ($inputs.Contains($choice)) {
    $sel = $inputs[$choice]
    if ([DDC]::SetInput([uint32]$sel.Code)) {
        Write-Host "Switched to $($sel.Name)." -ForegroundColor Green
    } else {
        Write-Host "Failed to switch. Is DDC/CI enabled on the monitor?" -ForegroundColor Red
    }
} else {
    Write-Host "No change made."
}