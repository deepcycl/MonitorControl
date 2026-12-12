param(
    [Parameter(Position = 0)]
    [ArgumentCompleter({ 'USBC', 'DP1', 'HDMI1', 'HDMI2' })]
    [string]$Source
)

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

    static int FindDdc(List<PHYSICAL_MONITOR> m) {
        for (int i = 0; i < m.Count; i++) {
            uint cur, max;
            if (GetVCPFeatureAndVCPFeatureReply(m[i].h, 0x60, IntPtr.Zero, out cur, out max)) return i;
        }
        return -1;
    }

    public static string Current() {
        var m = Get();
        try {
            int i = FindDdc(m);
            if (i < 0) return "unreadable";
            uint cur, max;
            GetVCPFeatureAndVCPFeatureReply(m[i].h, 0x60, IntPtr.Zero, out cur, out max);
            return "0x" + (cur & 0xFF).ToString("X2");
        }
        finally { Free(m); }
    }

    public static bool SetInput(uint value) {
        var m = Get();
        try {
            int i = FindDdc(m);
            return i >= 0 && SetVCPFeature(m[i].h, 0x60, value);
        }
        finally { Free(m); }
    }
}
'@

}

if ([DDC]::Count() -eq 0) {
    Write-Host "No DDC/CI-capable monitor found." -ForegroundColor Red
    return
}

function Get-MonitorName {
    $toText = { param($a) -join ($a | Where-Object { $_ -ne 0 } | ForEach-Object { [char]$_ }) }
    $all = Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorID | ForEach-Object {
        [pscustomobject]@{
            Mfr  = & $toText $_.ManufacturerName
            Name = & $toText $_.UserFriendlyName
        }
    }
    $ext = $all | Where-Object { $_.Mfr -eq 'DEL' } | Select-Object -First 1
    if (-not $ext) { $ext = $all | Select-Object -Last 1 }
    if ($ext) { "$($ext.Name) ($($ext.Mfr))".Trim() } else { 'Unknown monitor' }
}

# Menu number, display name, VCP code, accepted command-line names
$inputs = [ordered]@{
    '1' = @{ Name = 'USB-C';         Code = 0x1B; Aliases = 'USBC' }
    '2' = @{ Name = 'DisplayPort 1'; Code = 0x0F; Aliases = 'DP1', 'DISPLAYPORT1' }
    '3' = @{ Name = 'HDMI 1';        Code = 0x11; Aliases = 'HDMI1' }
    '4' = @{ Name = 'HDMI 2';        Code = 0x12; Aliases = 'HDMI2' }
}

$sel = $null

if ($Source) {
    # Raw hex code, e.g. 0x11
    if ($Source -match '^0x[0-9A-Fa-f]{1,2}$') {
        $code = [Convert]::ToUInt32($Source.Substring(2), 16)
        $sel = @{ Name = "input 0x{0:X2}" -f $code; Code = $code }
    }
    else {
        # Normalize: "hdmi-2", "HDMI 2", "hdmi2" all become HDMI2
        $key = ($Source -replace '[^A-Za-z0-9]', '').ToUpper()
        foreach ($v in $inputs.Values) {
            if ($v.Aliases -contains $key) { $sel = $v; break }
        }
    }
    if (-not $sel) {
        Write-Host "Unknown input '$Source'. Use USBC, DP1, HDMI1, HDMI2, or a hex code like 0x11." -ForegroundColor Red
        return
    }
}
else {
    Write-Host ""
    Write-Host "Monitor Input Control"
    Write-Host "---------------------"
    Write-Host "Monitor: $(Get-MonitorName)"

    $currentInput = $inputs.Values | Where-Object Code -eq $([DDC]::Current())
    Write-Host "Current Input: $($currentInput.Name) (0x$('{0:X}' -f $currentInput.Code))"
    Write-Host ""
    foreach ($k in $inputs.Keys) {
        Write-Host ("  [{0}] {1} (0x{2:X2})" -f $k, $inputs[$k].Name, $inputs[$k].Code)
    }
    Write-Host "  [0] Exit without changing"
    Write-Host ""

    $choice = Read-Host "Select"
    if ($inputs.Contains($choice)) { $sel = $inputs[$choice] }
    else {
        Write-Host "No change made."
        Write-Host ""
        return
    }
}

Write-Host ""
if ([DDC]::SetInput([uint32]$sel.Code)) {
    Write-Host "Switched to $($sel.Name)." -ForegroundColor Green
} else {
    Write-Host "Failed to switch. Is DDC/CI enabled on the monitor?" -ForegroundColor Red
}
Write-Host ""
