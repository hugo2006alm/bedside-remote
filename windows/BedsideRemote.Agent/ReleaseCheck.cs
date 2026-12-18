using System.Net;
using System.Net.Http;
using System.Reflection;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace BedsideRemote.Agent;

internal sealed partial class ReleaseCheck
{
    private static readonly Uri Source = new("https://api.github.com/repos/hugo2006alm/bedside-remote/releases?per_page=6");
    private const string ReleasePage = "https://github.com/hugo2006alm/bedside-remote/releases/tag/";
    private static readonly HttpClient Client = new(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false })
    {
        Timeout = TimeSpan.FromSeconds(8),
        MaxResponseContentBufferSize = 256 * 1024
    };

    private readonly record struct Edition(Version Number, int Channel, int Counter) : IComparable<Edition>
    {
        public int CompareTo(Edition other)
        {
            var order = Number.CompareTo(other.Number);
            if (order != 0) return order;
            order = Channel.CompareTo(other.Channel);
            return order != 0 ? order : Counter.CompareTo(other.Counter);
        }
    }

    public sealed record Notice(string Tag, Uri Page);

    public static string Installed { get; } =
        (typeof(ReleaseCheck).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion ?? "0.0.0").Split('+')[0];

    public static async Task<Notice?> CheckAsync()
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, Source);
        request.Headers.UserAgent.ParseAdd("BedsideRemote");
        request.Headers.Accept.ParseAdd("application/vnd.github+json");
        using var response = await Client.SendAsync(request);
        if (response.StatusCode != HttpStatusCode.OK) throw new HttpRequestException("The official release index could not be read.");
        using var data = await response.Content.ReadAsStreamAsync();
        using var releases = await JsonDocument.ParseAsync(data);
        return Select(releases.RootElement, Installed);
    }

    internal static Notice? Select(JsonElement releases, string installed)
    {
        if (releases.ValueKind != JsonValueKind.Array || releases.GetArrayLength() > 6 || !Parse(installed, out var current))
            throw new FormatException("Invalid release metadata.");
        var best = current;
        Notice? result = null;
        foreach (var release in releases.EnumerateArray())
        {
            if (release.ValueKind != JsonValueKind.Object || !release.TryGetProperty("draft", out var draft) || draft.ValueKind != JsonValueKind.False ||
                Read(release, "tag_name") is not { } tag || !tag.StartsWith('v') || !Parse(tag[1..], out var candidate) ||
                candidate.CompareTo(best) <= 0 ||
                !release.TryGetProperty("assets", out var assets) || assets.ValueKind != JsonValueKind.Array || assets.GetArrayLength() > 40)
                continue;
            var files = assets.EnumerateArray().Where(a => a.ValueKind == JsonValueKind.Object && Read(a, "state") == "uploaded")
                .Where(a => (Read(a, "digest") is { } digest && AssetDigest().IsMatch(digest))).Select(a => Read(a, "name")).ToHashSet();
            if (!files.Contains($"bedside-remote-windows-x64-{tag}-setup.exe") || !files.Contains("SHA256SUMS.txt"))
                continue;
            best = candidate;
            result = new Notice(tag, new Uri(ReleasePage + tag));
        }
        // Never download or run the setup executable from this check. Current alpha Windows packages are unsigned.
        return result;
    }

    private static string? Read(JsonElement value, string name) =>
        value.TryGetProperty(name, out var prop) && prop.ValueKind == JsonValueKind.String ? prop.GetString() : null;

    private static bool Parse(string raw, out Edition result)
    {
        var match = Format().Match(raw);
        if (!match.Success) { result = default; return false; }
        var channel = match.Groups[2].Value switch { "alpha" => 0, "beta" => 1, _ => 2 };
        result = new Edition(Version.Parse(match.Groups[1].Value), channel, channel == 2 ? 0 : int.Parse(match.Groups[3].Value, System.Globalization.CultureInfo.InvariantCulture));
        return true;
    }

    [GeneratedRegex(@"\A((?:0|[1-9][0-9]{0,8})\.(?:0|[1-9][0-9]{0,8})\.(?:0|[1-9][0-9]{0,8}))(?:-(alpha|beta)\.([1-9][0-9]{0,8}))?\z", RegexOptions.CultureInvariant)]
    private static partial Regex Format();
    [GeneratedRegex(@"\Asha256:[a-f0-9]{64}\z", RegexOptions.CultureInvariant)]
    private static partial Regex AssetDigest();
}
