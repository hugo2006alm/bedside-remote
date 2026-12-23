using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using BedsideRemote.Core;
using Microsoft.Win32;
using Windows.Foundation;
using Windows.Media.Control;

namespace BedsideRemote.Agent;

internal interface ISpotifySourceLifetime : ISpotifyTargetSource, IDisposable { }

// Native app support is optional. No global current-session/key fallback, account
// access, process image-name matching, package identity alteration or new manifest
// capability. Windows may deny GSMTC to this unpackaged desktop process.
[SupportedOSPlatform("windows10.0.17763")]
internal sealed class WindowsSpotifySource : ISpotifySourceLifetime
{
    private readonly WinEventProc eventCallback;
    private readonly GCHandle callbackRoot;
    private readonly nint foregroundHook;
    private readonly nint desktopHook;
    private readonly SpotifyNativeOperationFence operations = new();
    private GlobalSystemMediaTransportControlsSessionManager? manager;
    private GlobalSystemMediaTransportControlsSession? tracked;
    private long focusGeneration;
    private long sessionsGeneration;
    private long mediaGeneration;
    private int disposed;

    // Constructed on the WPF message-loop thread; only invalidate a generation.
    // No focus HWND, event timestamps, app names or history are retained by a hook.
    private WindowsSpotifySource()
    {
        eventCallback = (_, _, _, _, _, _, _) => Interlocked.Increment(ref focusGeneration);
        callbackRoot = GCHandle.Alloc(eventCallback);
        try
        {
            foregroundHook = SetWinEventHook(3, 3, 0, eventCallback, 0, 0, 0);
            desktopHook = SetWinEventHook(0x20, 0x20, 0, eventCallback, 0, 0, 0);
            if (foregroundHook == 0 || desktopHook == 0) throw new InvalidOperationException("Foreground observation unavailable.");
            SystemEvents.SessionSwitch += OnSessionSwitch;
        }
        catch
        {
            if (foregroundHook != 0) UnhookWinEvent(foregroundHook);
            if (desktopHook != 0) UnhookWinEvent(desktopHook);
            callbackRoot.Free();
            throw;
        }
    }

    internal static ISpotifySourceLifetime? TryCreate()
    {
        try { return new WindowsSpotifySource(); }
        catch (Exception ex) when (ex is InvalidOperationException or ExternalException or UnauthorizedAccessException)
        { return null; }
    }

    private void OnSessionSwitch(object sender, SessionSwitchEventArgs args) => Interlocked.Increment(ref focusGeneration);
    private void OnSessionsChanged(GlobalSystemMediaTransportControlsSessionManager sender, SessionsChangedEventArgs args) =>
        Interlocked.Increment(ref sessionsGeneration);
    private void OnMediaChanged(GlobalSystemMediaTransportControlsSession sender, MediaPropertiesChangedEventArgs args) =>
        Interlocked.Increment(ref mediaGeneration);

    private SpotifyFocus? ReadFocus()
    {
        if (Volatile.Read(ref disposed) != 0) return null;
        var epoch = Interlocked.Read(ref focusGeneration);
        var owner = WindowsForeground.SpotifyOwner();
        return owner is { } exact && Interlocked.Read(ref focusGeneration) == epoch
            ? new SpotifyFocus(exact, epoch) : null;
    }

    private async Task<GlobalSystemMediaTransportControlsSessionManager> GetManagerAsync(CancellationToken token)
    {
        if (manager != null) return manager;
        var instance = await GlobalSystemMediaTransportControlsSessionManager.RequestAsync().AsTask(token);
        token.ThrowIfCancellationRequested();
        if (Volatile.Read(ref disposed) != 0) throw new OperationCanceledException(token);
        instance.SessionsChanged += OnSessionsChanged;
        manager = instance;
        return instance;
    }

    // Never call GetCurrentSession: Windows' current session is not the focused app.
    private static GlobalSystemMediaTransportControlsSession? Unique(GlobalSystemMediaTransportControlsSessionManager value)
    {
        var list = value.GetSessions();
        if (list.Count > 128) return null;
        var candidates = list.Select(session => new SpotifySessionCandidate(session.SourceAppUserModelId, session));
        return SpotifyObservation.UniqueStoreSession(candidates)?.Identity as GlobalSystemMediaTransportControlsSession;
    }

    private void Track(GlobalSystemMediaTransportControlsSession? session)
    {
        if (ReferenceEquals(tracked, session)) return;
        if (tracked != null) tracked.MediaPropertiesChanged -= OnMediaChanged;
        tracked = session;
        Interlocked.Increment(ref mediaGeneration);
        if (session != null) session.MediaPropertiesChanged += OnMediaChanged;
    }

    // Use the OS-reported position, not a made-up continuously running clock.
    // Nonzero media start offsets and incomplete ranges are deliberately unsupported.
    private static SpotifyPlayback? ReadPlayback(GlobalSystemMediaTransportControlsSession session, string title, string artist)
    {
        var info = session.GetPlaybackInfo();
        if (info.PlaybackStatus is not (GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing
            or GlobalSystemMediaTransportControlsSessionPlaybackStatus.Paused)) return null;
        var paused = info.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Paused;
        var controls = info.Controls;
        var timeline = session.GetTimelineProperties();
        SpotifyTimeline? time = null;
        if (timeline.StartTime == TimeSpan.Zero && timeline.LastUpdatedTime != default
            && timeline.LastUpdatedTime <= DateTimeOffset.UtcNow.AddSeconds(5)
            && (paused || timeline.LastUpdatedTime >= DateTimeOffset.UtcNow.AddSeconds(-30)))
        {
            var candidate = new SpotifyTimeline(timeline.Position.TotalSeconds, timeline.EndTime.TotalSeconds,
                timeline.MinSeekTime.TotalSeconds, timeline.MaxSeekTime.TotalSeconds);
            if (candidate.Valid) time = candidate;
        }
        var capabilities = new List<string>(4);
        if (controls.IsPreviousEnabled) capabilities.Add("previous");
        if (controls.IsPlayPauseToggleEnabled || (paused ? controls.IsPlayEnabled : controls.IsPauseEnabled))
            capabilities.Add("playPause");
        if (controls.IsNextEnabled) capabilities.Add("next");
        if (controls.IsPlaybackPositionEnabled && time != null) capabilities.Add("seek");
        var result = new SpotifyPlayback(title, artist, paused, capabilities.ToArray(), time);
        return result.Valid ? result : null;
    }

    private bool StillExact(SpotifyFocus focus, long sessions, long media,
        GlobalSystemMediaTransportControlsSession session)
    {
        return manager != null && Volatile.Read(ref disposed) == 0 &&
            ReadFocus() == focus && Interlocked.Read(ref sessionsGeneration) == sessions &&
            Interlocked.Read(ref mediaGeneration) == media && ReferenceEquals(tracked, session) &&
            ReferenceEquals(Unique(manager), session) && ReadFocus() == focus &&
            Interlocked.Read(ref sessionsGeneration) == sessions && Interlocked.Read(ref mediaGeneration) == media;
    }

    // Only the explicit local validation command calls this. It never requests
    // media properties, dispatches controls or starts any network/agent service.
    // Stable samples are necessary evidence, not proof of atomic OS routing.
    internal async Task<SpotifyNativeProbeEvidence> ProbeReadOnlyAsync(CancellationToken token)
    {
        try
        {
            token.ThrowIfCancellationRequested();
            var focus = ReadFocus();
            if (focus == null) { Track(null); return new("unverifiedForeground"); }
            var value = await GetManagerAsync(token);
            if (ReadFocus() != focus) { Track(null); return new("unstableOrChangedSession"); }
            var sessions = Interlocked.Read(ref sessionsGeneration);
            var session = Unique(value);
            Track(session);
            if (session == null) return new("missingOrAmbiguousSession", true, true);
            var media = Interlocked.Read(ref mediaGeneration);
            for (var index = 0; index < 3; index++)
            {
                if (!StillExact(focus.Value, sessions, media, session))
                    return new("unstableOrChangedSession", true, true, true);
                if (index < 2) await Task.Delay(TimeSpan.FromMilliseconds(150), token);
            }
            // Read only the capability shape; the empty strings prevent any
            // private track metadata from being fetched or returned by this probe.
            var playback = ReadPlayback(session, "", "");
            if (!StillExact(focus.Value, sessions, media, session))
                return new("unstableOrChangedSession", true, true, true);
            if (playback == null) return new("noEligiblePlayback", true, true, true, true);
            return new("advertisedOnly", true, true, true, true,
                playback.Admits("playPause", null), playback.Admits("previous", null),
                playback.Admits("next", null), playback.Capabilities.Contains("seek", StringComparer.Ordinal));
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException or UnauthorizedAccessException or NotSupportedException)
        { return new("observationUnavailable"); }
    }

    public async Task<SpotifyObservation?> CaptureAsync(CancellationToken token)
    {
        try
        {
            token.ThrowIfCancellationRequested();
            if (!operations.Ready) return null;
            var focus = ReadFocus();
            if (focus == null) { Track(null); return null; }
            var value = await GetManagerAsync(token);
            if (ReadFocus() != focus) { Track(null); return null; }
            var sessions = Interlocked.Read(ref sessionsGeneration);
            var session = Unique(value);
            Track(session);
            if (session == null) return null;
            var media = Interlocked.Read(ref mediaGeneration);
            if (!StillExact(focus.Value, sessions, media, session)) return null;
            // Do not fetch metadata from non-Spotify sessions or read thumbnails.
            string title = "", artist = "";
            try
            {
                var properties = await session.TryGetMediaPropertiesAsync().AsTask(token);
                title = SpotifyPlayback.Clean(properties.Title);
                artist = SpotifyPlayback.Clean(properties.Artist);
            }
            catch (Exception ex) when (ex is COMException or InvalidOperationException or UnauthorizedAccessException)
            { /* Not available is not fabricated. The exact session is checked again. */ }
            token.ThrowIfCancellationRequested();
            var playback = ReadPlayback(session, title, artist);
            if (playback == null || !StillExact(focus.Value, sessions, media, session)) return null;
            return new(focus.Value, sessions, media,
                new SpotifySessionCandidate(session.SourceAppUserModelId, session), playback);
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException or UnauthorizedAccessException or NotSupportedException)
        { return null; } // WinRT availability/access varies; never request another permission or use media keys.
    }

    public async Task<bool> DispatchAsync(SpotifyObservation observation, string command, double? position,
        Func<bool> stillAuthorized, CancellationToken token)
    {
        try
        {
            token.ThrowIfCancellationRequested();
            if (!operations.Ready || observation.Session.Identity is not GlobalSystemMediaTransportControlsSession session
                || !observation.Valid || !stillAuthorized()
                || !StillExact(observation.Focus, observation.SessionsGeneration, observation.MediaGeneration, session))
                return false;
            return await operations.DispatchAsync(() =>
            {
                // Re-read the current capability/range inside exclusive native
                // admission; do not retain an earlier seek range across the gate.
                if (token.IsCancellationRequested || !stillAuthorized() ||
                    !StillExact(observation.Focus, observation.SessionsGeneration, observation.MediaGeneration, session))
                    return null;
                var latest = ReadPlayback(session, observation.Playback.Title, observation.Playback.Artist);
                if (latest == null || !latest.SameControlShape(observation.Playback) || !latest.Admits(command, position)) return null;
                var info = session.GetPlaybackInfo();
                var controls = info.Controls;
                if (info.PlaybackStatus != (latest.Paused ? GlobalSystemMediaTransportControlsSessionPlaybackStatus.Paused
                        : GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing)) return null;
                // The broker predicate includes the original lease deadline as well as
                // authorization and cancellation. Call LAST after all OS reads.
                if (!StillExact(observation.Focus, observation.SessionsGeneration, observation.MediaGeneration, session)
                    || !stillAuthorized() || token.IsCancellationRequested)
                    return null; // No OS operation was admitted.
                IAsyncOperation<bool>? pending = command switch
                {
                    "playPause" when controls.IsPlayPauseToggleEnabled => session.TryTogglePlayPauseAsync(),
                    "playPause" when latest.Paused && controls.IsPlayEnabled => session.TryPlayAsync(),
                    "playPause" when !latest.Paused && controls.IsPauseEnabled => session.TryPauseAsync(),
                    "next" when controls.IsNextEnabled => session.TrySkipNextAsync(),
                    "previous" when controls.IsPreviousEnabled => session.TrySkipPreviousAsync(),
                    "seek" when controls.IsPlaybackPositionEnabled && position is double requested
                        && latest.Timeline?.Contains(requested) == true
                        => session.TryChangePlaybackPositionAsync(TimeSpan.FromSeconds(requested).Ticks),
                    _ => null
                };
                // The caller's deadline only limits the wait; the exact already
                // dispatched OS operation remains fenced until its real settlement.
                return pending?.AsTask();
            }, token);
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException or UnauthorizedAccessException or NotSupportedException)
        { return false; }
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref disposed, 1) != 0) return;
        Interlocked.Increment(ref focusGeneration);
        SystemEvents.SessionSwitch -= OnSessionSwitch;
        if (manager != null) manager.SessionsChanged -= OnSessionsChanged;
        Track(null);
        UnhookWinEvent(foregroundHook);
        UnhookWinEvent(desktopHook);
        callbackRoot.Free();
    }

    private delegate void WinEventProc(nint hook, uint type, nint hwnd, int objectId, int childId, uint thread, uint time);
    [DllImport("user32.dll")] private static extern nint SetWinEventHook(uint first, uint last, nint module, WinEventProc callback, uint process, uint thread, uint flags);
    [DllImport("user32.dll")] private static extern bool UnhookWinEvent(nint hook);
}
