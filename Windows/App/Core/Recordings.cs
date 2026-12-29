using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Core;

/// <summary>Geplante, laufende und fertige Aufnahmen auf dem Server.</summary>
public sealed class RecordingCenter(JellyfinClient client)
{
    private DateTime _loadedAt;
    private readonly SemaphoreSlim _loading = new(1);

    public List<RecordingTimer>? Timers { get; private set; }
    public List<JellyfinItem>? Finished { get; private set; }
    public string? Failure { get; private set; }

    public event Action? Changed;

    public async Task Open(bool isForced = false)
    {
        if (!isForced && (_loading.CurrentCount == 0 || DateTime.UtcNow - _loadedAt < TimeSpan.FromMinutes(1))) return;
        // Nach einer Änderung muss auch hinter einem laufenden Abruf neu geladen werden.
        await _loading.WaitAsync();
        try
        {
            var (timers, finished) = (client.Timers(), client.Recordings());
            await Task.WhenAll(timers, finished);
            (Timers, Finished) = (await timers, await finished);
            (Failure, _loadedAt) = (null, DateTime.UtcNow);
        }
        catch (Exception error) { Failure = Formats.ErrorText(error); }
        finally { _loading.Release(); }
        Changed?.Invoke();
    }

    public RecordingTimer? For(LiveProgram program) => Timers?.FirstOrDefault(timer => timer.ProgramId == program.Id);

    /// <summary>Was auf einem Sender gerade aufgenommen wird.</summary>
    public RecordingTimer? Running(string channelId) =>
        Timers?.FirstOrDefault(timer => timer.ChannelId == channelId && (timer.IsRunning || timer.Start <= DateTimeOffset.Now && timer.End > DateTimeOffset.Now));

    /// <returns>Warum es nicht ging. null: Es hat geklappt.</returns>
    public Task<string?> Record(LiveProgram program, bool wholeSeries = false) => Do(() => client.Record(program, wholeSeries));

    /// <summary>Ohne Programmdaten nimmt der Server zwei Stunden auf. Man kann jederzeit vorher aufhören.</summary>
    public Task<string?> Record(JellyfinItem channel) => channel.CurrentProgram is { End: { } end } program && end > DateTimeOffset.Now ? Record(program)
        : Do(() => client.Record(channel, DateTimeOffset.Now, DateTimeOffset.Now.AddHours(2)));

    public Task<string?> Cancel(RecordingTimer timer) => Do(() => client.Cancel(timer), known => known.Id == timer.Id);
    public Task<string?> CancelSeries(string id) => Do(() => client.CancelSeries(id), known => known.SeriesTimerId == id);
    public Task<string?> Delete(JellyfinItem recording) => Do(() => client.DeleteRecording(recording.Id));

    /// <param name="isGone">Was danach nicht mehr in der Liste stehen darf, auch wenn sie sich gerade nicht neu laden lässt.</param>
    private async Task<string?> Do(Func<Task> action, Func<RecordingTimer, bool>? isGone = null)
    {
        try { await action(); }
        catch (Exception error) { return error is JellyfinException { Status: 403 } ? "Dein Benutzer darf auf diesem Server nicht aufnehmen. Der Verwalter kann es in Jellyfin bei deinem Benutzer unter „Live-TV“ erlauben." : Formats.ErrorText(error); }
        _loadedAt = default;
        if (isGone is not null) Timers = Timers?.Where(timer => !isGone(timer)).ToList();
        // Der Server legt die Aufnahme einen Augenblick später an.
        await Task.Delay(400);
        await Open(isForced: true);
        return null;
    }
}
