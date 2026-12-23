using System.Runtime.InteropServices;
using System.Text;
using BedsideRemote.Core;
using Microsoft.Win32.SafeHandles;

namespace BedsideRemote.Agent;

internal static class WindowsForeground
{
    internal static ForegroundContext Read() => ForegroundContext.Sample(OnLocalInputDesktop, GetOwner, IsSpotify);
    internal static WindowOwner? SpotifyOwner() => ForegroundContext.SpotifyOwner(OnLocalInputDesktop, GetOwner, IsSpotify);

    private static WindowOwner GetOwner()
    {
        var window = GetForegroundWindow();
        if (window == 0) return default;
        var thread = GetWindowThreadProcessId(window, out var process);
        return new(window, thread, process);
    }

    private static bool OnLocalInputDesktop()
    {
        var activeSession = WTSGetActiveConsoleSessionId();
        if (activeSession == uint.MaxValue ||
            !ProcessIdToSessionId((uint)Environment.ProcessId, out var session) || activeSession != session)
            return false; // Includes disconnected or non-console agent sessions.
        var desktop = OpenInputDesktop(0, false, 0x0001 /* DESKTOP_READOBJECTS */);
        if (desktop == 0) return false;
        try
        {
            var name = new StringBuilder(64);
            return GetUserObjectInformationW(desktop, 2 /* UOI_NAME */, name, name.Capacity * sizeof(char), out _)
                && name.ToString().Equals("Default", StringComparison.OrdinalIgnoreCase);
        }
        finally { CloseDesktop(desktop); }
    }

    private static bool IsSpotify(uint pid)
    {
        using var process = OpenProcess(0x1000 /* PROCESS_QUERY_LIMITED_INFORMATION */, false, pid);
        if (process.IsInvalid) return false;
        // Fixed bounds: an oversized, unpackaged, inaccessible or disappearing process is unknown.
        var family = new StringBuilder(128);
        uint familyLength = (uint)family.Capacity;
        if (GetPackageFamilyName(process, ref familyLength, family) != 0) return false;
        var app = new StringBuilder(256);
        uint appLength = (uint)app.Capacity;
        return GetApplicationUserModelId(process, ref appLength, app) == 0 && ForegroundContext.IsSpotify(family.ToString(), app.ToString());
    }

    [DllImport("user32.dll")] private static extern nint GetForegroundWindow();
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(nint window, out uint pid);
    [DllImport("kernel32.dll")] private static extern uint WTSGetActiveConsoleSessionId();
    [DllImport("kernel32.dll")] private static extern bool ProcessIdToSessionId(uint process, out uint session);
    [DllImport("user32.dll")] private static extern nint OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern bool GetUserObjectInformationW(nint handle, int index, StringBuilder value, int bytes, out int needed);
    [DllImport("user32.dll")] private static extern bool CloseDesktop(nint desktop);
    [DllImport("kernel32.dll")] private static extern SafeProcessHandle OpenProcess(uint rights, bool inherit, uint process);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int GetPackageFamilyName(SafeProcessHandle process, ref uint length, StringBuilder name);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int GetApplicationUserModelId(SafeProcessHandle process, ref uint length, StringBuilder id);
}
