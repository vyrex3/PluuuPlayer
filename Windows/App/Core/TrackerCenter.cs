using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Trackers;

namespace PluuuPlayer.Core;

/// <summary>Verwaltet die verbundenen Dienste und meldet ihnen, was gerade läuft.</summary>
public sealed class TrackerCenter
{
    public sealed record Account { public TrackerToken? Token { get; init; } public bool IsEnabled { get; init; } = true; }

    private readonly Dictionary<TrackerService, Account> _accounts = Vault.Load<Dictionary<TrackerService, Account>>("tracker") ?? [];
    private (string Id, Task<TrackedItem?> Item)? _current;
    /// <summary>Meldungen laufen nacheinander, damit „Stopp" nie „Start" überholt.</summary>
    private Task _queue = Task.CompletedTask;
    public Task Reported => _queue;

    /// <summary>Letztes Ergebnis je Dienst, zur Anzeige in den Einstellungen.</summary>
    public Dictionary<TrackerService, string> Messages { get; } = [];
    public event Action? Changed;

    public Account For(TrackerService service) => _accounts.GetValueOrDefault(service) ?? new Account();
    public bool IsConnected(TrackerService service) => For(service).Token is not null;
    public static bool IsAvailable(TrackerService service) => AppInfo.ClientId(service.ToString()) is not null;
    public TrackerClient Client(TrackerService service) => new(service, AppInfo.ClientId(service.ToString()) ?? "", AppInfo.Version);

    public void SetEnabled(TrackerService service, bool isEnabled) => Update(service, For(service) with { IsEnabled = isEnabled });

    public void Connect(TrackerService service, TrackerToken token)
    {
        Messages.Remove(service);
        Update(service, new Account { Token = token });
    }

    public void Disconnect(TrackerService service)
    {
        Messages.Remove(service);
        Update(service, For(service) with { Token = null });
    }

    private void Update(TrackerService service, Account account)
    {
        _accounts[service] = account;
        Vault.Save("tracker", _accounts);
        Changed?.Invoke();
    }

    public void Report(TrackingEvent action, JellyfinItem item, double progress, JellyfinClient client)
    {
        var active = TrackerServices.All.Where(service => For(service).IsEnabled && IsConnected(service)).ToList();
        if (active.Count == 0) return;
        if (_current?.Id != item.Id) _current = (item.Id, Describe(item, client));
        _queue = Next(_queue, _current.Value.Item);

        async Task Next(Task previous, Task<TrackedItem?> details)
        {
            await previous;
            if (await details is not { } tracked) return;
            foreach (var service in active) await Send(action, tracked, progress, service);
        }
    }

    private async Task Send(TrackingEvent action, TrackedItem item, double progress, TrackerService service)
    {
        if (For(service).Token is not { } token) return;
        var client = Client(service);
        try
        {
            if (token.NeedsRefresh() && token.RefreshToken is not null)
            {
                token = await client.Refresh(token);
                Update(service, For(service) with { Token = token });
            }
            var name = item.Episode is { } episode ? $"{item.Title} S{episode.Season} E{episode.Number}" : item.Title;
            if (service.TracksOnlyAnime())
            {
                // Diese Dienste kennen keinen laufenden Film, nur gesehene Folgen.
                if (!item.IsAnime || action != TrackingEvent.Stop || progress < 80) return;
                Messages[service] = await client.MarkWatched(item, token) ? $"{name} eingetragen" : $"{name} nicht geändert";
            }
            else
            {
                await client.Scrobble(action, item, progress, token);
                Messages[service] = action switch
                {
                    TrackingEvent.Start => $"Läuft gerade: {name}",
                    TrackingEvent.Pause => $"Pausiert: {name}",
                    _ => progress >= 80 ? $"{name} als gesehen eingetragen" : $"{name} gemerkt bei {(int)progress} %",
                };
            }
        }
        catch (Exception error) when (error is TrackerException or HttpRequestException or OperationCanceledException)
        {
            if (error is TrackerException { Failure: TrackerFailure.SignedOut }) Update(service, For(service) with { Token = null });
            Messages[service] = error is TrackerException ? error.Message : "Keine Verbindung zum Dienst.";
        }
        Changed?.Invoke();
    }

    /// <summary>Holt die Kennungen des Titels. Bei Folgen zählen die der Serie.</summary>
    private static async Task<TrackedItem?> Describe(JellyfinItem item, JellyfinClient client)
    {
        try
        {
            var details = await client.Item(item.Id);
            if (details.Kind != ItemKind.Episode) return new TrackedItem(details.Title, details.ProductionYear, Ids(details), null, details.IsAnime);
            if (details is not { SeriesId: { } seriesId, ParentIndexNumber: { } season, IndexNumber: { } number }) return null;
            var series = await client.Item(seriesId);
            return new TrackedItem(series.Title, series.ProductionYear, Ids(series), new TrackedEpisode(season, number, Ids(details)), series.IsAnime);
        }
        catch (JellyfinException) { return null; }

        static Dictionary<string, string> Ids(JellyfinItem item) => (item.ProviderIds ?? []).Where(id => id.Value is not null)
            .GroupBy(id => id.Key.ToLowerInvariant()).ToDictionary(group => group.Key, group => group.First().Value!);
    }
}
