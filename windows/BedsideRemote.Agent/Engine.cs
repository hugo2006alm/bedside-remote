using System.Text.Json;
using BedsideRemote.Core;

namespace BedsideRemote.Agent;

public sealed class Engine
{
    private readonly object sync = new();
    private readonly Storage storage;
    public MediaApps Apps { get; } = new();
    private readonly Func<Command, CancellationToken, Task> desktopInput;
    private static readonly SemaphoreSlim DesktopSync = new(1);
    private readonly SemaphoreSlim browserCommands = new(1);
    private readonly PlaybackQueue queue;
    private string persistedQueue;
    private readonly Dictionary<string, NativeConnection> native = [];
    private string? activeSession;
    // The mobile token is an independent selection lease, not the content route.
    // A cross-peer A→B→A selection must invalidate the old mobile token even
    // when the first extension has never observed the other native peer.
    private sealed record GuardedSelection(string SessionId, string ContentRoute, string Lease, string RelativeLease,
        NativeConnection Connection, int TabId, string? StepRoute)
    {
        public bool RelativeSeek => StepRoute != null;
    }
    private GuardedSelection? guardedSelection;
    private string? browserError;
    private string? pendingVideoId;
    private string? pendingConnectionId;
    private int? pendingTabId;
    public event Action? Changed;
    public Engine(Storage storage, Action<Command>? desktopInput = null, Func<Command, CancellationToken, Task>? desktopInputAsync = null)
    {
        this.storage = storage;
        this.desktopInput = desktopInputAsync ?? (desktopInput == null ? DesktopInput.ExecuteAsync : (command, _) => { desktopInput(command); return Task.CompletedTask; });
        queue = new(storage.Read<QueueSnapshot>("queue.json"));
        persistedQueue = JsonSerializer.Serialize(queue.Snapshot(), Protocol.Json);
    }
    public object Snapshot()
    {
        lock (sync)
        {
            var sessions = native.Values.SelectMany(connection => connection.Tabs.Select(tab => new
            {
                sessionId = SessionId(connection, tab),
                tabId = tab.GetProperty("tabId").GetInt32(),
                platform = tab.GetProperty("platform").GetString(),
                title = Shorten(tab.GetProperty("title").GetString()!, 48)
            })).OrderByDescending(x => x.sessionId == activeSession).Take(32).ToArray();
            var selected = FindActive();
            object? playback = null;
            if (selected != null)
            {
                var values = JsonSerializer.Deserialize<Dictionary<string, JsonElement>>(selected.Value.Tab)!;
                foreach (var field in new[] { "title", "channel", "thumbnail", "error" })
                    if (values.TryGetValue(field, out var value)) values[field] = JsonSerializer.SerializeToElement(Shorten(value.GetString()!, field == "thumbnail" ? 1024 : 128));
                if (browserError != null) values["error"] = JsonSerializer.SerializeToElement(Shorten(browserError, 256));
                playback = values;
            }
            return new
            {
                version = 1,
                type = "state",
                deviceName = Environment.MachineName,
                extensionConnected = native.Count > 0,
                activeSessionId = activeSession,
                sessions,
                playback,
                queue = queue.Items.Select(x => x with { Title = Shorten(x.Title, 64) }).ToArray(),
                currentEntryId = queue.CurrentEntryId
            };
        }
    }
    public object BrowserTargetSnapshot(bool relativeOffer = false)
    {
        lock (sync)
        {
            var selected = FindActive();
            var guarded = RefreshGuardedSelection();
            if (selected == null || guarded == null)
                return new { version = relativeOffer ? 2 : 1, target = (object?)null };
            var playback = JsonSerializer.Deserialize<Dictionary<string, JsonElement>>(selected.Value.Tab)!;
            // Do not expose image destinations, native route metadata or another target's error in this bounded response.
            playback.Remove("thumbnail");
            foreach (var field in new[] { "title", "channel", "error" })
                if (playback.TryGetValue(field, out var value)) playback[field] = JsonSerializer.SerializeToElement(Shorten(value.GetString()!, field == "error" ? 128 : 96));
            if (relativeOffer)
                return new { version = 2, target = new { sessionId = guarded.SessionId, routeId = guarded.RelativeLease, playback, relativeSeek = guarded.RelativeSeek } };
            return new { version = 1, target = new { sessionId = guarded.SessionId, routeId = guarded.Lease, playback } };
        }
    }
    public void AddNative(NativeConnection connection) { lock (sync) native.Add(connection.Id, connection); Changed?.Invoke(); }
    public void RemoveNative(string id)
    {
        lock (sync)
        {
            native.Remove(id);
            if (pendingConnectionId == id) { ClearPending(); queue.Disconnect(); }
            if (activeSession?.StartsWith(id + ":", StringComparison.Ordinal) == true) { activeSession = null; queue.Disconnect(); }
            RefreshGuardedSelection();
        }
        Changed?.Invoke();
    }
    public Task UpdateNativeAsync(NativeConnection connection, JsonElement message, CancellationToken token)
    {
        QueueEntry? next = null;
        lock (sync)
        {
            var previousActive = connection.ActiveTabId;
            var hadState = connection.HasState;
            var incoming = message.GetProperty("tabs").EnumerateArray().ToArray();
            var stateType = message.GetProperty("type").GetString();
            if (stateType == "browser.stepState" && !connection.StepOffered)
                throw new FormatException("Unnegotiated relative seek state.");
            connection.Routes = [];
            connection.StepRoutes = [];
            if (stateType is "browser.routedState" or "browser.stepState")
            {
                foreach (var tab in incoming)
                    if (tab.GetProperty("routeId").ValueKind == JsonValueKind.String)
                    {
                        var tabId = tab.GetProperty("tabId").GetInt32();
                        connection.Routes.Add(tabId, tab.GetProperty("routeId").GetString()!);
                        if (stateType == "browser.stepState" && tab.GetProperty("stepReady").GetBoolean()) connection.StepRoutes.Add(tabId, tab.GetProperty("stepRouteId").GetString()!);
                    }
                // Keep the existing socket state schema exact for old clients.
                connection.Tabs = incoming.Select(tab =>
                {
                    var legacy = JsonSerializer.Deserialize<Dictionary<string, JsonElement>>(tab)!;
                    legacy.Remove("routeId");
                    legacy.Remove("stepReady");
                    legacy.Remove("stepRouteId");
                    return JsonSerializer.SerializeToElement(legacy);
                }).ToArray();
            }
            else connection.Tabs = incoming.Select(x => x.Clone()).ToArray();
            connection.ActiveTabId = message.TryGetProperty("activeTabId", out var active) ? active.GetInt32() : null;
            connection.HasState = true;
            var waitingForTarget = pendingVideoId != null;
            if (waitingForTarget && connection.Id == pendingConnectionId)
            {
                var target = connection.Tabs.FirstOrDefault(t => t.GetProperty("platform").GetString() == "youtube" && t.TryGetProperty("videoId", out var video) && video.GetString() == pendingVideoId && (pendingTabId == null || t.GetProperty("tabId").GetInt32() == pendingTabId));
                if (target.ValueKind != JsonValueKind.Undefined) { activeSession = SessionId(connection, target); ClearPending(); waitingForTarget = false; }
            }
            if (!waitingForTarget && hadState && connection.ActiveTabId != previousActive)
            {
                var activated = connection.Tabs.FirstOrDefault(t => t.GetProperty("tabId").GetInt32() == connection.ActiveTabId);
                if (activated.ValueKind != JsonValueKind.Undefined) { activeSession = SessionId(connection, activated); queue.Disconnect(); }
            }
            if (!waitingForTarget && activeSession == null)
            {
                var candidate = connection.Tabs.FirstOrDefault(x => x.GetProperty("tabId").GetInt32() == connection.ActiveTabId);
                if (candidate.ValueKind == JsonValueKind.Undefined) candidate = connection.Tabs.FirstOrDefault();
                if (candidate.ValueKind != JsonValueKind.Undefined) activeSession = SessionId(connection, candidate);
            }
            var selected = FindActive();
            if (waitingForTarget) { if (selected == null) activeSession = null; }
            else if (selected == null) { activeSession = null; queue.Disconnect(); }
            else if (selected.Value.Connection.Id == connection.Id)
            {
                var tab = selected.Value.Tab;
                browserError = null;
                if (tab.GetProperty("platform").GetString() == "youtube")
                {
                    next = queue.Observe(activeSession!, tab.TryGetProperty("videoId", out var video) ? video.GetString() : null,
                        tab.GetProperty("ended").GetBoolean(), tab.GetProperty("title").GetString()!);
                    PersistQueue();
                }
                else queue.Disconnect();
            }
            RefreshGuardedSelection();
        }
        Changed?.Invoke();
        // Keep reading native frames while awaiting a browser result.
        if (next != null) _ = Task.Run(async () =>
        {
            try
            {
                await browserCommands.WaitAsync(token);
                try
                {
                    bool current;
                    lock (sync) current = queue.CurrentEntryId == next.EntryId;
                    if (current) await OpenAsync(next, token);
                }
                finally { browserCommands.Release(); }
            }
            catch (Exception ex) when (ex is IOException or TimeoutException or InvalidOperationException or OperationCanceledException) { SetError(ex.Message); }
        }, token);
        return Task.CompletedTask;
    }
    public static bool IsImmediate(Command command) => command.Action.StartsWith("input.", StringComparison.Ordinal) || command.Action == "media.command" && command.Payload.GetProperty("command").GetString() is not ("seekForward" or "seekBackward");
    public async Task ExecuteAsync(Command command, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        if (command.Action == "app.launch") { Apps.Launch(command.Payload.GetProperty("appId").GetString()!); return; }
        if (IsImmediate(command))
        {
            if (!DesktopSync.Wait(0)) throw new InvalidOperationException("Desktop input is busy. Wait for it to finish; this action was not queued.");
            try { token.ThrowIfCancellationRequested(); await desktopInput(command, token); }
            finally { DesktopSync.Release(); }
            return;
        }
        await browserCommands.WaitAsync(token);
        try { await ExecuteBrowserAsync(command, token); }
        finally { browserCommands.Release(); }
    }
    private async Task ExecuteBrowserAsync(Command command, CancellationToken token)
    {
        if (command.Action is "browser.commandFor" or "browser.navigateFor")
        {
            await GuardedBrowserCommandAsync(command, token);
            return;
        }
        if (command.Action == "browser.navigate")
        {
            var key = command.Payload.GetProperty("key").GetString()!;
            var action = key switch { "up" => "navigateUp", "down" => "navigateDown", "left" => "navigateLeft", "right" => "navigateRight", "enter" => "navigateEnter", "escape" => "navigateBack", _ => throw new FormatException("Unsupported navigation key.") };
            NativeConnection connection; int tabId;
            lock (sync)
            {
                var selected = FindActive() ?? throw new InvalidOperationException("Select a browser session before navigating.");
                connection = selected.Connection; tabId = selected.Tab.GetProperty("tabId").GetInt32();
            }
            CheckResult(await connection.CommandAsync(new() { ["command"] = action, ["tabId"] = tabId }, token));
            return;
        }
        if (command.Action == "media.command")
        {
            var value = command.Payload.GetProperty("command").GetString();
            if (value is "seekForward" or "seekBackward")
            {
                double position;
                lock (sync)
                {
                    var selected = FindActive() ?? throw new InvalidOperationException("No browser player is selected.");
                    position = Math.Max(0, selected.Tab.GetProperty("position").GetDouble() + (value == "seekForward" ? 10 : -10));
                }
                await BrowserCommandAsync("seek", position, token);
            }
            return;
        }
        var p = command.Payload;
        QueueEntry? open = null;
        lock (sync)
        {
            switch (command.Action)
            {
                case "browser.select":
                    var selectedId = p.GetProperty("sessionId").GetString()!;
                    if (!native.Values.Any(c => c.Tabs.Any(t => SessionId(c, t) == selectedId))) throw new InvalidOperationException("Browser session is unavailable.");
                    break;
                case "youtube.enqueue":
                    EnsureExtension();
                    var entry = queue.Enqueue(p.GetProperty("url").GetString()!, p.GetProperty("mode").GetString()!);
                    if (p.GetProperty("mode").GetString() == "now") open = entry;
                    break;
                case "queue.next": EnsureExtension(); open = queue.Step(1); break;
                case "queue.previous": EnsureExtension(); open = queue.Step(-1); break;
                case "queue.remove":
                    if (queue.CurrentEntryId == p.GetProperty("entryId").GetString()) ClearPending();
                    queue.Remove(p.GetProperty("entryId").GetString()!); break;
                case "queue.move": queue.Move(p.GetProperty("entryId").GetString()!, p.GetProperty("index").GetInt32()); break;
                case "queue.clear": ClearPending(); queue.Clear(); break;
            }
            PersistQueue();
        }
        Changed?.Invoke();
        if (command.Action == "browser.select") await BrowserSelectAsync(p.GetProperty("sessionId").GetString()!, token);
        if (command.Action == "browser.command") await BrowserCommandAsync(p.GetProperty("command").GetString()!, p.TryGetProperty("position", out var pos) ? pos.GetDouble() : null, token);
        if (open != null) await OpenAsync(open, token);
    }
    private GuardedSelection? RefreshGuardedSelection()
    {
        // Called under sync both at state/selection changes and at use.
        var selected = FindActive();
        if (selected == null ||
            selected.Value.Connection.ActiveTabId != selected.Value.Tab.GetProperty("tabId").GetInt32() ||
            !selected.Value.Connection.Routes.TryGetValue(selected.Value.Tab.GetProperty("tabId").GetInt32(), out var currentRoute))
            return guardedSelection = null;
        var (connection, tab) = selected.Value;
        var session = SessionId(connection, tab);
        var tabId = tab.GetProperty("tabId").GetInt32();
        var stepRoute = connection.StepOffered && tab.GetProperty("platform").GetString() == "netflix" &&
            tab.GetProperty("capabilities").EnumerateArray().Any(cap => cap.GetString() == "seek") &&
            connection.StepRoutes.TryGetValue(tabId, out var step) ? step : null;
        if (guardedSelection is { } existing && existing.SessionId == session &&
            ReferenceEquals(existing.Connection, connection) && existing.ContentRoute == currentRoute)
        {
            // Keep the exact v1 ordinary-selection ticket stable across a
            // relative-only capability change. V2 has a distinct ticket.
            if (existing.StepRoute == stepRoute) return existing;
            return guardedSelection = existing with { RelativeLease = Guid.NewGuid().ToString("D"), StepRoute = stepRoute };
        }
        return guardedSelection = new(session, currentRoute, Guid.NewGuid().ToString("D"), Guid.NewGuid().ToString("D"), connection, tabId, stepRoute);
    }
    private async Task GuardedBrowserCommandAsync(Command request, CancellationToken token)
    {
        var payload = request.Payload;
        var session = payload.GetProperty("sessionId").GetString()!;
        var route = Protocol.RouteId(payload, "routeId");
        var action = request.Action == "browser.navigateFor"
            ? payload.GetProperty("key").GetString() switch { "up" => "navigateUp", "down" => "navigateDown", "left" => "navigateLeft", "right" => "navigateRight", "enter" => "navigateEnter", "escape" => "navigateBack", _ => throw new FormatException("Unsupported navigation key.") }
            : payload.GetProperty("command").GetString()!;
        var relative = Protocol.IsRelativeSeek(action);
        GuardedSelection RequireCurrent()
        {
            token.ThrowIfCancellationRequested();
            var guarded = RefreshGuardedSelection();
            if (guarded == null || guarded.SessionId != session || (guarded.RelativeLease != route && (relative || guarded.Lease != route)))
                throw new InvalidOperationException("The selected browser target changed. Refresh its controls and try again.");
            if (relative && !guarded.RelativeSeek)
                throw new InvalidOperationException("Relative seek is unavailable for the selected player.");
            if (request.Action == "browser.commandFor" &&
                !FindActive()!.Value.Tab.GetProperty("capabilities").EnumerateArray().Any(x => x.GetString() == (Protocol.IsRelativeSeek(action) ? "seek" : action)))
                throw new InvalidOperationException("This action is unavailable for the selected player.");
            return guarded;
        }
        GuardedSelection admitted;
        lock (sync) admitted = RequireCurrent();
        Dictionary<string, object?> message = new() { ["command"] = action, ["tabId"] = admitted.TabId };
        if (payload.TryGetProperty("position", out var position)) message["position"] = position.GetDouble();

        // Selection or capabilities can change while waiting for the peer's
        // send lock. Re-admit while holding sync and initiate the frame write
        // under that same lock. Once writing starts it is dispatched, not a
        // distributed cancellation guarantee.
        Task AdmitWrite(Func<Task> write)
        {
            lock (sync)
            {
                var current = RequireCurrent();
                if (!ReferenceEquals(current.Connection, admitted.Connection) || current.ContentRoute != admitted.ContentRoute ||
                    (relative && current.StepRoute != admitted.StepRoute))
                    throw new InvalidOperationException("The selected browser target changed. Refresh its controls and try again.");
                return write();
            }
        }
        // Native result is correlated to both request ID and original content
        // route, never to the newer mobile selection lease.
        var result = await admitted.Connection.CommandAsync(message, token, relative ? admitted.StepRoute : admitted.ContentRoute, AdmitWrite);
        if (relative) lock (sync) RequireCurrent();
        if (!result.GetProperty("ok").GetBoolean())
            throw new InvalidOperationException(result.TryGetProperty("error", out var error) ? error.GetString() : "Browser rejected the guarded action.");
    }
    private async Task BrowserSelectAsync(string sessionId, CancellationToken token)
    {
        NativeConnection connection; int tabId;
        lock (sync)
        {
            var target = native.Values.SelectMany(c => c.Tabs.Select(t => (Connection: c, Tab: t))).FirstOrDefault(x => SessionId(x.Connection, x.Tab) == sessionId);
            connection = target.Connection ?? throw new InvalidOperationException("Browser session is unavailable.");
            tabId = target.Tab.GetProperty("tabId").GetInt32();
        }
        CheckResult(await connection.CommandAsync(new() { ["command"] = "selectTab", ["tabId"] = tabId }, token));
        lock (sync)
        {
            if (!native.ContainsKey(connection.Id) || !connection.Tabs.Any(t => t.GetProperty("tabId").GetInt32() == tabId)) throw new InvalidOperationException("Browser session closed while selecting it.");
            activeSession = sessionId; ClearPending(); queue.Disconnect();
            RefreshGuardedSelection();
        }
        Changed?.Invoke();
    }
    private async Task BrowserCommandAsync(string command, double? position, CancellationToken token)
    {
        NativeConnection connection; Dictionary<string, object?> message;
        lock (sync)
        {
            var selected = FindActive() ?? throw new InvalidOperationException("No browser player is selected.");
            if (!selected.Tab.GetProperty("capabilities").EnumerateArray().Any(x => x.GetString() == command)) throw new InvalidOperationException("This action is unavailable for the selected player.");
            connection = selected.Connection;
            message = new() { ["command"] = command, ["tabId"] = selected.Tab.GetProperty("tabId").GetInt32() };
            if (position != null) message["position"] = position;
        }
        CheckResult(await connection.CommandAsync(message, token));
    }
    private async Task OpenAsync(QueueEntry entry, CancellationToken token)
    {
        NativeConnection connection; Dictionary<string, object?> message = new() { ["command"] = "openYoutube", ["url"] = entry.Url };
        lock (sync)
        {
            EnsureExtension();
            var selected = FindActive();
            var youtube = native.Values.SelectMany(c => c.Tabs.Where(t => t.GetProperty("platform").GetString() == "youtube").Select(t => (Connection: c, Tab: t))).FirstOrDefault();
            if (selected?.Tab.GetProperty("platform").GetString() == "youtube") youtube = selected.Value;
            if (youtube.Connection != null)
            {
                connection = youtube.Connection; message["tabId"] = youtube.Tab.GetProperty("tabId").GetInt32(); activeSession = SessionId(connection, youtube.Tab);
            }
            else { connection = native.Values.First(); activeSession = null; }
            pendingVideoId = entry.VideoId; pendingConnectionId = connection.Id;
            pendingTabId = message.TryGetValue("tabId", out var tabId) ? (int)tabId! : null;
            RefreshGuardedSelection();
        }
        try { CheckResult(await connection.CommandAsync(message, token)); }
        catch (Exception ex) when (ex is IOException or InvalidOperationException or TimeoutException or OperationCanceledException)
        {
            lock (sync)
            {
                if (pendingVideoId == entry.VideoId) { ClearPending(); queue.CancelSelection(); PersistQueue(); }
            }
            SetError(ex.Message); throw;
        }
    }
    private void CheckResult(JsonElement result)
    {
        if (!result.GetProperty("ok").GetBoolean())
        {
            var error = result.TryGetProperty("error", out var text) ? text.GetString()! : "Browser rejected this action.";
            SetError(error); throw new InvalidOperationException(error);
        }
    }
    private void SetError(string error) { lock (sync) browserError = error; Changed?.Invoke(); }
    private void EnsureExtension() { if (native.Count == 0) throw new InvalidOperationException("Connect the browser companion: Zen/Firefox for YouTube, or Edge for the Netflix Store app."); }
    private void PersistQueue()
    {
        var snapshot = queue.Snapshot();
        var serialized = JsonSerializer.Serialize(snapshot, Protocol.Json);
        if (serialized == persistedQueue) return;
        storage.Save("queue.json", snapshot);
        persistedQueue = serialized;
    }
    private void ClearPending() { pendingVideoId = null; pendingConnectionId = null; pendingTabId = null; }
    private static string Shorten(string text, int length) => text.Length <= length ? text : text[..length];
    private static string SessionId(NativeConnection connection, JsonElement tab) => $"{connection.Id}:{tab.GetProperty("tabId").GetInt32()}";
    private (NativeConnection Connection, JsonElement Tab)? FindActive()
    {
        foreach (var connection in native.Values)
            foreach (var tab in connection.Tabs)
                if (SessionId(connection, tab) == activeSession) return (connection, tab);
        return null;
    }
}
