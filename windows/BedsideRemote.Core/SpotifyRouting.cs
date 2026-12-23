using System.Text.Json.Serialization;

namespace BedsideRemote.Core;

// These observations never appear in the LAN model. They identify a process/window
// and an exact retained OS media session, not a label, current-session guess or hotkey.
// Explicit one-shot native diagnostic evidence; no song, artist, timeline numbers,
// account, file path, app identity, HWND, PID or other session details leave it.
public sealed record SpotifyNativeProbeEvidence(string Status, bool ExactForeground = false,
    bool ManagerAvailable = false, bool UniqueExactSession = false, bool StableProjection = false,
    bool AdvertisesPlayPause = false, bool AdvertisesPrevious = false, bool AdvertisesNext = false,
    bool AdvertisesSeek = false);

public readonly record struct SpotifyFocus(WindowOwner Owner, long Generation);
public sealed record SpotifySessionCandidate(string SourceAppUserModelId, object Identity);
public sealed record SpotifyTimeline(double Position, double Duration, double Min, double Max)
{
    public const double MaxSeconds = 604800; // Seven days; bounded conversion to Windows ticks.
    [JsonIgnore]
    public bool Valid =>
        double.IsFinite(Position) && double.IsFinite(Duration) && double.IsFinite(Min) && double.IsFinite(Max)
        && Duration > 0 && Duration <= MaxSeconds && Position >= 0 && Position <= Duration
        && Min >= 0 && Max <= Duration && Max > Min;
    public bool Contains(double value) => Valid && double.IsFinite(value) && value >= Min && value <= Max;
}

public sealed record SpotifyPlayback(string Title, string Artist, bool Paused, string[] Capabilities, SpotifyTimeline? Timeline)
{
    public static readonly string[] Commands = ["playPause", "previous", "next", "seek"];
    [JsonIgnore]
    public bool Valid =>
        Title.Length <= 128 && Artist.Length <= 128
        && !Title.Any(char.IsControl) && !Artist.Any(char.IsControl)
        && Capabilities.Length is > 0 and <= 4 && Capabilities.Distinct(StringComparer.Ordinal).Count() == Capabilities.Length
        && Capabilities.All(c => Commands.Contains(c, StringComparer.Ordinal))
        && (Timeline == null || Timeline.Valid)
        && (!Capabilities.Contains("seek", StringComparer.Ordinal) || Timeline?.Valid == true);

    public bool Admits(string command, double? position) =>
        Valid && Capabilities.Contains(command, StringComparer.Ordinal)
        && (command == "seek" ? position is double value && Timeline?.Contains(value) == true : position == null);

    // Media progress may change without replacing a render/gesture ticket.
    public bool SameControlShape(SpotifyPlayback other) =>
        Title == other.Title && Artist == other.Artist && Paused == other.Paused
        && Capabilities.SequenceEqual(other.Capabilities, StringComparer.Ordinal)
        && Timeline?.Duration == other.Timeline?.Duration && Timeline?.Min == other.Timeline?.Min
        && Timeline?.Max == other.Timeline?.Max;

    public static string Clean(string? value) => new((value ?? "").Where(c => !char.IsControl(c)).Take(128).ToArray());
}

public sealed record SpotifyObservation(SpotifyFocus Focus, long SessionsGeneration, long MediaGeneration,
    SpotifySessionCandidate Session, SpotifyPlayback Playback)
{
    public bool Valid => Focus.Owner.Valid && Session.SourceAppUserModelId == ForegroundContext.SpotifyApplication && Playback.Valid;

    public bool SameRoute(SpotifyObservation other) =>
        Valid && other.Valid && Focus == other.Focus && SessionsGeneration == other.SessionsGeneration
        && MediaGeneration == other.MediaGeneration && ReferenceEquals(Session.Identity, other.Session.Identity)
        && Playback.SameControlShape(other.Playback);

    // A duplicated source identifier is ambiguous even if one session happens to be playing.
    public static SpotifySessionCandidate? UniqueStoreSession(IEnumerable<SpotifySessionCandidate> sessions)
    {
        SpotifySessionCandidate? result = null;
        foreach (var session in sessions)
        {
            if (session.SourceAppUserModelId != ForegroundContext.SpotifyApplication) continue;
            if (result != null) return null;
            result = session;
        }
        return result;
    }
}

public sealed record SpotifyTarget(string RouteId, SpotifyPlayback Playback);
public sealed record SpotifyTargetEnvelope(int Version, SpotifyTarget? Target)
{
    public static readonly SpotifyTargetEnvelope Unavailable = new(1, null);
}

/// <summary>Adapter must corroborate the exact focus/session against the operating system,
/// recheck the selected session's current capabilities and validate authorization immediately
/// before invoking that exact session. An admitted asynchronous OS operation may subsequently
/// finish; no retry or fallback is permitted.</summary>
public interface ISpotifyTargetSource
{
    Task<SpotifyObservation?> CaptureAsync(CancellationToken token);
    Task<bool> DispatchAsync(SpotifyObservation observation, string command, double? position,
        Func<bool> stillAuthorized, CancellationToken token);
}

/// <summary>One non-queued operation at a time; per paired-device opaque leases; no global media
/// command. A new focus, session, capability or media generation retires an old ticket.
/// A command consumes all existing leases before dispatch, so another command needs fresh state.</summary>
public sealed class SpotifyTargetBroker(ISpotifyTargetSource source, TimeProvider? clock = null)
{
    private readonly TimeProvider time = clock ?? TimeProvider.System;
    private readonly SemaphoreSlim operation = new(1);
    private sealed record Lease(string RouteId, SpotifyObservation Observation, long SampledAt);
    private readonly Dictionary<string, Lease> leases = new(StringComparer.Ordinal);
    private static readonly TimeSpan Freshness = TimeSpan.FromSeconds(3);

    private bool Fresh(Lease lease) => time.GetElapsedTime(lease.SampledAt) < Freshness;
    private void Prune()
    {
        foreach (var entry in leases.Where(x => !Fresh(x.Value)).ToArray()) leases.Remove(entry.Key);
    }

    public async Task<SpotifyTargetEnvelope> ReadAsync(string deviceId, Func<bool> stillAuthorized, CancellationToken token)
    {
        if (!await operation.WaitAsync(0, token)) return SpotifyTargetEnvelope.Unavailable;
        try
        {
            Prune();
            if (!stillAuthorized()) { leases.Remove(deviceId); return SpotifyTargetEnvelope.Unavailable; }
            var sampledAt = time.GetTimestamp();
            var observation = await source.CaptureAsync(token);
            token.ThrowIfCancellationRequested();
            if (observation?.Valid != true || time.GetElapsedTime(sampledAt) >= Freshness)
            {
                // A sampled global absence, invalid result or too-slow result is
                // evidence that every earlier peer route is no longer trustworthy.
                leases.Clear();
                return SpotifyTargetEnvelope.Unavailable;
            }
            // Existing peers retain a lease only to the same exact observation.
            foreach (var entry in leases.Where(x => !x.Value.Observation.SameRoute(observation)).ToArray())
                leases.Remove(entry.Key);
            if (!stillAuthorized()) { leases.Remove(deviceId); return SpotifyTargetEnvelope.Unavailable; }
            token.ThrowIfCancellationRequested();
            if (time.GetElapsedTime(sampledAt) >= Freshness) { leases.Clear(); return SpotifyTargetEnvelope.Unavailable; }
            if (!leases.TryGetValue(deviceId, out var current) && leases.Count >= 20)
                return SpotifyTargetEnvelope.Unavailable;
            var lease = new Lease(current?.RouteId ?? Guid.NewGuid().ToString("D"), observation, sampledAt);
            leases[deviceId] = lease;
            return new(1, new(lease.RouteId, observation.Playback));
        }
        catch (OperationCanceledException) { leases.Clear(); throw; }
        catch (Exception ex) when (ex is InvalidOperationException or UnauthorizedAccessException or IOException or TimeoutException)
        { leases.Clear(); return SpotifyTargetEnvelope.Unavailable; }
        finally { operation.Release(); }
    }

    public async Task<bool> ExecuteAsync(string deviceId, string routeId, string command, double? position,
        Func<bool> stillAuthorized, CancellationToken token)
    {
        if (!await operation.WaitAsync(0, token)) return false; // Never queue a media action.
        try
        {
            Prune();
            if (!stillAuthorized() || !leases.TryGetValue(deviceId, out var lease) || lease.RouteId != routeId
                || !lease.Observation.Playback.Admits(command, position)) return false;
            var current = await source.CaptureAsync(token);
            token.ThrowIfCancellationRequested();
            if (current?.Valid != true || !lease.Observation.SameRoute(current))
            {
                // This was an actual observation of changed or missing global target
                // state. No peer can reuse a pre-loss route after A→B→A.
                leases.Clear();
                return false;
            }
            // The retained lease's original monotonic deadline is never extended by
            // revalidation. The native source must call this combined predicate just
            // before the exact retained OS operation, after its final capability checks.
            bool MayAdmit() => !token.IsCancellationRequested && Fresh(lease) && stillAuthorized()
                && Fresh(lease) && !token.IsCancellationRequested;
            if (!current.Playback.Admits(command, position) || !MayAdmit())
            {
                leases.Remove(deviceId);
                return false;
            }
            // A successful or failed native request may change the state. Do not reuse any
            // previously issued lease or retarget to another session.
            leases.Clear();
            return await source.DispatchAsync(current, command, position, MayAdmit, token);
        }
        catch (OperationCanceledException) { leases.Clear(); throw; }
        catch (Exception ex) when (ex is InvalidOperationException or UnauthorizedAccessException or IOException or TimeoutException)
        { leases.Clear(); return false; }
        finally { operation.Release(); }
    }
}
