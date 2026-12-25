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
        checks += await RelativeRoutesAsync(storage, token);
        return checks;
    }

    private static async Task<int> RelativeRoutesAsync(Storage storage, CancellationToken token)
    {
        var checks = 0;
        void Check(bool success, string message) { if (!success) throw new Exception(message); checks++; }
        var engine = new Engine(storage, _ => throw new Exception("Relative step injected desktop input."));
        using var wire = new GateStream(false);
        using var native = new NativeConnection("step-fixture", wire);
        engine.AddNative(native);
        var a = Guid.NewGuid().ToString("D"); var b = Guid.NewGuid().ToString("D");
        string NewGeneration() => Guid.NewGuid().ToString("D");
        var generationA = NewGeneration(); var generationB = NewGeneration();
        object StepTab(int id, string route, string? generation) =>
            new { platform = "netflix", tabId = id, routeId = route, stepReady = generation != null, stepRouteId = generation, title = "Fixture", paused = false, position = 100, duration = 240, ended = false, capabilities = new[] { "seek" } };
        Task State(int active, bool ready, string firstRoute) =>
            engine.UpdateNativeAsync(native, NativeProtocol.Parse(JsonSerializer.SerializeToUtf8Bytes(new
            {
                version = 1,
                type = "browser.stepState",
                activeTabId = active,
                tabs = new[] { StepTab(1, firstRoute, ready ? generationA : null), StepTab(2, b, generationB) }
            }, Protocol.Json)), token);
        JsonElement Target(bool v2 = true) => JsonSerializer.SerializeToElement(engine.BrowserTargetSnapshot(v2), Protocol.Json).GetProperty("target");
        string Lease(bool v2 = true) => Target(v2).GetProperty("routeId").GetString()!;
        Command Step(string session, string lease, string command = "seekBack10") => new(Guid.NewGuid(), 1, "browser.commandFor", JsonSerializer.SerializeToElement(new { sessionId = session, routeId = lease, command }));
        Command Absolute(string lease) => new(Guid.NewGuid(), 1, "browser.commandFor",
            JsonSerializer.SerializeToElement(new { sessionId = "step-fixture:1", routeId = lease, command = "seek", position = 125 }));
        async Task Reject(Command command)
        {
            var length = wire.Length;
            try { await engine.ExecuteAsync(command, token); throw new Exception("Unadmitted step executed."); }
            catch (InvalidOperationException) { Check(wire.Length == length, "Unadmitted step emitted no native frame."); }
        }
        try { await State(1, true, a); throw new Exception("Unnegotiated state accepted."); }
        catch (FormatException) { Check(wire.Length == 0, "Unnegotiated frame has no effect."); }
        var legacyTab = new { platform = "netflix", tabId = 1, routeId = a, title = "Fixture", paused = false, position = 100, duration = 240, ended = false, capabilities = new[] { "seek" } };
        await engine.UpdateNativeAsync(native, NativeProtocol.Parse(JsonSerializer.SerializeToUtf8Bytes(new { version = 1, type = "browser.routedState", activeTabId = 1, tabs = new[] { legacyTab } }, Protocol.Json)), token);
        Check(!Target().GetProperty("relativeSeek").GetBoolean(), "Legacy companion does not offer exact relative intent.");
        var legacyLease = Lease(false);
        var preStepLease = Lease();
        Check(legacyLease != preStepLease, "V2 has a distinct ticket even when no steps are available.");
        await Reject(Step("step-fixture:1", legacyLease));
        await Reject(Step("step-fixture:1", preStepLease));
        await native.OfferFeaturesAsync(token);
        wire.SetLength(0); wire.Position = 0;
        await State(1, true, a);
        var first = Lease();
        Check(first != preStepLease && first != legacyLease && Target().GetProperty("relativeSeek").GetBoolean(), "Only negotiated current route advertises step.");
        Check(Lease(false) == legacyLease, "Readiness acquisition preserves ordinary v1 lease.");
        await Reject(Step("step-fixture:1", legacyLease));
        Check(!Target(false).TryGetProperty("relativeSeek", out _) && !Target(false).GetProperty("playback").TryGetProperty("stepReady", out _) && !Target(false).GetProperty("playback").TryGetProperty("stepRouteId", out _) &&
            !JsonSerializer.SerializeToElement(engine.Snapshot(), Protocol.Json).GetProperty("playback").TryGetProperty("stepReady", out _) && !JsonSerializer.SerializeToElement(engine.Snapshot(), Protocol.Json).GetProperty("playback").TryGetProperty("stepRouteId", out _), "v1 target and socket schemas stay exact.");
        var task = engine.ExecuteAsync(Step("step-fixture:1", first), token);
        wire.Position = 0;
        using var frame = JsonDocument.Parse((await NativeFrames.ReadAsync(wire, token))!);
        var request = frame.RootElement;
        var id = request.GetProperty("id").GetString();
        Check(request.GetProperty("command").GetString() == "seekBack10" && request.GetProperty("expectedRouteId").GetString() == generationA &&
            !request.TryGetProperty("position", out _) && request.GetProperty("tabId").GetInt32() == 1, "Native receives exact guarded intent without cached position.");
        Check(await NativeFrames.ReadAsync(wire, token) == null, "Exactly one step frame.");
        native.Complete(JsonSerializer.SerializeToElement(new { version = 1, type = "browser.guardedResult", id, routeId = a, ok = true }));
        Check(!task.IsCompleted, "Ordinary content route cannot acknowledge a step.");
        native.Complete(JsonSerializer.SerializeToElement(new { version = 1, type = "browser.guardedResult", id, routeId = generationA, ok = true }));
        await task;
        await State(1, false, a);
        Check(!Target().GetProperty("relativeSeek").GetBoolean(), "Content or capability loss retires readiness.");
        Check(Lease(false) == legacyLease, "Readiness loss preserves v1 lease.");
        await Reject(Step("step-fixture:1", first));
        // Real absolute dispatch via the original v1 ticket while the new
        // capability is unavailable. The content route and absolute value are unchanged.
        wire.SetLength(0); wire.Position = 0;
        var ordinary = engine.ExecuteAsync(Absolute(legacyLease), token);
        wire.Position = 0;
        using var absoluteFrame = JsonDocument.Parse((await NativeFrames.ReadAsync(wire, token))!);
        var absoluteRequest = absoluteFrame.RootElement;
        Check(absoluteRequest.GetProperty("expectedRouteId").GetString() == a && absoluteRequest.GetProperty("position").GetDouble() == 125 &&
            absoluteRequest.GetProperty("command").GetString() == "seek", "Old v1 ordinary command remains usable after readiness loss.");
        generationA = NewGeneration();
        await State(1, true, a);
        native.Complete(JsonSerializer.SerializeToElement(new { version = 1, type = "browser.guardedResult", id = absoluteRequest.GetProperty("id").GetString(), routeId = a, ok = true }));
        await ordinary;
        Check(Lease() != first && Lease(false) == legacyLease, "Readiness restoration retires only v2 ticket.");
        var newA = Lease();
        // A loss/reacquisition can arrive as a new ready generation without a
        // separate false snapshot. Even a correlated late ACK remains stale.
        wire.SetLength(0); wire.Position = 0;
        var pendingStep = engine.ExecuteAsync(Step("step-fixture:1", newA, "seekForward10"), token);
        wire.Position = 0;
        using var pendingFrame = JsonDocument.Parse((await NativeFrames.ReadAsync(wire, token))!);
        var dispatchedGeneration = generationA;
        generationA = NewGeneration();
        await State(1, true, a);
        native.Complete(JsonSerializer.SerializeToElement(new { version = 1, type = "browser.guardedResult", id = pendingFrame.RootElement.GetProperty("id").GetString(), routeId = dispatchedGeneration, ok = true }));
        try { await pendingStep; throw new Exception("Stale relative ACK accepted."); }
        catch (InvalidOperationException) { Check(Lease() != newA && Lease(false) == legacyLease, "New generation retires old v2 ticket even without false state."); }
        await Reject(Step("step-fixture:1", newA));
        newA = Lease();
        await State(2, true, a);
        await Reject(Step("step-fixture:1", newA));
        await State(1, true, a);
        await Reject(Step("step-fixture:1", newA));
        var selected = Lease();
        await State(1, true, Guid.NewGuid().ToString("D"));
        await Reject(Step("step-fixture:1", selected));
        // Hold the real native send lock, then retire and reacquire readiness
        // before the queued command reaches its final write admission.
        var latestRoute = Guid.NewGuid().ToString("D");
        await State(1, true, latestRoute);
        var beforeLock = Lease();
        wire.SetLength(0); wire.Position = 0; wire.Arm();
        var heldOffer = native.OfferFeaturesAsync(token);
        await wire.Blocked.Task.WaitAsync(token);
        var queued = engine.ExecuteAsync(Step("step-fixture:1", beforeLock), token);
        Check(!queued.IsCompleted, "Relative step waits on the native send lock.");
        await State(1, false, latestRoute);
        generationA = NewGeneration();
        await State(1, true, latestRoute);
        wire.Release.TrySetResult(); await heldOffer;
        try { await queued; throw new Exception("Stale relative command was emitted after readiness changed."); }
        catch (InvalidOperationException) { }
        wire.Position = 0;
        using var priorOffer = JsonDocument.Parse((await NativeFrames.ReadAsync(wire, token))!);
        using var priorStep = JsonDocument.Parse((await NativeFrames.ReadAsync(wire, token))!);
        Check(priorOffer.RootElement.GetProperty("type").GetString() == "native.features" &&
            priorStep.RootElement.GetProperty("type").GetString() == "native.stepOffer" && await NativeFrames.ReadAsync(wire, token) == null,
            "Capability loss and restoration before write emits no relative operation.");
        engine.RemoveNative(native.Id);
        Check(Target().ValueKind == JsonValueKind.Null, "Disconnect removes the new target as well.");
        return checks;
    }

    private sealed class GateStream(bool blockInitially = true) : MemoryStream
    {
        private bool held = !blockInitially;
        public void Arm() => held = false;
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
        using var stepOffer = JsonDocument.Parse((await NativeFrames.ReadAsync(wireA, token))!);
        if (frame.RootElement.GetProperty("type").GetString() != "native.features" ||
            stepOffer.RootElement.GetProperty("type").GetString() != "native.stepOffer" ||
            stepOffer.RootElement.EnumerateObject().Count() != 2 || await NativeFrames.ReadAsync(wireA, token) != null)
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
