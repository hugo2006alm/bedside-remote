namespace BedsideRemote.Core;

// Local evidence only. Never serialize window handles, thread/process IDs or package identities.
public readonly record struct WindowOwner(nint Window, uint Thread, uint Process)
{
    public bool Valid => Window != 0 && Thread != 0 && Process != 0;
}

public sealed record ForegroundContext(int Version, string? ForegroundAppId)
{
    public static readonly ForegroundContext Unknown = new(1, null);
    public const string SpotifyFamily = "SpotifyAB.SpotifyMusic_zpdnekdrzrea0";
    public const string SpotifyApplication = SpotifyFamily + "!Spotify";

    public static bool IsSpotify(string? packageFamily, string? applicationId) =>
        packageFamily == SpotifyFamily && applicationId == SpotifyApplication;

    // A selected remote session, installed app or background player is not a focus observation.
    public static ForegroundContext Sample(Func<bool> interactive, Func<WindowOwner> capture, Func<uint, bool> spotify)
    {
        if (!interactive()) return Unknown;
        var before = capture();
        if (!before.Valid || !spotify(before.Process)) return Unknown;
        return capture() == before && interactive() ? new(1, "spotify") : Unknown;
    }
}
