using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Player;

namespace PluuuPlayer.Core;

public sealed record PlayRequest(JellyfinItem Item, bool FromBeginning, string? VersionId = null);

/// <summary>Öffnet die Auswahl „Quelle wählen". Die Fassungen laden dabei schon.</summary>
public sealed record SourceRequest(JellyfinItem Item, bool FromBeginning, bool IsDownload, Task<IReadOnlyList<JellyfinMediaSource>> Versions);

/// <summary>Zustand der ganzen App: Anmeldung, Einstellungen und der eine Player.</summary>
public sealed class AppModel
{
    private sealed record SavedSession(Uri BaseUrl, string ServerName, Credentials Credentials);
    public sealed record DeviceIdentity { public string Id { get; init; } = Guid.NewGuid().ToString(); }

    public static AppModel Shared { get; } = new();

    public JellyfinClient? Client { get; private set; }
    public string ServerName { get; private set; } = "";
    /// <summary>Steigt, sobald sich der Fortschritt auf dem Server geändert hat. Ansichten laden dann neu.</summary>
    public int LibraryVersion { get; private set; }

    public event Action? SessionChanged;
    public event Action? LibraryChanged;
    public event Action? DesignChanged;
    public event Action<PlayRequest>? PlayRequested;
    public event Action<SourceRequest>? SourceRequested;

    public ClientInfo Info { get; }
    public TitleIndex Titles { get; } = new();
    public SearchHistory Searches { get; } = new();
    public TrackerCenter Trackers { get; } = new();
    public DiscoverCenter Discover { get; }
    public ResumeCenter Resume { get; }
    public SongCenter Songs { get; } = new();
    public PlaybackController Playback { get; } = new();
    public PresenceCenter Presence { get; }
    public DownloadCenter Downloads { get; }

    private readonly Dictionary<Category, CategoryModel> _categories = [];
    private LiveModel? _live;
    private bool _isPreparing;

    private AppModel()
    {
        var device = Preferences.Load<DeviceIdentity>("geraet");
        Preferences.Save("geraet", device);
        Info = new ClientInfo("Pluuu Player", Environment.MachineName, device.Id, AppInfo.Version);
        if (Vault.Load<SavedSession>("anmeldung") is { } saved)
            (Client, ServerName) = (new JellyfinClient(saved.BaseUrl, Info, saved.Credentials), saved.ServerName);
        Discover = new DiscoverCenter(Trackers, Titles);
        Resume = new ResumeCenter(Trackers, Discover, Titles);
        Downloads = new DownloadCenter(() => Client, () => Settings);
        Playback.Offline = Downloads;
        Playback.ProgressSaved += NotifyLibraryChanged;
        Playback.Tracking += Trackers.Report;
        Presence = new PresenceCenter(Playback, () => Settings.Discord, () => Client);
        Presence.Apply();
    }

    // Einstellungen

    public PlayerSettings Settings
    {
        get;
        set
        {
            field = value;
            Preferences.Save("wiedergabe", value);
            Presence.Apply();
        }
    } = Preferences.Load<PlayerSettings>("wiedergabe");

    public AppTheme Theme
    {
        get;
        set
        {
            if (field == value) return;
            field = value;
            Preferences.Save("aussehen", value);
            DesignChanged?.Invoke();
        }
    } = Preferences.Load<AppTheme>("aussehen");

    public PlayerLook PlayerLook
    {
        get;
        set
        {
            if (field == value) return;
            field = value;
            Preferences.Save("player", value);
            DesignChanged?.Invoke();
        }
    } = Preferences.Load<PlayerLook>("player");

    /// <summary>Die gestaltete Figur.</summary>
    public MascotLook Mascot
    {
        get;
        set
        {
            if (field == value) return;
            field = value;
            Preferences.Save("figur", value);
            DesignChanged?.Invoke();
        }
    } = Preferences.Load<MascotLook>("figur");

    // Kategorien

    public CategoryModel Model(Category category, JellyfinClient client)
    {
        if (!_categories.TryGetValue(category, out var model)) _categories[category] = model = new CategoryModel(category, client);
        return model;
    }

    public LiveModel Live(JellyfinClient client) => _live ??= new LiveModel(client);

    /// <summary>Was auf einem Sender gerade läuft. Während des Schauens wechselt die Sendung.</summary>
    public LiveProgram? ProgramOn(JellyfinItem channel) => _live?.Current(channel.Id) ?? (channel.CurrentProgram is { } known && known.End > DateTimeOffset.Now ? known : null);

    private void ForgetLibrary()
    {
        Resume.Forget();
        _categories.Clear();
        _live = null;
        Titles.Close();
    }

    // Anmeldung

    /// <summary>Das Passwort wird nie gespeichert, nur das Token des Servers.</summary>
    public void SignedIn(JellyfinClient client, string serverName)
    {
        if (client.Credentials is not { } credentials) return;
        ForgetLibrary();
        Vault.Save("anmeldung", new SavedSession(client.BaseUrl, serverName, credentials));
        (Client, ServerName) = (client, serverName);
        Downloads.SessionChanged();
        SessionChanged?.Invoke();
    }

    public async void SignOut()
    {
        var old = Client;
        Vault.Delete("anmeldung");
        DiskCache.Clear();
        ForgetLibrary();
        (Client, ServerName) = (null, "");
        SessionChanged?.Invoke();
        try { await (old?.SignOut() ?? Task.CompletedTask); }
        catch (JellyfinException) { }
    }

    // Abspielen und laden

    public void Play(JellyfinItem item, bool fromBeginning = false)
    {
        item = Resume.Apply(item);
        // Sender haben nur eine Quelle, und Geladenes braucht keine.
        var asks = Settings.SourceChoice != SourceChoice.Never && item.Kind != ItemKind.Channel && !Downloads.IsFinished(item.Id);
        if (asks) FindVersions(item, fromBeginning, isDownload: false, isAlways: Settings.SourceChoice == SourceChoice.Always);
        else PlayRequested?.Invoke(new PlayRequest(item, fromBeginning));
    }

    public void Download(JellyfinItem item)
    {
        if (Settings.DownloadQuality == DownloadQuality.Ask) FindVersions(item, false, isDownload: true, isAlways: false);
        else Downloads.Add(item);
    }

    /// <summary>Holt die Fassungen und fragt nur nach, wenn es etwas zu wählen gibt.</summary>
    private async void FindVersions(JellyfinItem item, bool fromBeginning, bool isDownload, bool isAlways)
    {
        if (Client is not { } client || _isPreparing) return;
        _isPreparing = true;
        var versions = Load();
        // Antwortet der Server sofort und gibt es nur eine Fassung, startet der Film ohne Umweg.
        await Task.WhenAny(versions, Task.Delay(600));
        _isPreparing = false;
        var request = new SourceRequest(item, fromBeginning, isDownload, versions);
        if (versions.IsCompletedSuccessfully && versions.Result.Count < 2 && !isAlways) Choose(versions.Result.FirstOrDefault(), request);
        else SourceRequested?.Invoke(request);

        async Task<IReadOnlyList<JellyfinMediaSource>> Load() => (await client.PlaybackPlan(item.Id)).Versions;
    }

    public void Choose(JellyfinMediaSource? version, SourceRequest request)
    {
        if (request.IsDownload) Downloads.Add(request.Item, version);
        else PlayRequested?.Invoke(new PlayRequest(request.Item, request.FromBeginning, version?.Id));
    }

    public void NotifyLibraryChanged()
    {
        LibraryVersion++;
        LibraryChanged?.Invoke();
    }
}
