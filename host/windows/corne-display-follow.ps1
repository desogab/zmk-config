<#
corne-display-follow (Windows): when this PC receives the "pull display" hotkey
(F18, sent by the Corne's host_* macro right after selecting this PC's BT
profile), switch the monitor to this PC's input over DDC/CI.

Native only: RegisterHotKey (user32) + DDC/CI via dxva2.dll. No extra apps.

Usage:
  .\corne-display-follow.ps1 -InputValue 17            # listen for F18 (HDMI1 = 17)
  .\corne-display-follow.ps1 -Probe                    # list monitors and current input
  .\corne-display-follow.ps1 -InputValue 15 -SetOnce   # switch once and exit (test)

VCP 0x60 input values (MCCS): DP = 15 (0x0F), HDMI1 = 17 (0x11), HDMI2 = 18 (0x12).
Dell reports the current input as 0xNNVV; the low byte is the active input.
#>
param(
    [int]$InputValue = 17,
    [switch]$Probe,
    [switch]$SetOnce,
    [string]$LogPath = "$env:LOCALAPPDATA\corne-display-follow\corne-display-follow.log"
)

$ErrorActionPreference = 'Stop'

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

public static class CorneFollow
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct PHYSICAL_MONITOR
    {
        public IntPtr hPhysicalMonitor;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
        public string szPhysicalMonitorDescription;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct MSG
    {
        public IntPtr hwnd; public uint message; public IntPtr wParam; public IntPtr lParam;
        public uint time; public int ptX; public int ptY;
    }

    delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdc, IntPtr lprcMonitor, IntPtr data);

    [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc cb, IntPtr data);
    [DllImport("user32.dll", SetLastError = true)] static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
    [DllImport("user32.dll")] static extern int GetMessage(out MSG msg, IntPtr hWnd, uint min, uint max);
    [DllImport("dxva2.dll")] static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, out uint count);
    [DllImport("dxva2.dll")] static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, uint count, [Out] PHYSICAL_MONITOR[] monitors);
    [DllImport("dxva2.dll")] static extern bool DestroyPhysicalMonitors(uint count, PHYSICAL_MONITOR[] monitors);
    [DllImport("dxva2.dll")] static extern bool SetVCPFeature(IntPtr hMonitor, byte code, uint value);
    [DllImport("dxva2.dll")] static extern bool GetVCPFeatureAndVCPFeatureReply(IntPtr hMonitor, byte code, IntPtr type, out uint current, out uint maximum);

    const byte VCP_INPUT = 0x60;
    const uint VK_F18 = 0x81;
    const uint MOD_NOREPEAT = 0x4000;
    const uint WM_HOTKEY = 0x0312;

    public static string LogFile;

    public static void Log(string message)
    {
        string line = DateTime.Now.ToString("s") + " " + message;
        Console.WriteLine(line);
        if (!string.IsNullOrEmpty(LogFile))
        {
            try { File.AppendAllText(LogFile, line + Environment.NewLine); } catch { }
        }
    }

    static List<PHYSICAL_MONITOR[]> OpenMonitors()
    {
        var result = new List<PHYSICAL_MONITOR[]>();
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, delegate (IntPtr h, IntPtr dc, IntPtr r, IntPtr d)
        {
            uint n;
            if (GetNumberOfPhysicalMonitorsFromHMONITOR(h, out n) && n > 0)
            {
                var arr = new PHYSICAL_MONITOR[n];
                if (GetPhysicalMonitorsFromHMONITOR(h, n, arr)) result.Add(arr);
            }
            return true;
        }, IntPtr.Zero);
        return result;
    }

    static void CloseMonitors(List<PHYSICAL_MONITOR[]> all)
    {
        foreach (var arr in all) DestroyPhysicalMonitors((uint)arr.Length, arr);
    }

    // Low byte of the current input for every DDC-capable monitor (-1 if no reply).
    public static void Probe()
    {
        var all = OpenMonitors();
        try
        {
            foreach (var arr in all)
                foreach (var m in arr)
                {
                    uint cur, max;
                    bool ok = GetVCPFeatureAndVCPFeatureReply(m.hPhysicalMonitor, VCP_INPUT, IntPtr.Zero, out cur, out max);
                    Log(string.Format("monitor '{0}': input {1}", m.szPhysicalMonitorDescription,
                        ok ? string.Format("0x{0:X4} (active 0x{1:X2} = {1})", cur, cur & 0xFF) : "no DDC reply"));
                }
            if (all.Count == 0) Log("no physical monitors found");
        }
        finally { CloseMonitors(all); }
    }

    static bool AllOnInput(List<PHYSICAL_MONITOR[]> all, uint input, out bool anyReplied)
    {
        anyReplied = false;
        bool allOk = true;
        foreach (var arr in all)
            foreach (var m in arr)
            {
                uint cur, max;
                if (GetVCPFeatureAndVCPFeatureReply(m.hPhysicalMonitor, VCP_INPUT, IntPtr.Zero, out cur, out max))
                {
                    anyReplied = true;
                    if ((cur & 0xFF) != input) allOk = false;
                }
            }
        return anyReplied && allOk;
    }

    // Switch every DDC-capable monitor to `input`, confirming and retrying because
    // DDC can briefly fail while the video link retrains after a switch.
    public static void SwitchTo(uint input, string reason)
    {
        for (int attempt = 1; attempt <= 5; attempt++)
        {
            var all = OpenMonitors();
            try
            {
                bool replied;
                if (attempt == 1 && AllOnInput(all, input, out replied))
                {
                    Log(reason + ": monitor already on input " + input);
                    return;
                }
                foreach (var arr in all)
                    foreach (var m in arr)
                        SetVCPFeature(m.hPhysicalMonitor, VCP_INPUT, input);
            }
            finally { CloseMonitors(all); }

            Thread.Sleep(1500);

            var check = OpenMonitors();
            try
            {
                bool replied;
                if (AllOnInput(check, input, out replied))
                {
                    Log(string.Format("{0}: switched monitor to input {1} (attempt {2})", reason, input, attempt));
                    return;
                }
                Log(string.Format("{0}: attempt {1} not confirmed{2}", reason, attempt, replied ? "" : " (no DDC reply)"));
            }
            finally { CloseMonitors(check); }
        }
        Log(reason + ": giving up after 5 attempts");
    }

    public static void Listen(uint input)
    {
        if (!RegisterHotKey(IntPtr.Zero, 1, MOD_NOREPEAT, VK_F18))
        {
            Log("RegisterHotKey(F18) failed: error " + Marshal.GetLastWin32Error() + " (another program owns F18?)");
            return;
        }
        Log("listening for F18; target input " + input);
        MSG msg;
        while (GetMessage(out msg, IntPtr.Zero, 0, 0) > 0)
        {
            if (msg.message == WM_HOTKEY) SwitchTo(input, "F18 received");
        }
    }
}
'@

$logDir = Split-Path -Parent $LogPath
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir | Out-Null }
[CorneFollow]::LogFile = $LogPath

if ($Probe) { [CorneFollow]::Probe(); return }
if ($SetOnce) { [CorneFollow]::SwitchTo([uint32]$InputValue, "manual"); return }
[CorneFollow]::Listen([uint32]$InputValue)
