using System.Collections.Concurrent;
using System.IO.Pipes;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.Json;
using BedsideRemote.Core;

namespace BedsideRemote.Agent;

public sealed class NativeConnection(string id, Stream stream) : IDisposable
{
    public string Id { get; } = id;
    public JsonElement[] Tabs { get; set; } = [];
    public int? ActiveTabId { get; set; }
    public bool HasState { get; set; }
    private readonly SemaphoreSlim sendLock = new(1);
    internal Dictionary<int, string> Routes { get; set; } = [];
    internal Dictionary<int, string> StepRoutes { get; set; } = [];
    internal bool StepOffered { get; private set; }
    private sealed record PendingResult(string? RouteId, TaskCompletionSource<JsonElement> Completion);
    private readonly ConcurrentDictionary<string, PendingResult> pending = new();
    public async Task OfferFeaturesAsync(CancellationToken token)
    {
        await sendLock.WaitAsync(token);
        try
        {
            await NativeFrames.WriteAsync(stream, JsonSerializer.SerializeToUtf8Bytes(new { version = 1, type = "native.features", features = new[] { "guardedBrowserV1" } }, Protocol.Json), token);
            // Old companions ignore the separate no-ID message. Never change
            // the guarded singleton feature envelope they already understand.
            await NativeFrames.WriteAsync(stream, JsonSerializer.SerializeToUtf8Bytes(new { version = 1, type = "native.stepOffer" }, Protocol.Json), token);
            StepOffered = true;
        }
        finally { sendLock.Release(); }
    }
    public async Task<JsonElement> CommandAsync(Dictionary<string, object?> message, CancellationToken cancellationToken, string? expectedRouteId = null, Func<Func<Task>, Task>? admitWrite = null)
    {
        if (message.TryGetValue("command", out var action) && action is string name && Protocol.IsRelativeSeek(name) &&
            (!StepOffered || expectedRouteId == null || admitWrite == null || message.ContainsKey("position")))
            throw new InvalidOperationException("Relative seek requires an offered, guarded native route.");
        var commandId = Guid.NewGuid().ToString();
        message["version"] = 1; message["type"] = expectedRouteId == null ? "browser.command" : "browser.routedCommand"; message["id"] = commandId;
        if (expectedRouteId != null) message["expectedRouteId"] = expectedRouteId;
        var completion = new TaskCompletionSource<JsonElement>(TaskCreationOptions.RunContinuationsAsynchronously);
        pending[commandId] = new(expectedRouteId, completion);
        try
        {
            await sendLock.WaitAsync(cancellationToken);
            try
            {
                var bytes = JsonSerializer.SerializeToUtf8Bytes(message, Protocol.Json);
                Task Write() => NativeFrames.WriteAsync(stream, bytes, cancellationToken);
                if (admitWrite == null) await Write();
                else await admitWrite(Write);
            }
            finally { sendLock.Release(); }
            return await completion.Task.WaitAsync(TimeSpan.FromSeconds(20), cancellationToken);
        }
        finally { pending.TryRemove(commandId, out _); }
    }
    public void Complete(JsonElement result)
    {
        if (!pending.TryGetValue(result.GetProperty("id").GetString()!, out var entry)) return;
        var type = result.GetProperty("type").GetString();
        if (entry.RouteId == null ? type != "browser.result" :
            type != "browser.guardedResult" || !result.TryGetProperty("routeId", out var route) || route.GetString() != entry.RouteId) return;
        entry.Completion.TrySetResult(result);
    }
    public void Dispose()
    {
        foreach (var item in pending.Values) item.Completion.TrySetException(new IOException("Browser disconnected."));
        stream.Dispose();
    }
}

public sealed class NativeBridge
{
    private readonly Engine engine;
    private readonly string pipeName;
    private readonly SemaphoreSlim connectionSlots = new(8);
    public NativeBridge(Engine engine) : this(engine, PipeName) { }
    internal NativeBridge(Engine engine, string pipeName) { this.engine = engine; this.pipeName = pipeName; }
    public const string ExtensionId = "bedside-remote@hugo2006alm";
    public const string EdgeOrigin = "chrome-extension://njonmppkkahpicnhbalebjbfngjfbcli/";
    public const string EdgeDevelopmentOrigin = "chrome-extension://lggdbmfkngfahhnmmibhmefgfgkgngkf/";
    public static string PipeName => "BedsideRemote-" + Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(WindowsIdentity.GetCurrent().User!.Value)))[..24];
    public async Task ListenAsync(CancellationToken cancellationToken)
    {
        while (!cancellationToken.IsCancellationRequested)
        {
            await connectionSlots.WaitAsync(cancellationToken);
            NamedPipeServerStream pipe;
            try { pipe = new NamedPipeServerStream(pipeName, PipeDirection.InOut, 8, PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly); }
            catch { connectionSlots.Release(); throw; }
            try { await pipe.WaitForConnectionAsync(cancellationToken); }
            catch { pipe.Dispose(); connectionSlots.Release(); throw; }
            _ = HandleAsync(pipe, cancellationToken);
        }
    }
    private async Task HandleAsync(NamedPipeServerStream pipe, CancellationToken cancellationToken)
    {
        var connection = new NativeConnection(Guid.NewGuid().ToString("N"), pipe);
        try
        {
            await connection.OfferFeaturesAsync(cancellationToken);
            engine.AddNative(connection);
            while (await NativeFrames.ReadAsync(pipe, cancellationToken) is { } bytes)
            {
                var message = NativeProtocol.Parse(bytes);
                if (message.GetProperty("type").GetString() is "browser.result" or "browser.guardedResult") connection.Complete(message);
                else await engine.UpdateNativeAsync(connection, message, cancellationToken);
            }
        }
        catch (Exception ex) when (ex is IOException or JsonException or FormatException or InvalidOperationException or KeyNotFoundException or OperationCanceledException) { }
        finally { engine.RemoveNative(connection.Id); connection.Dispose(); connectionSlots.Release(); }
    }
    public static bool IsNativeInvocation(string[] args) => args.Contains("--native", StringComparer.Ordinal) || (args.Length >= 2 && args[0].EndsWith(".json", StringComparison.OrdinalIgnoreCase)) || (args.Length > 0 && args[0].StartsWith("chrome-extension://", StringComparison.Ordinal));
    internal static bool IsAuthorizedInvocation(string[] args)
    {
        if (args.Length == 2 && args[1] == ExtensionId && (args[0] == "--native" || Path.IsPathFullyQualified(args[0]))) return true;
        if (args.Length is < 1 or > 2 || (args[0] != EdgeOrigin && args[0] != EdgeDevelopmentOrigin)) return false;
        return args.Length == 1 || (args[1].StartsWith("--parent-window=", StringComparison.Ordinal) && ulong.TryParse(args[1].AsSpan("--parent-window=".Length), System.Globalization.NumberStyles.None, System.Globalization.CultureInfo.InvariantCulture, out _));
    }
    public static async Task<int> RunHostAsync(string[] args)
    {
        // Firefox passes the full manifest path followed by the add-on ID. --native is also supported for diagnostic launchers.
        if (!IsAuthorizedInvocation(args)) return 2;
        try
        {
            using var pipe = new NamedPipeClientStream(".", PipeName, PipeDirection.InOut, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
            await pipe.ConnectAsync(5000);
            using var cancellation = new CancellationTokenSource();
            var input = Console.OpenStandardInput(); var output = Console.OpenStandardOutput();
            await NativeFrames.WriteAsync(output, JsonSerializer.SerializeToUtf8Bytes(new { version = 1, type = "native.ready" }, Protocol.Json), cancellation.Token);
            var toAgent = Pump(input, pipe, cancellation.Token); var toBrowser = Pump(pipe, output, cancellation.Token);
            await Task.WhenAny(toAgent, toBrowser);
            cancellation.Cancel();
            try { await Task.WhenAll(toAgent, toBrowser); } catch (OperationCanceledException) { }
            return 0;
        }
        catch (Exception ex) when (ex is IOException or TimeoutException or InvalidDataException) { return 1; }
    }
    private static async Task Pump(Stream source, Stream target, CancellationToken token)
    {
        while (await NativeFrames.ReadAsync(source, token) is { } bytes) await NativeFrames.WriteAsync(target, bytes, token);
    }
}
