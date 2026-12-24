namespace BedsideRemote.Core;

/// <summary>Recognize only the official v5 current-user default executable location.
/// A launcher path is not a trusted playback provider identity or authorization.</summary>
public static class StremioInstall
{
    public const string ShellExecutable = "stremio-shell-ng.exe";

    public static string? SelectDefaultShell(string? localAppData, Func<string, bool> exists)
    {
        if (string.IsNullOrWhiteSpace(localAppData) || !Path.IsPathFullyQualified(localAppData)) return null;
        // Both official x64 and ARM64 Inno Setup scripts at c03b69b use {autopf}\Stremio,
        // PrivilegesRequired=lowest and the same executable name. No recursive search or
        // new registry lookup. A non-default install remains unsupported by this probe.
        var candidate = Path.Combine(localAppData, "Programs", "Stremio", ShellExecutable);
        return exists(candidate) ? candidate : null;
    }
}
