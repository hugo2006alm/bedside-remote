namespace BedsideRemote.Core;

/// <summary>Source-backed command vocabulary for the VLC 3.0.23 Qt Windows
/// transport feasibility fixture. This is not a capability advertisement,
/// playback target, protocol action or authorization to send a message.</summary>
public enum VlcTransportAction
{
    Play,
    Pause,
    TogglePlayPause,
    Previous,
    Next,
    Stop
}

public static class VlcTransportPlan
{
    // Do not infer seek from fast forward/rewind: VLC handles those as
    // playback rate adjustments. No record/open/help/volume commands.
    // See docs/vlc-routing.md for the pinned upstream handler.
    public static int? DescribeAppCommand(VlcTransportAction action) => action switch
    {
        VlcTransportAction.Play => 46,
        VlcTransportAction.Pause => 47,
        VlcTransportAction.TogglePlayPause => 14,
        VlcTransportAction.Previous => 12,
        VlcTransportAction.Next => 11,
        VlcTransportAction.Stop => 13,
        _ => null
    };
}
