using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Trackers;

namespace PluuuPlayer.Core;

/// <summary>Verwaltet die verbundenen Dienste und meldet ihnen, was gerade läuft.</summary>
public sealed class TrackerCenter
{
    public sealed record Account
    {
        public TrackerToken? Token { get; init; }
        public bool IsEnabled { get; init; } = true;
        /// <summary>Ob die App dort weitermacht, wo der Dienst aufgehört hat.</summary>
        public bool Resumes { get; init; }
    }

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
    public TrackerClient Client(TrackerService service) => new(service, AppInfo.ClientId(service.ToString()) ?? "", AppInfo.Version, Rerouted);

    /// <summary>Nur bei Prüfungen mit eigenem Datenordner: Statt der echten Dienste antwortet der Beispielserver unter dieser Adresse.</summary>
    private static readonly string? Stage = Folders.IsTest ? Environment.GetEnvironmentVariable("PLUUU_TRACKER") : null;
    public static readonly HttpClient? Rerouted = Stage is null ? null : new HttpClient(Reroute(new SocketsHttpHandler())) { Timeout = TimeSpan.FromSeconds(20) };

    public static HttpMessageHandler Reroute(HttpMessageHandler inner) => Stage is null ? inner : new Detour(Stage, inner);

    private sealed class Detour(string stage, HttpMessageHandler inner) : DelegatingHandler(inner)
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel)
        {
            if (request.RequestUri is { Scheme: "https" } address) request.RequestUri = new Uri($"{stage}/{address.Host}{address.PathAndQuery}");
            return base.SendAsync(request, cancel);
        }
    }

    public void SetEnabled(TrackerService service, bool isEnabled) => Update(service, For(service) with { IsEnabled = isEnabled });

    public void SetResumes(TrackerService service, bool resumes) => Update(service, For(service) with { Resumes = resumes });

    public void Connect(TrackerService service, TrackerToken token)
    {
        Messages.Remove(service);
        Update(service, new Account { Token = token, Resumes = For(service).Resumes });
    }

    public void Disconnect(TrackerService service)
    {
        Messages.Remove(service);
        Update(service, For(service) with { Token = null });
    }

    /// <summary>Laufende Erneuerungen. Trakt nimmt ein Erneuerungstoken nur einmal an, zwei zugleich würden den Benutzer abmelden.</summary>
    private readonly Dictionary<TrackerService, Task<TrackerToken>> _renewals = [];

    /// <summary>Gültiges Token, falls nötig erneuert. null ohne Anmeldung.</summary>
    public async Task<TrackerToken?> Token(TrackerService service)
    {
        if (For(service).Token is not { } token || !token.NeedsRefresh() || token.RefreshToken is null) return For(service).Token;
        if (!_renewals.TryGetValue(service, out var renewal)) _renewals[service] = renewal = Renew();
        try { return await renewal; }
        catch (TrackerException error) when (error.Failure == TrackerFailure.SignedOut)
        {
            Expire(service);
            throw;
        }

        async Task<TrackerToken> Renew()
        {
            try
            {
                var fresh = await Client(service).Refresh(token);
                // Wer sich inzwischen abgemeldet hat, bleibt abgemeldet.
                if (For(service).Token == token) Update(service, For(service) with { Token = fresh });
                return fresh;
            }
            finally { _renewals.Remove(service); }
        }
    }

    /// <summary>Der Dienst nimmt das Token nicht mehr an.</summary>
    public void Expire(TrackerService service)
    {
        if (!IsConnected(service)) return;
        Messages[service] = new TrackerException(TrackerFailure.SignedOut).Message;
        Update(service, For(service) with { Token = null });
    }

    private void Update(TrackerService service, Account account)
    {
        _accounts[service] = account;
        Vault.Save("tracker", _accounts);
        Changed?.Invoke();
    }

    /// <summary>Führt etwas mit einem Titel bei allen Diensten aus, bei denen man angemeldet ist, zum Beispiel bewerten.</summary>
    /// <returns>Wo es geklappt hat, sonst der Grund.</returns>
    public async Task<(List<TrackerService> Done, string? Problem)> Everywhere(JellyfinItem item, Func<TrackerClient, DiscoverItem, TrackerToken, Task> action, TrackerService? only = null)
    {
        List<TrackerService> done = [];
        string? problem = null;
        foreach (var service in TrackerClient.DiscoverServices.Where(service => IsConnected(service) && (only is null || only == service)))
        {
            try
            {
                if (item.AsDiscoverItem(service) is { } entry && await Token(service) is { } token)
                {
                    await action(Client(service), entry, token);
                    done.Add(service);
                }
                else problem = $"{service} erkennt diesen Titel nicht.";
            }
            catch (TrackerException error) { problem = error.Message; }
            catch (Exception error) when (error is HttpRequestException or OperationCanceledException) { problem = $"Keine Verbindung zu {service}."; }
        }
        return (done, problem);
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
        var client = Client(service);
        try
        {
            if (await Token(service) is not { } token) return;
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
            var details = await client.Recognized(await client.Item(item.Id));
            if (details.Kind != ItemKind.Episode) return new TrackedItem(details.Title, details.ProductionYear, Ids(details), null, details.IsAnime);
            if (details is not { SeriesId: { } seriesId, ParentIndexNumber: { } season, IndexNumber: { } number }) return null;
            var series = await client.Recognized(await client.Item(seriesId));
            return new TrackedItem(series.Title, series.ProductionYear, Ids(series), new TrackedEpisode(season, number, Ids(details)), series.IsAnime);
        }
        catch (JellyfinException) { return null; }

        static Dictionary<string, string> Ids(JellyfinItem item) => (item.ProviderIds ?? []).Where(id => id.Value is not null)
            .GroupBy(id => id.Key.ToLowerInvariant()).ToDictionary(group => group.Key, group => group.First().Value!);
    }
}
