using System.Buffers.Binary;
using System.Net;
using System.Text;
using System.Text.Json;
using BedsideRemote.Core;

var passed = 0;
void Check(bool condition, string message) { if (!condition) throw new Exception(message); passed++; }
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
// Redacted, explicit local diagnostic output is not the LAN playback envelope.
var nativeEvidence = JsonSerializer.SerializeToElement(new SpotifyNativeProbeEvidence("advertisedOnly", true, true, true, true,
    true, false, true, false), Protocol.Json);
Check(nativeEvidence.EnumerateObject().Select(field => field.Name).ToHashSet().SetEquals([
    "status", "exactForeground", "managerAvailable", "uniqueExactSession", "stableProjection",
    "advertisesPlayPause", "advertisesPrevious", "advertisesNext", "advertisesSeek"]),
    "Read-only native diagnostic contains exactly a status and eight Boolean fields, no private metadata or identifiers.");
Check(nativeEvidence.GetProperty("status").GetString() == "advertisedOnly" &&
    nativeEvidence.EnumerateObject().Where(field => field.Name != "status").All(field => field.Value.ValueKind is JsonValueKind.True or JsonValueKind.False),
    "Native probe offers only fixed categorical evidence and capability booleans.");
var unavailableEvidence = new SpotifyNativeProbeEvidence("unverifiedForeground");
Check(!unavailableEvidence.ExactForeground && !unavailableEvidence.ManagerAvailable && !unavailableEvidence.UniqueExactSession &&
    !unavailableEvidence.StableProjection && !unavailableEvidence.AdvertisesPlayPause && !unavailableEvidence.AdvertisesPrevious &&
    !unavailableEvidence.AdvertisesNext && !unavailableEvidence.AdvertisesSeek, "Unavailable diagnostic evidence never invents capability.");
// Native admission fence: cancellation, late completion and unknown initiation
// must never permit another native operation or an actionable foreground sample.
var nativeFence = new SpotifyNativeOperationFence();
var nativeAdmissions = 0;
using (var alreadyCancelled = new CancellationTokenSource())
{
    alreadyCancelled.Cancel();
    try
    {
        await nativeFence.DispatchAsync(() => { nativeAdmissions++; return Task.FromResult(true); }, alreadyCancelled.Token);
        throw new Exception("Pre-admission cancellation was accepted.");
    }
    catch (OperationCanceledException) { Check(nativeAdmissions == 0 && nativeFence.Ready, "Pre-admission cancellation cannot dispatch or unnecessarily quarantine."); }
}
Check(!await nativeFence.DispatchAsync(() => null, default) && nativeFence.Ready, "No native operation admitted leaves the source usable.");
var exactOperation = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
using (var callerDeadline = new CancellationTokenSource())
{
    var waiting = nativeFence.DispatchAsync(() => { nativeAdmissions++; return exactOperation.Task; }, callerDeadline.Token);
    Check(!nativeFence.Ready && nativeAdmissions == 1, "An admitted native task immediately fences sampling.");
    Check(!await nativeFence.DispatchAsync(() => { nativeAdmissions++; return Task.FromResult(true); }, default) && nativeAdmissions == 1,
        "An exclusive native task prevents competing invocation.");
    callerDeadline.Cancel();
    try { await waiting; throw new Exception("Cancelled caller still awaited indefinitely."); }
    catch (OperationCanceledException) { Check(!nativeFence.Ready && !exactOperation.Task.IsCompleted, "Caller timeout does not cancel or retire the actual native operation."); }
    Check(!await nativeFence.DispatchAsync(() => { nativeAdmissions++; return Task.FromResult(true); }, default) && nativeAdmissions == 1,
        "No subsequent invocation while the exact timed-out operation remains pending.");
    exactOperation.SetResult(false);
    Check(nativeFence.Ready && await nativeFence.DispatchAsync(() => { nativeAdmissions++; return Task.FromResult(true); }, default) &&
        nativeAdmissions == 2, "Late observed settlement permits a new action without retrying the old one.");
}
var lateFault = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
using (var callerDeadline = new CancellationTokenSource())
{
    var waiting = nativeFence.DispatchAsync(() => lateFault.Task, callerDeadline.Token);
    callerDeadline.Cancel();
    try { await waiting; throw new Exception("Cancelled caller continued waiting."); }
    catch (OperationCanceledException) { Check(!nativeFence.Ready, "A cancelled waiting caller still holds the exact native fence."); }
    lateFault.SetException(new InvalidOperationException("Synthetic settled native operation failure"));
    Check(nativeFence.Ready, "Observed late fault completes the exact-operation quarantine, without a retry.");
}
var uncertainFence = new SpotifyNativeOperationFence();
try
{
    await uncertainFence.DispatchAsync(() => throw new InvalidOperationException("Synthetic admission failure before task returned"), default);
    throw new Exception("Unknown native admission was accepted.");
}
catch (InvalidOperationException) { Check(!uncertainFence.Ready, "An exception during admission without an observable task quarantines the source."); }
Check(!await uncertainFence.DispatchAsync(() => { nativeAdmissions++; return Task.FromResult(true); }, default) && nativeAdmissions == 2,
    "Unknown admission never silently clears or permits another invocation.");
var admissionEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
var releaseAdmission = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
var exclusiveFence = new SpotifyNativeOperationFence();
var reservedAdmission = Task.Run(() => exclusiveFence.DispatchAsync(() =>
{
    admissionEntered.TrySetResult();
    releaseAdmission.Task.GetAwaiter().GetResult();
    return Task.FromResult(true);
}, default));
try
{
    await admissionEntered.Task.WaitAsync(TimeSpan.FromSeconds(5));
    Check(!exclusiveFence.Ready && !await exclusiveFence.DispatchAsync(() => { nativeAdmissions++; return Task.FromResult(true); }, default) &&
        nativeAdmissions == 2, "Even synchronous native admission is mutually exclusive before its task is returned.");
}
finally { releaseAdmission.TrySetResult(); }
Check(await reservedAdmission && exclusiveFence.Ready, "Observed synchronous admission and completed task release the fence.");
// Targeted Spotify: fixed Store identity and exact per-device lease; never the current
// global media session, application display name, path or browser selection.
var spotifyA = new SpotifySessionCandidate(ForegroundContext.SpotifyApplication, new object());
var spotifyB = new SpotifySessionCandidate(ForegroundContext.SpotifyApplication, new object());
var otherPlayer = new SpotifySessionCandidate("OtherPlayer", new object());
Check(SpotifyObservation.UniqueStoreSession([otherPlayer, spotifyA]) == spotifyA, "Unique exact Store source");
Check(SpotifyObservation.UniqueStoreSession([spotifyA, spotifyB]) == null, "Duplicate same AUMID is ambiguous");
Check(SpotifyObservation.UniqueStoreSession([new("Spotify.exe", new object()), new(ForegroundContext.SpotifyApplication + "2", new object())]) == null, "Win32/near-match cannot authorize Spotify");
Check(ForegroundContext.SpotifyOwner(() => true, () => stableOwner, _ => true) == stableOwner, "Local owner ticket");
var track = new SpotifyPlayback("Track", "Artist", false, ["previous", "playPause", "next", "seek"], new(10, 60, 2, 55));
var observed = new SpotifyObservation(new(stableOwner, 1), 2, 3, spotifyA, track);
Check(observed.Valid && track.Admits("seek", 30) && !track.Admits("seek", 56) && !track.Admits("seek", 1), "Actual current seek range");
Check(!track.Admits("volumeUp", null) && !track.Admits("playPause", 0), "No global keys or irrelevant position");
Check(!new SpotifyTimeline(double.NaN, 60, 0, 60).Valid && !new SpotifyTimeline(1, double.PositiveInfinity, 0, 60).Valid, "Invalid timeline fails closed");
Check(!new SpotifyTimeline(1, 60, -1, 60).Valid && !new SpotifyTimeline(1, 60, 20, 10).Valid, "Seek range bounded");
Check(!((track with { Capabilities = ["seek"], Timeline = null }).Valid), "Seek requires valid timeline");
Check(!((track with { Capabilities = ["next", "next"] }).Valid), "Duplicate capability forbidden");
Check(SpotifyPlayback.Clean("line" + (char)10 + new string('x', 200)).Length == 128 && !SpotifyPlayback.Clean("a" + (char)13 + "b").Contains((char)13), "Bounded metadata");
Check(Parse("spotify.commandFor", JsonSerializer.Serialize(new { routeId, command = "seek", position = 30.0 })).Action == "spotify.commandFor", "Exact Spotify command envelope");
Reject(() => Parse("spotify.commandFor", JsonSerializer.Serialize(new { routeId, command = "volumeUp" })), "Global volume not Spotify target");
Reject(() => Parse("spotify.commandFor", JsonSerializer.Serialize(new { routeId, command = "seek", position = 604801 })), "Huge position rejected");
Reject(() => Parse("spotify.commandFor", JsonSerializer.Serialize(new { routeId, command = "previous", position = 2 })), "Non-seek position rejected");
Reject(() => Parse("spotify.commandFor", JsonSerializer.Serialize(new { routeId, command = "playPause", appId = "other" })), "No arbitrary target selection");
Reject(() => Parse("spotify.commandFor", JsonSerializer.Serialize(new { routeId = "bad", command = "next" })), "Canonical route UUID required");

var spotifyClock = new SpotifyTestClock();
var spotifySource = new FakeSpotifySource { Observation = observed };
var spotifyBroker = new SpotifyTargetBroker(spotifySource, spotifyClock);
bool SpotifyAllowed() => true;
var aTarget = (await spotifyBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
var bTarget = (await spotifyBroker.ReadAsync("B", SpotifyAllowed, default)).Target!;
Check(aTarget.RouteId != bTarget.RouteId && (await spotifyBroker.ReadAsync("A", SpotifyAllowed, default)).Target?.RouteId == aTarget.RouteId, "Per-paired-device stable lease");
Check(!await spotifyBroker.ExecuteAsync("B", aTarget.RouteId, "next", null, SpotifyAllowed, default), "Cross-device lease rejected");
Check(!await spotifyBroker.ExecuteAsync("A", aTarget.RouteId, "seek", 59, SpotifyAllowed, default), "Range checked before dispatch");
var wireSpotify = JsonSerializer.Serialize(new SpotifyTargetEnvelope(1, aTarget), Protocol.Json);
Check(!wireSpotify.Contains(ForegroundContext.SpotifyApplication) && !wireSpotify.Contains("owner", StringComparison.OrdinalIgnoreCase) && !wireSpotify.Contains("generation", StringComparison.OrdinalIgnoreCase), "Only bounded route/playback on wire");
using (var document = JsonDocument.Parse(wireSpotify))
{
    var envelope = document.RootElement;
    var target = envelope.GetProperty("target");
    var playback = target.GetProperty("playback");
    var timeline = playback.GetProperty("timeline");
    Check(envelope.EnumerateObject().Select(x => x.Name).ToHashSet().SetEquals(["version", "target"])
        && target.EnumerateObject().Select(x => x.Name).ToHashSet().SetEquals(["routeId", "playback"])
        && playback.EnumerateObject().Select(x => x.Name).ToHashSet().SetEquals(["title", "artist", "paused", "capabilities", "timeline"])
        && timeline.EnumerateObject().Select(x => x.Name).ToHashSet().SetEquals(["position", "duration", "min", "max"]),
        "Server serialization is exact for both strict mobile decoders, with no validation or internal identity fields");
    var noTimeline = JsonSerializer.SerializeToElement(new SpotifyTargetEnvelope(1, aTarget with
    {
        Playback = track with { Capabilities = ["playPause"], Timeline = null }
    }), Protocol.Json);
    Check(noTimeline.GetProperty("target").GetProperty("playback").GetProperty("timeline").ValueKind == JsonValueKind.Null
        && JsonSerializer.SerializeToElement(SpotifyTargetEnvelope.Unavailable, Protocol.Json).GetProperty("target").ValueKind == JsonValueKind.Null,
        "Nullable fields remain explicit in strict wire envelope");
}

Check(await spotifyBroker.ExecuteAsync("A", aTarget.RouteId, "next", null, SpotifyAllowed, default) && spotifySource.Dispatched.Single().Session.Identity == spotifyA.Identity, "Command reaches retained exact session once");
Check(!await spotifyBroker.ExecuteAsync("B", bTarget.RouteId, "previous", null, SpotifyAllowed, default), "All old leases consumed by admitted command");
aTarget = (await spotifyBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
spotifySource.Observation = observed with { Focus = new(stableOwner, 4) };
Check(!await spotifyBroker.ExecuteAsync("A", aTarget.RouteId, "next", null, SpotifyAllowed, default), "A→B→A foreground generation invalidates same HWND");
spotifySource.Observation = observed;
aTarget = (await spotifyBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
spotifySource.Observation = observed with { Session = spotifyB };
Check(!await spotifyBroker.ExecuteAsync("A", aTarget.RouteId, "next", null, SpotifyAllowed, default), "Replacement object with same AUMID rejected");
spotifySource.Observation = observed;
aTarget = (await spotifyBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
spotifySource.Observation = observed with { SessionsGeneration = 9 };
Check(!await spotifyBroker.ExecuteAsync("A", aTarget.RouteId, "next", null, SpotifyAllowed, default), "New session enumeration generation invalidates lease");
spotifySource.Observation = observed;
aTarget = (await spotifyBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
spotifySource.Observation = observed with { MediaGeneration = 9 };
Check(!await spotifyBroker.ExecuteAsync("A", aTarget.RouteId, "seek", 30, SpotifyAllowed, default), "Same track metadata but new media revision rejects old seek");
spotifySource.Observation = observed;
aTarget = (await spotifyBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
spotifySource.Observation = observed with { Playback = track with { Capabilities = ["playPause"] } };
Check(!await spotifyBroker.ExecuteAsync("A", aTarget.RouteId, "playPause", null, SpotifyAllowed, default), "Changed capability shape rejects stale rendered ticket even for remaining action");
spotifySource.Observation = observed;
aTarget = (await spotifyBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
spotifySource.Observation = observed with { Playback = track with { Paused = true } };
Check(!await spotifyBroker.ExecuteAsync("A", aTarget.RouteId, "playPause", null, SpotifyAllowed, default), "Pause state transition retires old toggle");
spotifySource.Observation = observed;
aTarget = (await spotifyBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
spotifySource.Observation = observed with { Playback = track with { Timeline = new(20, 60, 2, 55) } };
Check((await spotifyBroker.ReadAsync("A", SpotifyAllowed, default)).Target?.RouteId == aTarget.RouteId, "Actual position progress does not replace route");
spotifyClock.Advance(TimeSpan.FromSeconds(3));
Check(!await spotifyBroker.ExecuteAsync("A", aTarget.RouteId, "next", null, SpotifyAllowed, default), "Expired route cannot execute");
spotifySource.Observation = null;
Check((await spotifyBroker.ReadAsync("A", SpotifyAllowed, default)).Target == null, "Unavailable target no dedicated controls");
spotifySource.Observation = observed;
Check((await spotifyBroker.ReadAsync("A", () => false, default)).Target == null, "Revoked peer cannot read metadata");
aTarget = (await spotifyBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
var allowed = true;
spotifySource.OnCapture = () => { allowed = false; return Task.FromResult<SpotifyObservation?>(observed); };
Check(!await spotifyBroker.ExecuteAsync("A", aTarget.RouteId, "next", null, () => allowed, default), "Revocation during native capture prevents dispatch");
spotifySource.OnCapture = null;
aTarget = (await spotifyBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
spotifySource.OnCapture = () => { spotifyClock.Advance(TimeSpan.FromSeconds(3)); return Task.FromResult<SpotifyObservation?>(observed); };
Check(!await spotifyBroker.ExecuteAsync("A", aTarget.RouteId, "next", null, SpotifyAllowed, default), "Slow native revalidation expires before invocation");
spotifySource.OnCapture = null;
var held = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
var entered = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
spotifySource.OnDispatch = (_, _, _, _, _) => { entered.SetResult(true); return held.Task; };
aTarget = (await spotifyBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
var inFlight = spotifyBroker.ExecuteAsync("A", aTarget.RouteId, "next", null, SpotifyAllowed, default);
await entered.Task;
Check(!await spotifyBroker.ExecuteAsync("A", aTarget.RouteId, "previous", null, SpotifyAllowed, default), "Competing command not queued");
Check((await spotifyBroker.ReadAsync("B", SpotifyAllowed, default)).Target == null, "Busy observation never fabricates a fresh route");
held.SetResult(false);
Check(!await inFlight && !await spotifyBroker.ExecuteAsync("A", aTarget.RouteId, "next", null, SpotifyAllowed, default), "Failed dispatched request consumes old ticket without retry");
spotifySource.OnDispatch = null;
Check(spotifySource.Dispatched.Count == 2, "All rejected branches produced no native dispatch");
// Independent adversarial reproductions: final native admission freshness and
// globally observed absence/invalidity retire every peer's pre-loss lease.
{
    var gateClock = new SpotifyTestClock();
    var gateSource = new FakeSpotifySource { Observation = observed };
    var gateBroker = new SpotifyTargetBroker(gateSource, gateClock);
    var ticket = (await gateBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
    gateClock.Advance(TimeSpan.FromMilliseconds(2900));
    gateSource.BeforeNativeAdmission = () => gateClock.Advance(TimeSpan.FromMilliseconds(200));
    Check(!await gateBroker.ExecuteAsync("A", ticket.RouteId, "next", null, SpotifyAllowed, default) &&
        gateSource.Dispatched.Count == 0, "Original lease expires at the final native admission despite a successful earlier capture.");
    gateSource.BeforeNativeAdmission = null;
    ticket = (await gateBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
    gateClock.Advance(TimeSpan.FromMilliseconds(2900));
    var nativeAdmission = false;
    gateSource.BeforeNativeAdmission = () => nativeAdmission = true;
    bool SlowAuthorization()
    {
        if (nativeAdmission) gateClock.Advance(TimeSpan.FromMilliseconds(100));
        return true;
    }
    Check(!await gateBroker.ExecuteAsync("A", ticket.RouteId, "next", null, SlowAuthorization, default) &&
        gateSource.Dispatched.Count == 0, "Lease deadline is checked again after the final authorization predicate returns.");
    var authorizationCalls = 0;
    bool SlowReadAuthorization()
    {
        if (++authorizationCalls == 2) gateClock.Advance(TimeSpan.FromSeconds(3));
        return true;
    }
    Check((await gateBroker.ReadAsync("A", SlowReadAuthorization, default)).Target == null,
        "Expired sample is not returned when the final read authorization consumes its entire freshness interval.");
}
{
    var globalClock = new SpotifyTestClock();
    var globalSource = new FakeSpotifySource { Observation = observed };
    var globalBroker = new SpotifyTargetBroker(globalSource, globalClock);
    var ticket = (await globalBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
    globalSource.Observation = null;
    Check((await globalBroker.ReadAsync("B", SpotifyAllowed, default)).Target == null, "Another peer observes global absence.");
    globalSource.Observation = observed;
    Check(!await globalBroker.ExecuteAsync("A", ticket.RouteId, "next", null, SpotifyAllowed, default) &&
        globalSource.Dispatched.Count == 0, "Global observed absence retires A's lease even if the exact observation later reappears.");
    var renewed = (await globalBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
    Check(renewed.RouteId != ticket.RouteId, "Recovered target requires a new route across all peers.");
    ticket = renewed;
    globalSource.Observation = observed with { Playback = track with { Capabilities = [] } };
    Check((await globalBroker.ReadAsync("B", SpotifyAllowed, default)).Target == null, "Globally invalid observation unavailable.");
    globalSource.Observation = observed;
    Check(!await globalBroker.ExecuteAsync("A", ticket.RouteId, "next", null, SpotifyAllowed, default), "Invalid global observation retires other peers.");
    ticket = (await globalBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
    globalSource.OnCapture = () => Task.FromException<SpotifyObservation?>(new TimeoutException("Synthetic observation timeout"));
    Check((await globalBroker.ReadAsync("B", SpotifyAllowed, default)).Target == null, "Global observation fault returned unavailable.");
    globalSource.OnCapture = null;
    Check(!await globalBroker.ExecuteAsync("A", ticket.RouteId, "next", null, SpotifyAllowed, default), "Faulted global observation retires other peers.");
    ticket = (await globalBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
    using var cancelledObservation = new CancellationTokenSource();
    globalSource.OnCapture = () => { cancelledObservation.Cancel(); return Task.FromResult<SpotifyObservation?>(observed); };
    try
    {
        await globalBroker.ReadAsync("B", SpotifyAllowed, cancelledObservation.Token);
        throw new Exception("Cancelled global observation succeeded.");
    }
    catch (OperationCanceledException) { }
    globalSource.OnCapture = null;
    Check(!await globalBroker.ExecuteAsync("A", ticket.RouteId, "next", null, SpotifyAllowed, default), "Cancelled global observation retires previously observed routes.");
    ticket = (await globalBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
    var another = (await globalBroker.ReadAsync("B", SpotifyAllowed, default)).Target!;
    globalSource.Observation = null;
    Check(!await globalBroker.ExecuteAsync("B", another.RouteId, "next", null, SpotifyAllowed, default), "Native command revalidation observes global target loss.");
    globalSource.Observation = observed;
    Check(!await globalBroker.ExecuteAsync("A", ticket.RouteId, "next", null, SpotifyAllowed, default) && globalSource.Dispatched.Count == 0,
        "Global target loss on a different peer's command retires all prior routes.");
    // Authorization-only failures before sampling do not claim a global loss.
    ticket = (await globalBroker.ReadAsync("A", SpotifyAllowed, default)).Target!;
    Check((await globalBroker.ReadAsync("B", () => false, default)).Target == null &&
        await globalBroker.ExecuteAsync("A", ticket.RouteId, "next", null, SpotifyAllowed, default), "Unauthorized unsampled requests do not invalidate another authorized peer.");
}

Console.WriteLine($"PASS: {passed} Windows core checks. No desktop input was injected.");

sealed class TestClock : TimeProvider
{
    private DateTimeOffset now = DateTimeOffset.Parse("2026-01-01T00:00:00Z", global::System.Globalization.CultureInfo.InvariantCulture);
    public override DateTimeOffset GetUtcNow() => now;
    public void Advance(TimeSpan duration) => now += duration;
}

sealed class SpotifyTestClock : TimeProvider
{
    private long ticks;
    public override long TimestampFrequency => TimeSpan.TicksPerSecond;
    public override long GetTimestamp() => ticks;
    public void Advance(TimeSpan span) => ticks += span.Ticks;
}

sealed class FakeSpotifySource : ISpotifyTargetSource
{
    public SpotifyObservation? Observation { get; set; }
    public Func<Task<SpotifyObservation?>>? OnCapture { get; set; }
    public Func<SpotifyObservation, string, double?, Func<bool>, CancellationToken, Task<bool>>? OnDispatch { get; set; }
    public Action? BeforeNativeAdmission { get; set; }
    public List<SpotifyObservation> Dispatched { get; } = [];
    public Task<SpotifyObservation?> CaptureAsync(CancellationToken token) => OnCapture?.Invoke() ?? Task.FromResult(Observation);
    public Task<bool> DispatchAsync(SpotifyObservation observation, string command, double? position,
        Func<bool> stillAuthorized, CancellationToken token)
    {
        BeforeNativeAdmission?.Invoke();
        if (!stillAuthorized() || token.IsCancellationRequested) return Task.FromResult(false);
        Dispatched.Add(observation);
        return OnDispatch?.Invoke(observation, command, position, stillAuthorized, token) ?? Task.FromResult(true);
    }
}
