using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Serialization;
using Avalonia.Threading;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Player;

namespace PluuuPlayer.Core;

public enum DownloadState { Waiting, Loading, Paused, Failed, Finished }

/// <summary>Ein geladener oder gerade ladender Titel.</summary>
public sealed record Download
{
    public sealed record Subtitle(string File, string? Title, string? Language, string? Format, bool IsForced, bool IsHearingImpaired);
    public sealed record Pending(double Position, bool IsWatched, string Revision);

    public required JellyfinItem Item { get; init; }
    /// <summary>Ordner dieses Titels. Bleibt gleich, auch wenn sich der Ordner für neue Downloads ändert.</summary>
    public required string Folder { get; init; }
    /// <summary>Konto, das ihn geladen hat. Fehlt bei Downloads aus Fassungen bis 0.16, bis sich wieder jemand anmeldet.</summary>
    public string? Owner { get; init; }
    public string? SourceId { get; init; }
    public string? SourceName { get; init; }
    public DownloadState State { get; init; }
    public string? Message { get; init; }
    public string? File { get; init; }
    public List<Subtitle> Subtitles { get; init; } = [];
    public long Received { get; init; }
    public long Expected { get; init; }
    /// <summary>Prüfsumme des Servers zur Datei. Hat sie sich geändert, beginnt der Download von vorn.</summary>
    public string? Tag { get; init; }
    /// <summary>Zuletzt geschaute Stelle, solange der Server sie noch nicht kennt.</summary>
    public double? Position { get; init; }
    /// <summary>Ohne Verbindung bis zum Ende geschaut, der Server weiß es noch nicht.</summary>
    public bool IsWatched { get; init; }
    /// <summary>Fortschritt getrennt nach Server und Benutzer. Alte Angaben ohne Zuordnung bleiben erhalten, werden aber nicht versendet.</summary>
    public Dictionary<string, Pending> PendingPositions { get; init; } = [];
    public DateTimeOffset AddedAt { get; init; } = DateTimeOffset.Now;

    [JsonIgnore] public string Id => Item.Id;
    [JsonIgnore] public double Progress => Expected > 0 ? Math.Min((double)Received / Expected, 1) : 0;
    [JsonIgnore] public bool IsActive => State is DownloadState.Waiting or DownloadState.Loading;
}

/// <summary>
/// Lädt Filme und Folgen auf die Festplatte. Unterbrochene Downloads macht die App an derselben Stelle weiter, auch nach einem Neustart.
/// Läuft auf dem Thread der Oberfläche, nur das Übertragen selbst nicht.
/// </summary>
public sealed class DownloadCenter : IOfflineLibrary
{
    private sealed class DownloadException(string message) : Exception(message);

    private const int Parallel = 2;
    private static readonly HttpClient Http = new(new SocketsHttpHandler { ConnectTimeout = TimeSpan.FromSeconds(20) }) { Timeout = Timeout.InfiniteTimeSpan };
    private readonly string _index;

    private readonly Dictionary<string, CancellationTokenSource> _running = [];
    private readonly Func<JellyfinClient?> _client;
    private readonly Func<PlayerSettings> _settings;
    private readonly SemaphoreSlim _preparing = new(1);
    private bool? _isAllowed;
    private bool _syncing;

    /// <summary>Downloads aller Konten. Ihr Ordner ist eindeutig, auch wenn zwei Konten denselben Titel laden.</summary>
    internal List<Download> Every { get; }
    /// <summary>Was das angemeldete Konto geladen hat.</summary>
    public List<Download> All
    {
        get
        {
            var owner = Owner(_client());
            return [.. Every.Where(download => download.Owner is null || download.Owner == owner)];
        }
    }
    /// <summary>Liste oder Zustand haben sich geändert.</summary>
    public event Action? Changed;
    /// <summary>Nur der Fortschritt eines Titels hat sich geändert.</summary>
    public event Action<Download>? Progressed;

    public DownloadCenter(Func<JellyfinClient?> client, Func<PlayerSettings> settings, string? indexPath = null)
    {
        (_client, _settings) = (client, settings);
        _index = indexPath ?? Path.Combine(Folders.Settings, "downloads.json");
        // Beim Beenden angehaltene Downloads laufen nach dem Start von selbst weiter.
        Every = [.. (Json.Read<List<Download>>(_index) ?? []).Select(download => download.State == DownloadState.Loading ? download with { State = DownloadState.Waiting } : download)];
        Dispatcher.UIThread.Post(SessionChanged);
    }

    // Abfragen

    public Download? this[string id] => All.FirstOrDefault(download => download.Id == id);
    private Download? At(string folder) => Every.FirstOrDefault(download => download.Folder == folder);
    public bool IsFinished(string id) => this[id]?.State == DownloadState.Finished;
    public int ActiveCount => All.Count(download => download.IsActive);
    public long UsedBytes => All.Where(download => download.State == DownloadState.Finished).Sum(download => download.Received);

    public long FreeBytes
    {
        get
        {
            try { return new DriveInfo(Path.GetPathRoot(Path.GetFullPath(_settings().Downloads))!).AvailableFreeSpace; }
            catch (Exception error) when (error is IOException or ArgumentException or UnauthorizedAccessException) { return 0; }
        }
    }

    public string? Image(string id, bool isWide) => this[id] is not { } download ? null
        : (isWide ? new[] { "breit.jpg", "plakat.jpg" } : ["plakat.jpg", "breit.jpg"]).Select(name => Path.Combine(download.Folder, name)).FirstOrDefault(File.Exists);

    // Steuern

    public void Add(JellyfinItem item, JellyfinMediaSource? version = null)
    {
        if (this[item.Id] is { } known)
        {
            if (known.State is not (DownloadState.Failed or DownloadState.Paused)) return;
            // Dieselbe Fassung geht weiter, wo sie aufgehört hat.
            if (version is null || version.Id == known.SourceId)
            {
                Resume(item.Id);
                return;
            }
            Remove(item.Id);
        }
        Every.Add(new Download
        {
            Item = item, Owner = Owner(_client()), SourceId = version?.Id, SourceName = version is null ? null : new VersionInfo(version).Title,
            Folder = FreeFolder(Path.Combine(_settings().Downloads, FolderName(item))),
        });
        Save();
        Pump();
    }

    /// <summary>Jeder Download bekommt seinen eigenen Ordner. Sonst hinge die neue Fassung am angefangenen Teil der alten.</summary>
    private string FreeFolder(string wanted)
    {
        var folder = wanted;
        for (var number = 2; Directory.Exists(folder) || At(folder) is not null; number++) folder = $"{wanted} ({number})";
        return folder;
    }

    /// <summary>"Hafenviertel S1 E2 - Strandgut" statt einer Kennung, damit man die Dateien auch im Explorer findet.</summary>
    private static string FolderName(JellyfinItem item)
    {
        var title = item.Kind == ItemKind.Episode ? $"{item.SeriesName} {item.EpisodeLabel} - {item.Title}"
            : item.ProductionYear is { } year ? $"{item.Title} ({year})" : item.Title;
        var safe = string.Concat(title.Select(letter => Path.GetInvalidFileNameChars().Contains(letter) ? '_' : letter)).Trim(' ', '.');
        // Die Kennung trennt Titel mit gleichem Namen.
        return $"{(safe.Length > 80 ? safe[..80].Trim() : safe)} [{string.Concat(item.Id.Where(char.IsAsciiLetterOrDigit).Take(8))}]";
    }

    public void Pause(string id)
    {
        if (this[id] is not { } known) return;
        Update(known.Folder, download => download with { State = DownloadState.Paused });
        Cancel(known.Folder);
        Pump();
    }

    public void Resume(string id)
    {
        if (this[id] is not { State: DownloadState.Paused or DownloadState.Failed } known) return;
        Update(known.Folder, download => download with { State = DownloadState.Waiting, Message = null });
        Pump();
    }

    public async void Remove(string id)
    {
        if (this[id] is not { } download) return;
        Cancel(download.Folder);
        Every.Remove(download);
        Save();
        Pump();
        // Die Übertragung braucht einen Moment, bis sie die Datei losgelassen hat.
        for (var attempt = 0; attempt < 10; attempt++)
        {
            try
            {
                DeleteFiles(download);
                return;
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException) { await Task.Delay(300); }
        }
    }

    /// <summary>Löscht nur, was die App selbst angelegt hat. Eigene Dateien im selben Ordner bleiben liegen.</summary>
    private static void DeleteFiles(Download download)
    {
        if (!Directory.Exists(download.Folder)) return;
        foreach (var name in new[] { "plakat.jpg", "breit.jpg", PartName, download.File }.Concat(download.Subtitles.Select(subtitle => subtitle.File)).OfType<string>())
            File.Delete(Path.Combine(download.Folder, name));
        if (!Directory.EnumerateFileSystemEntries(download.Folder).Any()) Directory.Delete(download.Folder);
    }

    private void Cancel(string folder)
    {
        if (_running.Remove(folder, out var running)) running.Cancel();
    }

    // Übertragen

    private const string PartName = "video.teil";

    /// <summary>Startet wartende Downloads, höchstens zwei gleichzeitig.</summary>
    private void Pump()
    {
        foreach (var download in All.Where(download => download.State == DownloadState.Waiting).ToList())
        {
            if (_running.Count >= Parallel || _client() is not { } client) return;
            if (_running.ContainsKey(download.Folder)) continue;
            var cancel = new CancellationTokenSource();
            _running[download.Folder] = cancel;
            Run(download.Folder, client, cancel);
        }
    }

    private async void Run(string folder, JellyfinClient client, CancellationTokenSource cancel)
    {
        try
        {
            var ways = await Prepare(folder, client, cancel.Token);
            DownloadException? rejection = null;
            foreach (var way in ways)
            {
                try
                {
                    await Transfer(folder, way, cancel.Token);
                    rejection = null;
                    break;
                }
                catch (DownloadException error) { rejection = error; }
            }
            if (rejection is not null) throw rejection;
        }
        catch (OperationCanceledException) when (cancel.IsCancellationRequested) { return; }
        catch (Exception error)
        {
            if (!cancel.IsCancellationRequested) Update(folder, download => download with
            {
                State = DownloadState.Failed,
                Message = error is HttpRequestException or HttpIOException or OperationCanceledException
                    ? "Die Verbindung ist abgebrochen. Klicke auf „Noch mal versuchen“, es geht an derselben Stelle weiter." : Formats.ErrorText(error),
            });
        }
        if (_running.GetValueOrDefault(folder) == cancel) _running.Remove(folder);
        Pump();
    }

    private async Task<List<StreamCandidate>> Prepare(string folder, JellyfinClient client, CancellationToken cancel)
    {
        // Nacheinander, denn Plugins suchen ihre Quellen erst auf Anfrage und wären sonst überfordert.
        await _preparing.WaitAsync(cancel);
        try
        {
            var download = At(folder) ?? throw new OperationCanceledException();
            var isAllowed = _isAllowed ?? await client.AllowsDownloads().WaitAsync(cancel);
            _isAllowed = isAllowed;
            if (!isAllowed) throw new DownloadException("Dein Server erlaubt diesem Benutzer keine Downloads.");
            var plan = await client.PlaybackPlan(download.Id, download.SourceId ?? _settings().DownloadQuality.Pick(await client.Versions(download.Id).WaitAsync(cancel))?.Id, cancel: cancel);
            var ways = plan.Candidates.Where(way => way.Method != StreamMethod.Transcode && !way.IsPlaylist).ToList();
            if (ways.Count == 0) throw new DownloadException("Diese Quelle gibt es nur als Stream. Wähle eine andere.");
            Directory.CreateDirectory(download.Folder);
            var part = new FileInfo(Path.Combine(download.Folder, PartName));
            // Ein Gigabyte bleibt frei, sonst wird der PC träge.
            if (plan.Source.Size is { } size && size - (part.Exists ? part.Length : 0) > FreeBytes - 1_000_000_000)
                throw new DownloadException($"Zu wenig Speicher. Gebraucht werden {Formats.FileSize(size)}.");
            var details = download.Item;
            try { details = await client.Item(download.Id).WaitAsync(cancel); }
            catch (JellyfinException) { }
            cancel.ThrowIfCancellationRequested();
            Update(folder, known => known with
            {
                Item = details, SourceId = plan.Source.Id, SourceName = new VersionInfo(plan.Source).Title, Expected = plan.Source.Size ?? known.Expected,
                State = DownloadState.Loading, Message = null,
            });
            SaveExtras(folder, plan, details, client);
            return ways;
        }
        finally { _preparing.Release(); }
    }

    /// <summary>Überträgt die Datei. Ist ein Teil schon da, geht es dort weiter, solange der Server das erlaubt.</summary>
    private async Task Transfer(string folder, StreamCandidate way, CancellationToken cancel)
    {
        var download = At(folder) ?? throw new OperationCanceledException();
        var part = Path.Combine(download.Folder, PartName);
        var known = File.Exists(part) ? new FileInfo(part).Length : 0;

        using var request = new HttpRequestMessage(HttpMethod.Get, way.Url);
        foreach (var (name, value) in way.Headers) request.Headers.TryAddWithoutValidation(name, value);
        if (known > 0) request.Headers.Range = new RangeHeaderValue(known, null);
        using var response = await Http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancel);

        var tag = response.Headers.ETag?.Tag ?? response.Content.Headers.LastModified?.ToString("O");
        var isWhole = response.StatusCode == HttpStatusCode.RequestedRangeNotSatisfiable && response.Content.Headers.ContentRange?.Length == known;
        if (!isWhole)
        {
            // Manche Quellen antworten mit einer Fehlerseite statt mit dem Film.
            var type = response.Content.Headers.ContentType?.MediaType ?? "";
            if (known > 0 && (response.StatusCode == HttpStatusCode.RequestedRangeNotSatisfiable
                || response.StatusCode == HttpStatusCode.PartialContent && download.Tag is not null && tag is not null && tag != download.Tag))
            {
                // Die Datei auf dem Server ist eine andere als beim letzten Mal.
                File.Delete(part);
                Update(folder, entry => entry with { Tag = null });
                await Transfer(folder, way, cancel);
                return;
            }
            if (!response.IsSuccessStatusCode || type.StartsWith("text/", StringComparison.Ordinal) || type.Contains("json") || type.Contains("mpegurl"))
                throw new DownloadException("Die Quelle hat keine Datei geliefert. Versuch es mit einer anderen.");
            var continues = response.StatusCode == HttpStatusCode.PartialContent;
            if (!continues) known = 0;
            var expected = response.Content.Headers.ContentLength is { } length ? known + length : download.Expected;
            Update(folder, entry => entry with { Tag = tag, Expected = expected, Received = known });
            var received = await Task.Run(() => Copy(folder, response, part, continues, known, cancel), cancel);
            if (response.Content.Headers.ContentLength is not null && received < expected) throw new HttpRequestException("Unvollständig");
            known = received;
        }
        if (known < 50_000) throw new DownloadException("Die Quelle hat keine Datei geliefert. Versuch es mit einer anderen.");

        var name1 = "video" + Extension(response, At(folder)?.Item, download.SourceId);
        File.Move(part, Path.Combine(download.Folder, name1), overwrite: true);
        Update(folder, entry => entry with { State = DownloadState.Finished, File = name1, Received = known, Expected = known, Message = null });
    }

    private async Task<long> Copy(string folder, HttpResponseMessage response, string part, bool continues, long received, CancellationToken cancel)
    {
        await using var source = await response.Content.ReadAsStreamAsync(cancel);
        await using var target = new FileStream(part, continues ? FileMode.Append : FileMode.Create, FileAccess.Write, FileShare.Read, 1 << 20);
        var buffer = new byte[1 << 18];
        var reported = DateTime.UtcNow;
        while (true)
        {
            // Kommt eine Minute lang nichts, ist die Verbindung tot.
            using var patience = CancellationTokenSource.CreateLinkedTokenSource(cancel);
            patience.CancelAfter(TimeSpan.FromMinutes(1));
            var count = await source.ReadAsync(buffer, patience.Token);
            if (count == 0) return received;
            await target.WriteAsync(buffer.AsMemory(0, count), cancel);
            received += count;
            if (DateTime.UtcNow - reported < TimeSpan.FromMilliseconds(500)) continue;
            reported = DateTime.UtcNow;
            var now = received;
            Dispatcher.UIThread.Post(() =>
            {
                var index = Every.FindIndex(entry => entry.Folder == folder && entry.State == DownloadState.Loading);
                if (index >= 0) Progressed?.Invoke(Every[index] = Every[index] with { Received = now });
            });
        }
    }

    private static string Extension(HttpResponseMessage response, JellyfinItem? item, string? sourceId)
    {
        var name = response.Content.Headers.ContentDisposition?.FileName?.Trim('"') ?? "";
        var container = item?.MediaSources?.FirstOrDefault(source => source.Id == sourceId)?.Container?.Split(',')[0];
        return new[] { Path.GetExtension(name), "." + container }.Select(ending => ending.ToLowerInvariant())
            .FirstOrDefault(ending => ending is ".mkv" or ".mp4" or ".m4v" or ".mov" or ".avi" or ".ts" or ".m2ts" or ".webm" or ".wmv") ?? ".mkv";
    }

    /// <summary>Bilder und Untertitel, damit auch ohne Verbindung alles da ist.</summary>
    private async void SaveExtras(string folder, PlaybackPlan plan, JellyfinItem item, JellyfinClient client)
    {
        if (At(folder) is null) return;
        async Task<bool> Fetch(string? url, string name)
        {
            if (url is null || await ExternalFiles.Load(client, url) is not { Length: > 0 } data || At(folder) is null) return false;
            try { await File.WriteAllBytesAsync(Path.Combine(folder, name), data); }
            catch (IOException) { return false; }
            return true;
        }
        await Fetch(client.ImageUrl(item, ImageShape.Poster, 500), "plakat.jpg");
        await Fetch(client.ImageUrl(item, ImageShape.Landscape, 900), "breit.jpg");
        List<Download.Subtitle> saved = [];
        for (var number = 0; number < plan.ExternalSubtitles.Count; number++)
        {
            var subtitle = plan.ExternalSubtitles[number];
            var name = $"untertitel-{number}.{ExternalFiles.Extension(subtitle.Format)}";
            if (await Fetch(subtitle.Url, name)) saved.Add(new(name, subtitle.Title, subtitle.Language, subtitle.Format, subtitle.IsForced, subtitle.IsHearingImpaired));
        }
        Update(folder, download => download with { Subtitles = saved });
    }

    private void Update(string folder, Func<Download, Download> change)
    {
        var index = Every.FindIndex(download => download.Folder == folder);
        if (index < 0) return;
        Every[index] = change(Every[index]);
        Save();
    }

    private void Save()
    {
        Json.Write(_index, Every);
        Changed?.Invoke();
    }

    /// <summary>Ein anderes Konto, oder keines mehr. Was dem alten gehört, hält an und wartet, bis es sich wieder anmeldet.</summary>
    public void SessionChanged()
    {
        _isAllowed = null;
        var owner = Owner(_client());
        var hasChanged = false;
        for (var index = 0; index < Every.Count; index++)
        {
            var download = Every[index];
            if (download.Owner is null && owner is not null) download = download with { Owner = owner };
            if (download.Owner != owner && download.Owner is not null)
            {
                Cancel(download.Folder);
                if (download.State == DownloadState.Loading) download = download with { State = DownloadState.Waiting };
            }
            if (ReferenceEquals(download, Every[index])) continue;
            Every[index] = download;
            hasChanged = true;
        }
        if (hasChanged) Save();
        Pump();
    }

    // Abspielen ohne Verbindung

    public PlaybackPlan? Plan(JellyfinItem item)
    {
        if (this[item.Id] is not { State: DownloadState.Finished, File: { } file } download) return null;
        var video = Path.Combine(download.Folder, file);
        if (!File.Exists(video)) return null;
        var source = download.Item.MediaSources?.FirstOrDefault(source => source.Id == download.SourceId)
            ?? new JellyfinMediaSource { Id = download.SourceId, Name = download.SourceName };
        return new PlaybackPlan(item.Id, source, [source], null, [new StreamCandidate(StreamMethod.Local, video, new Dictionary<string, string>())],
            download.Subtitles.Select(subtitle => new ExternalSubtitle(
                Path.Combine(download.Folder, subtitle.File), subtitle.Title, subtitle.Language, subtitle.Format, subtitle.IsForced, subtitle.IsHearingImpaired)).ToList());
    }

    private static string? Owner(JellyfinClient? client) => client?.Credentials?.UserId is { Length: > 0 } user
        ? Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(client.BaseUrl.AbsoluteUri.TrimEnd('/') + "\n" + user))) : null;

    public double? Position(JellyfinItem item, JellyfinClient? client = null) =>
        Owner(client ?? _client()) is { } owner ? Pending(item.Id, owner)?.Position : null;

    /// <summary>Die Stellen sind selbst nach Konten getrennt. Haben zwei Konten denselben Titel, bleiben beide Einträge gleich.</summary>
    private Download.Pending? Pending(string id, string owner) =>
        Every.Where(download => download.Id == id).Select(download => download.PendingPositions?.GetValueOrDefault(owner)).FirstOrDefault(pending => pending is not null);

    private void ChangePending(string id, Action<Dictionary<string, Download.Pending>> change)
    {
        foreach (var folder in Every.Where(download => download.Id == id).Select(download => download.Folder).ToList())
            Update(folder, download =>
            {
                var pending = new Dictionary<string, Download.Pending>(download.PendingPositions ?? []);
                change(pending);
                return download with { PendingPositions = pending };
            });
    }

    /// <summary>Kurz vor dem Ende gilt der Titel als gesehen und beginnt beim nächsten Mal von vorn.</summary>
    public string? Remember(double position, double duration, JellyfinItem item, JellyfinClient? client = null)
    {
        if (Owner(client ?? _client()) is not { } owner || Every.All(download => download.Id != item.Id)) return null;
        var isWatched = duration > 0 && position / duration > 0.92;
        var revision = Guid.NewGuid().ToString("N");
        ChangePending(item.Id, pending => pending[owner] = new Download.Pending(isWatched ? 0 : position, isWatched, revision));
        return revision;
    }

    public void MarkSynced(string itemId, JellyfinClient client, string? revision)
    {
        if (revision is null || Owner(client) is not { } owner || Pending(itemId, owner)?.Revision != revision) return;
        ChangePending(itemId, pending => pending.Remove(owner));
    }

    public JellyfinItem? EpisodeAfter(JellyfinItem item)
    {
        static int Order(JellyfinItem item) => (item.ParentIndexNumber ?? 0) * 10_000 + (item.IndexNumber ?? 0);
        return item.SeriesId is null ? null : All.Where(download => download.State == DownloadState.Finished && download.Item.SeriesId == item.SeriesId)
            .Select(download => download.Item).Where(other => Order(other) > Order(item)).MinBy(Order);
    }

    /// <summary>Meldet dem Server nach, was ohne Verbindung geschaut wurde.</summary>
    public async Task SyncPositions()
    {
        if (_syncing || _client() is not { } client || Owner(client) is not { } owner) return;
        _syncing = true;
        try
        {
            foreach (var download in Every.DistinctBy(download => download.Id).ToList())
            {
                if (!ReferenceEquals(client, _client())) return;
                if (Pending(download.Id, owner) is not { } pending || pending.Position <= 0 && !pending.IsWatched) continue;
                try { await (pending.IsWatched ? client.SetPlayed(true, download.Id) : client.ReportOffline(download.Id, download.SourceId, pending.Position)); }
                catch (JellyfinException) { return; }
                MarkSynced(download.Id, client, pending.Revision);
            }
        }
        finally { _syncing = false; }
    }
}
