namespace BedsideRemote.Core;

/// <summary>Local evidence only. Never accept these fields from a remote.
/// Rotate FocusEpoch on any loss of focus, ambiguity or observer reset;
/// rotate WindowLifetime even when Windows recycles the same handle.</summary>
public readonly record struct VlcObservation(
    Guid Computer, Guid Connection, int ProcessId, long ProcessStart,
    nint Window, Guid WindowLifetime, Guid FocusEpoch, Guid Playback,
    bool TrustedVlcImage, bool ForegroundQtMainWindow, int InstanceCount,
    TimeSpan ObservedAt);

/// <summary>Offline continuity check, not authorization or a dispatcher.</summary>
public sealed class VlcTargetGuard
{
    private readonly VlcObservation selected;
    private readonly VlcTransportAction action;
    private int consumed;

    private VlcTargetGuard(VlcObservation selected, VlcTransportAction action)
    {
        this.selected = selected;
        this.action = action;
    }

    private static bool Eligible(VlcObservation item) =>
        item.Computer != Guid.Empty && item.Connection != Guid.Empty &&
        item.ProcessId > 0 && item.ProcessStart > 0 && item.Window != 0 &&
        item.WindowLifetime != Guid.Empty && item.FocusEpoch != Guid.Empty &&
        item.Playback != Guid.Empty && item.TrustedVlcImage &&
        item.ForegroundQtMainWindow && item.InstanceCount == 1 &&
        item.ObservedAt >= TimeSpan.Zero;

    public static VlcTargetGuard? Capture(VlcObservation target, VlcTransportAction action) =>
        Eligible(target) && VlcTransportPlan.DescribeAppCommand(action) != null
            ? new VlcTargetGuard(target, action) : null;

    // All times are elapsed since the same local monotonic origin. This
    // conservative fixture budget is not a measured native latency target.
    public bool MatchesOnce(VlcObservation current, VlcTransportAction requested, TimeSpan now)
    {
        if (Interlocked.Exchange(ref consumed, 1) != 0) return false;
        return action == requested && current.ObservedAt > selected.ObservedAt &&
            now >= current.ObservedAt && now - selected.ObservedAt <= TimeSpan.FromMilliseconds(250) &&
            current == (selected with { ObservedAt = current.ObservedAt });
    }
}
