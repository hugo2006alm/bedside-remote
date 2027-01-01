using System.Buffers.Binary;
using System.Net;
using System.Text;
using System.Text.Json;
using BedsideRemote.Core;

var passed = 0;
void Check(bool condition, string message) { if (!condition) throw new Exception(message); passed++; }
Check(VlcTransportPlan.DescribeAppCommand(VlcTransportAction.Play) == 46
    && VlcTransportPlan.DescribeAppCommand(VlcTransportAction.Pause) == 47
    && VlcTransportPlan.DescribeAppCommand(VlcTransportAction.TogglePlayPause) == 14
    && VlcTransportPlan.DescribeAppCommand(VlcTransportAction.Previous) == 12
    && VlcTransportPlan.DescribeAppCommand(VlcTransportAction.Next) == 11
    && VlcTransportPlan.DescribeAppCommand(VlcTransportAction.Stop) == 13,
    "VLC source-backed transport plan maps only verified semantic candidates");
Check(Enum.GetNames<VlcTransportAction>().Length == 6
    && VlcTransportPlan.DescribeAppCommand((VlcTransportAction)(-1)) == null
    && VlcTransportPlan.DescribeAppCommand((VlcTransportAction)49) == null
    && VlcTransportPlan.DescribeAppCommand((VlcTransportAction)50) == null,
    "Undefined and raw fast-forward/rewind values do not become planned actions; seek is not supported");
{
    const VlcTransportAction pauseVlc = VlcTransportAction.Pause;
    var token = new Guid("10000000-0000-0000-0000-000000000001");
    var other = new Guid("20000000-0000-0000-0000-000000000002");
    var selectedVlc = new VlcObservation(token, token, 11, 12, 13, token, token, token,
        true, true, 1, TimeSpan.FromSeconds(1));
    var observed = selectedVlc with { ObservedAt = TimeSpan.FromMilliseconds(1200) };
    var deadline = TimeSpan.FromMilliseconds(1250);
    VlcTargetGuard CaptureVlc() => VlcTargetGuard.Capture(selectedVlc, pauseVlc)!;
    var ticket = CaptureVlc();
    Check(ticket.MatchesOnce(observed, pauseVlc, deadline) &&
        !ticket.MatchesOnce(observed, pauseVlc, deadline), "VLC exact observation matches once");
    Check(VlcTargetGuard.Capture(default, pauseVlc) == null &&
        VlcTargetGuard.Capture(selectedVlc, (VlcTransportAction)49) == null,
        "VLC cannot capture missing evidence or an unknown action");
    foreach (var invalid in new[] {
        observed with { TrustedVlcImage = false }, observed with { ForegroundQtMainWindow = false },
        observed with { InstanceCount = 0 }, observed with { InstanceCount = 2 },
        observed with { Computer = Guid.Empty }, observed with { Connection = Guid.Empty },
        observed with { ProcessId = 0 }, observed with { ProcessStart = 0 },
        observed with { Window = 0 }, observed with { WindowLifetime = Guid.Empty },
        observed with { Playback = Guid.Empty }, observed with { FocusEpoch = Guid.Empty },
        observed with { ObservedAt = TimeSpan.FromTicks(-1) }
    })
        Check(VlcTargetGuard.Capture(invalid, pauseVlc) == null, "VLC rejects incomplete selection");
    foreach (var changed in new[] {
        observed with { Computer = other }, observed with { Connection = other },
        observed with { ProcessId = 14 }, observed with { ProcessStart = 15 },
        observed with { Window = 16 }, observed with { WindowLifetime = other },
        observed with { Playback = other }, observed with { FocusEpoch = other },
        observed with { TrustedVlcImage = false }, observed with { ForegroundQtMainWindow = false },
        observed with { InstanceCount = 2 }, selectedVlc,
        observed with { ObservedAt = TimeSpan.Zero }, observed with { ObservedAt = deadline.Add(TimeSpan.FromTicks(1)) }
    })
    {
        var attempt = CaptureVlc();
        Check(!attempt.MatchesOnce(changed, pauseVlc, deadline) &&
            !attempt.MatchesOnce(observed, pauseVlc, deadline), "VLC mismatch invalidates selection");
    }
    Check(!CaptureVlc().MatchesOnce(observed, VlcTransportAction.Play, deadline) &&
        !CaptureVlc().MatchesOnce(observed, pauseVlc, deadline.Add(TimeSpan.FromTicks(1))),
        "VLC rejects changed intent or expired selection");
}
void Reject(Action action, string message)
{
    try { action(); } catch (Exception ex) when (ex is FormatException or JsonException or InvalidOperationException or KeyNotFoundException or InvalidDataException) { passed++; return; }
    throw new Exception("Accepted invalid input: " + message);
}
var stableOwner = new WindowOwner(1, 23, 45);
var activeContext = ForegroundContext.Sample(() => true, () => stableOwner, p => p == 45);
Check(activeContext == new ForegroundContext(1, "spotify"), "Stable identified foreground owner maps to the fixed app ID");
Check(JsonSerializer.Serialize(ForegroundContext.Unknown, Protocol.Json) == """{"version":1,"foregroundAppId":null}""", "Unknown discloses no foreground metadata");
Check(ForegroundContext.Sample(() => false, () => throw new Exception(), _ => throw new Exception()) == ForegroundContext.Unknown, "Locked/disconnected console is never sampled");
Check(ForegroundContext.Sample(() => true, () => default, _ => throw new Exception()) == ForegroundContext.Unknown, "Missing foreground never queries a process");
foreach (var changed in new[] { new WindowOwner(2, 23, 45), new WindowOwner(1, 24, 45), new WindowOwner(1, 23, 46), default })
{
    var firstSample = true;
    WindowOwner Capture() { if (!firstSample) return changed; firstSample = false; return stableOwner; }
    Check(ForegroundContext.Sample(() => true, Capture, _ => true) == ForegroundContext.Unknown, "Switching HWND/thread/PID or losing focus invalidates the sample");
}
var desktopChecks = 0;
Check(ForegroundContext.Sample(() => ++desktopChecks == 1, () => stableOwner, _ => true) == ForegroundContext.Unknown, "Locking mid-sample invalidates the result");
Check(ForegroundContext.Sample(() => true, () => stableOwner, _ => false) == ForegroundContext.Unknown, "Unsupported foreground is not inferred from the last active player");
Check(ForegroundContext.IsSpotify(ForegroundContext.SpotifyFamily, ForegroundContext.SpotifyApplication), "Exact Store identity is recognized");
Check(!ForegroundContext.IsSpotify(null, ForegroundContext.SpotifyApplication) &&
    !ForegroundContext.IsSpotify(ForegroundContext.SpotifyFamily, "Spotify.exe") &&
    !ForegroundContext.IsSpotify("other", ForegroundContext.SpotifyApplication) &&
    !ForegroundContext.IsSpotify(ForegroundContext.SpotifyFamily, ForegroundContext.SpotifyApplication + "2"), "AUMID alone, image names and near-matches are not trusted");
Command Parse(string action, string payload, long sequence = 1, string? id = null) => Protocol.ParseCommand(Encoding.UTF8.GetBytes($$"""{"version":1,"type":"command","id":"{{id ?? Guid.NewGuid().ToString()}}","sequence":{{sequence}},"action":"{{action}}","payload":{{payload}}} """));
using (var corpus = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "youtube-url-cases.json"))))
    foreach (var sample in corpus.RootElement.EnumerateArray())
    {
        var url = sample.GetProperty("url").GetString()!;
        var expected = sample.GetProperty("videoId").GetString();
        if (expected == null) Reject(() => Protocol.YoutubeId(url), url);
        else Check(Protocol.YoutubeId(url) == expected, "YouTube canonical ID");
    }
foreach (var invalid in new[] { "https://youtube.com/watch?v=dQw4w9WgXcQ&v=dQw4w9WgXcQ", "https://youtu.be/dQw4w9WgXcQ/other", "https://youtube.com/shorts/dQw4w9WgXcQ/other" }) Reject(() => Protocol.YoutubeId(invalid), invalid);
foreach (var address in new[] { "192.168.1.7", "10.0.0.2", "172.16.0.1", "172.31.255.255", "127.0.0.1", "::1", "fe80::123", "fd00::1", "::ffff:192.168.0.3" }) Check(Protocol.IsLan(IPAddress.Parse(address)), "LAN must be accepted");
foreach (var address in new[] { "8.8.8.8", "172.15.0.1", "172.32.0.1", "0.0.0.0", "100.64.1.1", "2001:4860:4860::8888", "169.254.1.1" }) Check(!Protocol.IsLan(IPAddress.Parse(address)), "Public/unapproved address must be rejected");
var valid = new Dictionary<string, string>
{
    ["browser.navigate"] = "{\"key\":\"right\"}",
    ["input.key"] = "{\"key\":\"home\"}",
    ["input.text"] = "{\"text\":\"Olá 🌙\"}",
    ["input.pointer"] = "{\"dx\":-1000,\"dy\":1000}",
    ["input.click"] = "{\"button\":\"right\"}",
    ["input.scroll"] = "{\"delta\":-1200}",
    ["input.navigate"] = "{\"key\":\"right\"}",
    ["input.drag"] = "{\"phase\":\"move\",\"dx\":10,\"dy\":-5}",
    ["app.launch"] = "{\"appId\":\"youtube\"}",
    ["media.command"] = "{\"command\":\"mute\"}",
    ["browser.command"] = "{\"command\":\"seek\",\"position\":1.25}",
    ["browser.select"] = "{\"sessionId\":\"test:1\"}",
    ["youtube.enqueue"] = "{\"url\":\"https://youtu.be/dQw4w9WgXcQ\",\"mode\":\"now\"}",
    ["queue.remove"] = "{\"entryId\":\"test\"}",
    ["queue.move"] = "{\"entryId\":\"test\",\"index\":0}",
    ["queue.clear"] = "{}",
    ["queue.next"] = "{}",
    ["queue.previous"] = "{}"
};
foreach (var item in valid) Check(Parse(item.Key, item.Value).Action == item.Key, "Valid action");
Reject(() => Parse("browser.navigate", "{\"key\":\"shell\"}"), "Navigation key allowlist");
Reject(() => Parse("app.launch", "{\"appId\":\"cmd.exe\"}"), "Application launch allowlist");
Reject(() => Parse("app.launch", "{\"appId\":\"youtube\",\"url\":\"https://example.com\"}"), "Launch destinations are resolved only on the agent");
Reject(() => Parse("input.drag", "{\"phase\":\"hold\",\"dx\":0,\"dy\":0}"), "Drag phase allowlist");
Reject(() => Parse("input.drag", "{\"phase\":\"move\",\"dx\":1001,\"dy\":0}"), "Drag movement bounds");
Reject(() => Parse("browser.navigate", "{\"key\":\"up\",\"url\":\"https://example.com\"}"), "Navigation rejects arbitrary targets");
foreach (var sample in new[] { ("input.key", "{\"key\":\"powershell\"}"), ("input.text", "{\"text\":\"\"}"), ("input.pointer", "{\"dx\":1001,\"dy\":0}"), ("input.scroll", "{\"delta\":1.5}"), ("browser.command", "{\"command\":\"seek\"}"), ("queue.clear", "{\"unknown\":true}"), ("shell", "{}"), ("input.key", "{\"key\":\"up\",\"key\":\"down\"}") }) Reject(() => Parse(sample.Item1, sample.Item2), sample.ToString());
Reject(() => Parse("input.text", JsonSerializer.Serialize(new { text = new string('a', 4097) })), "Oversized text");
Reject(() => Parse("queue.clear", "{}", 0), "Zero sequence");
foreach (var physicalKeyName in new[] { "escape", "lineHome", "delete", "z", "0", "num0", "numEnter", "f1", "f12", "f24", "intlBackslash" })
{
    var cmd = Parse("input.keystroke", JsonSerializer.Serialize(new { key = physicalKeyName, modifiers = new[] { "shift", "ctrl" } }));
    Check(PcStroke.Parse(cmd.Payload).Modifiers.SequenceEqual(new[] { new PcKey(0x11), new PcKey(0x10) }), "PC modifiers have deterministic order.");
}
foreach (var body in new[] { """{"key":"home","modifiers":[]}""", """{"key":"f25","modifiers":[]}""", """{"key":"ctrl","modifiers":[]}""", """{"key":"f1","modifiers":["ctrl","ctrl"]}""", """{"key":"f1","modifiers":["macro"]}""", """{"key":"f1","modifiers":[2]}""", """{"key":"f1","modifiers":"ctrl"}""", """{"key":"f1","modifiers":[],"hold":true}""", """{"key":"f1"}""" })
    Reject(() => Parse("input.keystroke", body), "Extended input rejects unexpected keys, modifiers, persistent holds and malformed payloads.");
var replay = new ReplayGuard(); var first = Parse("queue.clear", "{}");
Check(replay.Accept(first), "First command"); Check(!replay.Accept(first), "Repeated command");
Check(!replay.Accept(Parse("queue.clear", "{}", 1)), "Repeated sequence"); Check(replay.Accept(Parse("queue.clear", "{}", 2)), "Increasing sequence");
for (var sequence = 3; sequence < 110000; sequence++)
    if (!replay.Accept(new Command(Guid.NewGuid(), sequence, "input.pointer", first.Payload))) throw new Exception("Long-lived connection rejected a valid sequence.");
Check(replay.Accept(new Command(Guid.NewGuid(), 110000, "queue.clear", first.Payload)), "Long-lived trackpad connection remains usable beyond 100,000 commands");
var clock = new TestClock(); var pairing = new PairingWindow(clock); var code = pairing.Open();
Check(code.Length == 6 && pairing.TryCode(code), "Pairing code"); clock.Advance(TimeSpan.FromMinutes(5)); Check(!pairing.TryCode(code), "Pairing expiry");
code = pairing.Open(); for (var attempt = 0; attempt < 10; attempt++) pairing.TryCode("badbad"); Check(!pairing.TryCode(code), "Pairing attempt budget");
code = pairing.Open(); pairing.Close(); Check(!pairing.TryCode(code), "Closed window");
var credential = PairingWindow.CreateDevice("Test phone"); Check(PairingWindow.Matches(credential.Device, credential.Token), "Token validation"); Check(!PairingWindow.Matches(credential.Device, new string('a', 44)), "Wrong token"); Check(!credential.Device.TokenHash.Contains(credential.Token, StringComparison.Ordinal), "Store hash only");
var queue = new PlaybackQueue(); var one = queue.Enqueue("https://youtu.be/dQw4w9WgXcQ", "now"); var two = queue.Enqueue("https://youtu.be/abcdefghijk", "last");
Check(queue.CurrentEntryId == one.EntryId && queue.Items.Count == 2, "Current remains in queue");
Check(queue.Observe("a:1", one.VideoId, false, "Title") == null, "Playing does not advance");
Check(queue.Observe("a:1", one.VideoId, true, "Title")?.EntryId == two.EntryId, "Natural ended advances");
Check(queue.Observe("a:1", one.VideoId, true, "Title") == null, "Duplicate ended does not advance");
queue.Observe("a:1", two.VideoId, false, "Second"); queue.Disconnect();
Check(queue.Observe("a:1", two.VideoId, true, "Second") == null, "Reconnect to ended does not advance");
queue.Observe("a:1", "ZZZZZZZZZZZ", false, "Manual"); Check(queue.CurrentEntryId == null, "Manual navigation detaches");
queue.Move(two.EntryId, 0); Check(queue.Items[0].EntryId == two.EntryId, "Reorder");
var restored = new PlaybackQueue(queue.Snapshot()); Check(restored.Items.Count == 2, "Persisted queue");
queue.Remove(two.EntryId); Check(queue.Items.Count == 1, "Removal"); queue.Clear(); Check(queue.Items.Count == 0 && queue.CurrentEntryId == null, "Clear");
queue.Enqueue("https://youtu.be/dQw4w9WgXcQ", "now"); queue.Enqueue("https://youtu.be/abcdefghijk", "last");
queue.Disconnect(); Check(queue.Step(-1) == null, "Previous boundary"); Check(queue.Step(1)?.VideoId == "abcdefghijk", "Explicit next");
using (var stream = new MemoryStream())
{
    var unicode = Encoding.UTF8.GetBytes("{\"text\":\"Olá 🌙\"}"); await NativeFrames.WriteAsync(stream, unicode); stream.Position = 0;
    Check((await NativeFrames.ReadAsync(stream))!.SequenceEqual(unicode), "UTF-8 framing counts bytes"); Check(await NativeFrames.ReadAsync(stream) == null, "Clean EOF");
}
var badHeader = new byte[4]; BinaryPrimitives.WriteUInt32LittleEndian(badHeader, 65537);
try { await NativeFrames.ReadAsync(new MemoryStream(badHeader)); throw new Exception("Accepted oversized native frame"); } catch (InvalidDataException) { passed++; }
try { await NativeFrames.ReadAsync(new MemoryStream([4, 0, 0, 0, 123])); throw new Exception("Accepted truncated native frame"); } catch (EndOfStreamException) { passed++; }
var native = """{"version":1,"type":"browser.state","activeTabId":1,"tabs":[{"platform":"youtube","tabId":1,"videoId":"dQw4w9WgXcQ","title":"Test","paused":false,"position":10,"duration":60,"ended":false,"capabilities":["playPause","seek"]}]}""";
Check(NativeProtocol.Parse(Encoding.UTF8.GetBytes(native)).GetProperty("tabs").GetArrayLength() == 1, "Native player state");
Reject(() => NativeProtocol.Parse(Encoding.UTF8.GetBytes(native.Replace("\"seek\"", "\"shell\"", StringComparison.Ordinal))), "Native action allowlist");
Reject(() => NativeProtocol.Parse(Encoding.UTF8.GetBytes(native.Replace("\"duration\":60", "\"duration\":-1", StringComparison.Ordinal))), "Negative duration");
const string routeId = "11111111-2222-4333-8444-555555555555";
Check(Parse("browser.commandFor", JsonSerializer.Serialize(new { sessionId = "test:1", routeId, command = "seek", position = 1.0 })).Action == "browser.commandFor", "Guarded seek has exact target and position.");
Check(Parse("browser.navigateFor", JsonSerializer.Serialize(new { sessionId = "test:1", routeId, key = "right" })).Action == "browser.navigateFor", "Guarded navigation accepted.");
Reject(() => Parse("browser.commandFor", "{\"sessionId\":\"test:1\",\"command\":\"playPause\"}"), "Guarded route required");
Reject(() => Parse("browser.commandFor", JsonSerializer.Serialize(new { sessionId = "test:1", routeId, command = "openYoutube" })), "Guarded tab launch forbidden");
Reject(() => Parse("browser.command", JsonSerializer.Serialize(new { command = "playPause", routeId })), "Legacy envelope rejects route field");
Reject(() => Parse("browser.navigateFor", JsonSerializer.Serialize(new { sessionId = "test:1", routeId = "invalid", key = "right" })), "Route UUID format");
var routedState = native.Replace("browser.state", "browser.routedState", StringComparison.Ordinal).Replace("\"tabId\":1", "\"tabId\":1,\"routeId\":\"" + routeId + "\"", StringComparison.Ordinal);
Check(NativeProtocol.Parse(Encoding.UTF8.GetBytes(routedState)).GetProperty("tabs")[0].GetProperty("routeId").GetString() == routeId, "Routed state exact route");
Check(NativeProtocol.Parse(Encoding.UTF8.GetBytes(routedState.Replace("\"" + routeId + "\"", "null", StringComparison.Ordinal))).GetProperty("tabs")[0].GetProperty("routeId").ValueKind == JsonValueKind.Null, "Unknown route explicit null");
Reject(() => NativeProtocol.Parse(Encoding.UTF8.GetBytes(native.Replace("browser.state", "browser.routedState", StringComparison.Ordinal))), "Routed state requires route field");
Reject(() => NativeProtocol.Parse(Encoding.UTF8.GetBytes(routedState.Replace("browser.routedState", "browser.state", StringComparison.Ordinal))), "Legacy state shape unchanged");
foreach (var command in new[] { "seekBack10", "seekForward10" })
{
    Check(Parse("browser.commandFor", JsonSerializer.Serialize(new { sessionId = "test:1", routeId, command })).Action == "browser.commandFor", "Fixed guarded relative step accepted");
    Reject(() => Parse("browser.commandFor", JsonSerializer.Serialize(new { sessionId = "test:1", routeId, command, position = 10 })), "Relative step cannot take absolute position");
    Reject(() => Parse("browser.commandFor", JsonSerializer.Serialize(new { sessionId = "test:1", routeId, command, delta = 10 })), "Relative step cannot take an arbitrary delta");
    Reject(() => Parse("browser.command", JsonSerializer.Serialize(new { command })), "Legacy action cannot carry relative intent");
}
var stepRouteId = Guid.NewGuid().ToString("D");
var stepState = JsonSerializer.SerializeToUtf8Bytes(new
{
    version = 1,
    type = "browser.stepState",
    activeTabId = 1,
    tabs = new[] {
    new { platform = "netflix", tabId = 1, routeId, stepReady = true, stepRouteId, title = "Fixture", paused = true, position = 10, duration = 120, ended = false, capabilities = new[] { "seek" } } }
});
Check(NativeProtocol.Parse(stepState).GetProperty("tabs")[0].GetProperty("stepReady").GetBoolean(), "Negotiated step frame has exact per-tab readiness");
var stepJson = Encoding.UTF8.GetString(stepState);
Reject(() => NativeProtocol.Parse(Encoding.UTF8.GetBytes(stepJson.Replace("\"stepReady\":true,", "", StringComparison.Ordinal))), "Readiness is required, not inferred");
Reject(() => NativeProtocol.Parse(Encoding.UTF8.GetBytes(stepJson.Replace("\"stepRouteId\":\"" + stepRouteId + "\",", "", StringComparison.Ordinal))), "Generation required even for unready peers");
Reject(() => NativeProtocol.Parse(Encoding.UTF8.GetBytes(stepJson.Replace("\"" + stepRouteId + "\"", "null", StringComparison.Ordinal))), "Ready state requires generation");
Reject(() => NativeProtocol.Parse(Encoding.UTF8.GetBytes(stepJson.Replace("\"" + stepRouteId + "\"", "\"" + routeId + "\"", StringComparison.Ordinal))), "Relative generation cannot be ordinary route");
Reject(() => NativeProtocol.Parse(Encoding.UTF8.GetBytes(stepJson.Replace("\"stepReady\":true", "\"stepReady\":false", StringComparison.Ordinal))), "Unready state cannot retain generation");
Reject(() => NativeProtocol.Parse(Encoding.UTF8.GetBytes(stepJson.Replace("\"netflix\"", "\"youtube\"", StringComparison.Ordinal))), "Seek step must belong to Netflix");
Reject(() => NativeProtocol.Parse(Encoding.UTF8.GetBytes(stepJson.Replace("\"" + routeId + "\"", "null", StringComparison.Ordinal))), "Step readiness requires current route");
Reject(() => NativeProtocol.Parse(Encoding.UTF8.GetBytes(stepJson.Replace("\"seek\"", "\"playPause\"", StringComparison.Ordinal))), "Step readiness requires seek capability");
Reject(() => NativeProtocol.Parse(Encoding.UTF8.GetBytes(stepJson.Replace("browser.stepState", "browser.routedState", StringComparison.Ordinal))), "Legacy routed frame cannot carry step readiness");
Check(NativeProtocol.Parse(Encoding.UTF8.GetBytes(stepJson.Replace("\"stepReady\":true", "\"stepReady\":false", StringComparison.Ordinal).Replace("\"" + routeId + "\"", "null", StringComparison.Ordinal).Replace("\"" + stepRouteId + "\"", "null", StringComparison.Ordinal))).GetProperty("tabs")[0].GetProperty("stepReady").GetBoolean() == false, "Unconfirmed route truthfully advertises no step");
var fixtureRoot = Path.Combine(Path.GetTempPath(), "Synthetic-CurrentUser");
var officialShell = Path.Combine(fixtureRoot, "Programs", "Stremio", "stremio-shell-ng.exe");
var stremioProbes = new List<string>();
Check(StremioInstall.SelectDefaultShell(fixtureRoot, path => { stremioProbes.Add(path); return path == officialShell; }) == officialShell
    && stremioProbes.SequenceEqual([officialShell]), "Official v5 current-user shell lookup uses a single exact documented path");
Check(StremioInstall.SelectDefaultShell(fixtureRoot, path => path.EndsWith("stremio.exe", StringComparison.Ordinal)) == null,
    "The v5 probe does not guess legacy or lookalike names");
Check(StremioInstall.SelectDefaultShell(null, _ => throw new Exception("Unexpected probe")) == null
    && StremioInstall.SelectDefaultShell("", _ => throw new Exception("Unexpected probe")) == null
    && StremioInstall.SelectDefaultShell("relative", _ => throw new Exception("Unexpected probe")) == null,
    "Missing or relative known-folder roots never probe the working directory");
Check(StremioInstall.SelectDefaultShell(fixtureRoot, _ => false) == null, "Missing official v5 shell remains unavailable");
Console.WriteLine($"PASS: {passed} Windows core checks. No desktop input was injected.");

sealed class TestClock : TimeProvider
{
    private DateTimeOffset now = DateTimeOffset.Parse("2026-01-01T00:00:00Z", global::System.Globalization.CultureInfo.InvariantCulture);
    public override DateTimeOffset GetUtcNow() => now;
    public void Advance(TimeSpan duration) => now += duration;
}
