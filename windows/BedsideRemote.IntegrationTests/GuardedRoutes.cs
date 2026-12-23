using System;
using System.IO;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using BedsideRemote.Agent;
using BedsideRemote.Core;

public static class GuardedRoutes
{
    public static async Task<int> RunAsync(Storage storage, CancellationToken token)
    {
        var checks = 0;
        void Check(bool success, string message) { if (!success) throw new Exception(message); checks++; }
        string a = Guid.NewGuid().ToString("D"), b = Guid.NewGuid().ToString("D"), changed = Guid.NewGuid().ToString("D");
        var engine = new Engine(storage, _ => throw new Exception("Guarded browser command injected desktop input."));
        using var wire = new MemoryStream();
        using var native = new NativeConnection("guarded-fixture", wire);
        engine.AddNative(native);
        object Tab(int id, string? route, string[] caps) => new { platform = "netflix", tabId = id, routeId = route, title = "Fixture", paused = true, position = 10, duration = 120, ended = false, capabilities = caps };
        async Task State(int? active, string? first, string[] caps)
        {
            var json = active == null ? JsonSerializer.SerializeToUtf8Bytes(new { version = 1, type = "browser.routedState", tabs = new[] { Tab(1, first, caps), Tab(2, b, ["seek", "playPause"]) } }, Protocol.Json)
                : JsonSerializer.SerializeToUtf8Bytes(new { version = 1, type = "browser.routedState", activeTabId = active, tabs = new[] { Tab(1, first, caps), Tab(2, b, ["seek", "playPause"]) } }, Protocol.Json);
            await engine.UpdateNativeAsync(native, NativeProtocol.Parse(json), token);
        }
        JsonElement Target() => JsonSerializer.SerializeToElement(engine.BrowserTargetSnapshot(), Protocol.Json).GetProperty("target");
        Command Seek(string session, string route) => new(Guid.NewGuid(), 1, "browser.commandFor", JsonSerializer.SerializeToElement(new { sessionId = session, routeId = route, command = "seek", position = 80 }));
        async Task Reject(Command command)
        {
            var before = wire.Length;
            try { await engine.ExecuteAsync(command, token); throw new Exception("Guarded stale command was accepted."); }
            catch (InvalidOperationException) { Check(wire.Length == before, "Stale guarded request emitted a native command."); }
        }
        await State(1, a, ["seek", "playPause"]);
        var original = Target();
        var originalLease = original.GetProperty("routeId").GetString()!;
        Check(original.GetProperty("sessionId").GetString() == "guarded-fixture:1" && Guid.TryParse(originalLease, out _) && originalLease != a &&
            original.GetProperty("playback").GetProperty("tabId").GetInt32() == 1 && !original.GetProperty("playback").TryGetProperty("routeId", out _), "Coherent target snapshot.");
        var legacy = JsonSerializer.SerializeToElement(engine.Snapshot(), Protocol.Json).GetProperty("playback");
        Check(!legacy.TryGetProperty("routeId", out _), "Existing socket playback schema unchanged.");
        await State(2, a, ["seek", "playPause"]);
        await Reject(Seek("guarded-fixture:1", originalLease));
        var firstBLease = Target().GetProperty("routeId").GetString()!;
        await State(1, a, ["seek", "playPause"]);
        var renewedALease = Target().GetProperty("routeId").GetString()!;
        Check(renewedALease != originalLease, "A→B→A must issue a new mobile selection lease despite unchanged content route.");
        await Reject(Seek("guarded-fixture:1", originalLease));
        await State(2, a, ["seek", "playPause"]);
        Check(Target().GetProperty("routeId").GetString() != firstBLease, "B selection also has a new lease.");
        var secondBLease = Target().GetProperty("routeId").GetString()!;
        await State(null, a, ["seek", "playPause"]);
        Check(Target().ValueKind == JsonValueKind.Null, "Unknown selected tab is not actionable.");
        await Reject(Seek("guarded-fixture:2", secondBLease));
        await State(1, changed, ["seek"]);
        await Reject(Seek("guarded-fixture:1", renewedALease));
        var changedLease = Target().GetProperty("routeId").GetString()!;
        await State(1, changed, ["playPause"]);
        await Reject(Seek("guarded-fixture:1", changedLease));
        await State(1, null, ["seek"]);
        Check(Target().ValueKind == JsonValueKind.Null, "Old top content capability unknown.");
        await Reject(Seek("guarded-fixture:1", changedLease));
        await State(1, changed, ["seek"]);
        var finalALease = Target().GetProperty("routeId").GetString()!;
        await Reject(Seek("guarded-fixture:1", changedLease));
        var guarded = engine.ExecuteAsync(Seek("guarded-fixture:1", finalALease), token);
        wire.Position = 0;
        using var requestDoc = JsonDocument.Parse((await NativeFrames.ReadAsync(wire, token))!);
        var request = requestDoc.RootElement;
        var id = request.GetProperty("id").GetString()!;
        Check(request.GetProperty("type").GetString() == "browser.routedCommand" &&
            request.GetProperty("tabId").GetInt32() == 1 && request.GetProperty("expectedRouteId").GetString() == changed,
            "Native command routes exact tab and lease.");
        native.Complete(JsonSerializer.SerializeToElement(new { version = 1, type = "browser.result", id, ok = true }));
        native.Complete(JsonSerializer.SerializeToElement(new { version = 1, type = "browser.guardedResult", id, routeId = a, ok = true }));
        Check(!guarded.IsCompleted, "Legacy or wrong-route result cannot complete guarded command.");
        await State(2, changed, ["seek"]);
        native.Complete(JsonSerializer.SerializeToElement(new { version = 1, type = "browser.guardedResult", id, routeId = changed, ok = true }));
        await guarded;
        Check(Target().GetProperty("sessionId").GetString() == "guarded-fixture:2", "Delayed valid acknowledgement belongs to original request; B remains selected.");
        var finalBLease = Target().GetProperty("routeId").GetString()!;
        wire.SetLength(0); wire.Position = 0;
        var nav = engine.ExecuteAsync(new Command(Guid.NewGuid(), 2, "browser.navigateFor", JsonSerializer.SerializeToElement(new { sessionId = "guarded-fixture:2", routeId = finalBLease, key = "right" })), token);
        wire.Position = 0;
        using var navDoc = JsonDocument.Parse((await NativeFrames.ReadAsync(wire, token))!);
        var navRequest = navDoc.RootElement;
        Check(navRequest.GetProperty("tabId").GetInt32() == 2 && navRequest.GetProperty("command").GetString() == "navigateRight", "Guarded navigation exact tab.");
        native.Complete(JsonSerializer.SerializeToElement(new { version = 1, type = "browser.guardedResult", id = navRequest.GetProperty("id").GetString(), routeId = b, ok = true }));
        await nav;
        engine.RemoveNative(native.Id);
        Check(Target().ValueKind == JsonValueKind.Null, "Disconnect invalidates route.");
        await Reject(Seek("guarded-fixture:2", finalBLease));
        checks += await RecheckBeforeWriteAsync(storage, token);
        return checks;
    }

    private sealed class GateStream : MemoryStream
    {
        private bool held;
        public TaskCompletionSource Blocked { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public TaskCompletionSource Release { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public override async ValueTask WriteAsync(ReadOnlyMemory<byte> buffer, CancellationToken token = default)
        {
            if (!held) { held = true; Blocked.TrySetResult(); await Release.Task.WaitAsync(token); }
            await base.WriteAsync(buffer, token);
        }
    }

    private static async Task<int> RecheckBeforeWriteAsync(Storage storage, CancellationToken token)
    {
        var engine = new Engine(storage, _ => throw new Exception("Guarded action injected desktop input."));
        using var wireA = new GateStream();
        using var wireB = new MemoryStream();
        using var a = new NativeConnection("A", wireA);
        using var b = new NativeConnection("B", wireB);
        engine.AddNative(a); engine.AddNative(b);
        var routeA = Guid.NewGuid().ToString();
        var routeB = Guid.NewGuid().ToString();
        object Tab(int id, string route) => new { platform = "netflix", tabId = id, routeId = route, title = "Fixture", paused = true, position = 10, duration = 120, ended = false, capabilities = new[] { "playPause" } };
        Task State(NativeConnection peer, int active, params object[] tabs) => engine.UpdateNativeAsync(peer, NativeProtocol.Parse(JsonSerializer.SerializeToUtf8Bytes(new { version = 1, type = "browser.routedState", activeTabId = active, tabs }, Protocol.Json)), token);
        string Route() => JsonSerializer.SerializeToElement(engine.BrowserTargetSnapshot(), Protocol.Json).GetProperty("target").GetProperty("routeId").GetString()!;
        await State(a, 1, Tab(1, routeA));
        await State(b, 1, Tab(1, routeB), Tab(2, routeB));
        var selected = Route();
        var offer = a.OfferFeaturesAsync(token);
        await wireA.Blocked.Task.WaitAsync(token);
        using var actionCancellation = CancellationTokenSource.CreateLinkedTokenSource(token);
        var command = engine.ExecuteAsync(new Command(Guid.NewGuid(), 1, "browser.commandFor", JsonSerializer.SerializeToElement(new { sessionId = "A:1", routeId = selected, command = "playPause" })), actionCancellation.Token);
        if (command.IsCompleted) throw new Exception("Fixture command did not wait for held native write lock.");
        await State(b, 2, Tab(1, routeB), Tab(2, routeB));
        wireA.Release.TrySetResult();
        await offer;
        var completed = await Task.WhenAny(command, Task.Delay(500, token));
        if (completed != command)
        {
            actionCancellation.Cancel();
            try { await command; } catch (OperationCanceledException) { }
            throw new Exception("Guarded action did not reject selection changed to another peer while waiting for native send lock.");
        }
        try { await command; throw new Exception("Stale action acknowledged."); }
        catch (InvalidOperationException) { }
        wireA.Position = 0;
        using var frame = JsonDocument.Parse((await NativeFrames.ReadAsync(wireA, token))!);
        if (frame.RootElement.GetProperty("type").GetString() != "native.features" || await NativeFrames.ReadAsync(wireA, token) != null)
            throw new Exception("Wrong-peer route emitted a command after selection change.");
        // Explicit selection returns from peer B to A without changing A's
        // content route. A captured mobile token must still be retired.
        wireA.SetLength(0); wireA.Position = 0;
        var back = engine.ExecuteAsync(new Command(Guid.NewGuid(), 2, "browser.select", JsonSerializer.SerializeToElement(new { sessionId = "A:1" })), token);
        wireA.Position = 0;
        using var selectFrame = JsonDocument.Parse((await NativeFrames.ReadAsync(wireA, token))!);
        if (selectFrame.RootElement.GetProperty("command").GetString() != "selectTab") throw new Exception("Expected explicit selection.");
        a.Complete(JsonSerializer.SerializeToElement(new { version = 1, type = "browser.result", id = selectFrame.RootElement.GetProperty("id").GetString(), ok = true }));
        await back;
        if (Route() == selected) throw new Exception("Cross-peer A→B→A reused stale mobile selection lease.");
        var sent = wireA.Length;
        try
        {
            await engine.ExecuteAsync(new Command(Guid.NewGuid(), 3, "browser.commandFor", JsonSerializer.SerializeToElement(new { sessionId = "A:1", routeId = selected, command = "playPause" })), token);
            throw new Exception("Old A lease accepted after returning from peer B.");
        }
        catch (InvalidOperationException) { }
        if (wireA.Length != sent) throw new Exception("Old A lease emitted a frame after returning from peer B.");
        return 4;
    }
}
