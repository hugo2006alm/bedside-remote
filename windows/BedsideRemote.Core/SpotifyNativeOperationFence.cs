namespace BedsideRemote.Core;

/// <summary>Retain the exact already-admitted native operation even when the caller's
/// deadline expires. No new sample or dispatch is admitted until it has actually
/// settled. If admission throws before returning an observable task, the source is
/// quarantined for its lifetime rather than guessing that no action occurred.</summary>
public sealed class SpotifyNativeOperationFence
{
    private readonly object gate = new();
    private bool admitting;
    private bool unknownAdmission;
    private Task<bool>? pending;

    public bool Ready
    {
        get { lock (gate) return ReadyLocked(); }
    }

    private bool ReadyLocked()
    {
        if (admitting || unknownAdmission) return false;
        if (pending is null) return true;
        if (!pending.IsCompleted) return false;
        _ = pending.Exception;
        pending = null;
        return true;
    }

    // start must synchronously select exactly the retained OS operation, or null
    // if no command was admitted. It must not pass the caller token to the OS task.
    public async Task<bool> DispatchAsync(Func<Task<bool>?> start, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        lock (gate)
        {
            if (!ReadyLocked()) return false;
            admitting = true;
        }
        // Cancellation before invocation is known to have admitted no native action.
        if (token.IsCancellationRequested)
        {
            lock (gate) admitting = false;
            token.ThrowIfCancellationRequested();
        }
        Task<bool>? exactOperation;
        try { exactOperation = start(); }
        catch
        {
            lock (gate)
            {
                unknownAdmission = true;
                admitting = false;
            }
            throw;
        }
        lock (gate)
        {
            pending = exactOperation;
            admitting = false;
        }
        if (exactOperation == null) return false;
        // A caller timeout will not cancel or discard this observation. Observe
        // a late fault even if the source is no longer sampled before exit.
        _ = exactOperation.ContinueWith(completed => { _ = completed.Exception; },
            CancellationToken.None, TaskContinuationOptions.OnlyOnFaulted | TaskContinuationOptions.ExecuteSynchronously,
            TaskScheduler.Default);
        return await exactOperation.WaitAsync(token);
    }
}
