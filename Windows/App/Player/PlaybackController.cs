using System.Text.Json;
using Avalonia.Threading;
using PluuuPlayer.Core;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Trackers;

namespace PluuuPlayer.Player;

/// <summary>Was der Player über geladene Titel wissen muss.</summary>
public interface IOfflineLibrary
{
    PlaybackPlan? Plan(JellyfinItem item);
    /// <summary>Stelle, die der Server noch nicht kennt.</summary>
    double? Position(JellyfinItem item);
    void Remember(double position, double duration, JellyfinItem item);
    void MarkSynced(string itemId);
    JellyfinItem? EpisodeAfter(JellyfinItem item);
}

/// <summary>Eine Ton- oder Untertitelspur, wie libmpv sie in der Datei findet.</summary>
public sealed record Track(int Id, string Type, string? Title, string? Lang, string? Codec, string? Profile, int Channels, bool IsSelected, bool IsForced, bool IsHearingImpaired)
{
    private bool IsAtmos => Profile?.Contains("Atmos", StringComparison.OrdinalIgnoreCase) == true;
    private bool IsDtsx => Profile?.Contains("DTS:X", StringComparison.OrdinalIgnoreCase) == true;

    public string FormatName => MediaBadges.AudioName(Codec ?? "", Profile, IsAtmos, IsDtsx);
    public bool IsLossless => LosslessAudio.IsLossless(Codec ?? "", Profile);

    private string LanguageTitle => Formats.Language(Lang) ?? (string.IsNullOrEmpty(Title) ? "Unbekannt" : Title);

    public string DisplayTitle => string.Join(" · ", new[]
    {
        LanguageTitle,
        Type == "audio" ? FormatName : SubtitleCodec,
        Type == "audio" ? MediaBadges.ChannelLayout(Channels) ?? (Channels > 0 ? $"{Channels} Kanäle" : null) : null,
        Type == "audio" && IsLossless ? "Lossless" : null,
        IsForced ? "Erzwungen" : null,
        IsHearingImpaired ? "Für Hörgeschädigte" : null,
        // Der Name aus der Datei hilft, wenn es mehrere Spuren in derselben Sprache gibt.
        !string.IsNullOrEmpty(Title) && Title != LanguageTitle && Title.Length < 60 ? Title : null,
    }.OfType<string>());

    private string? SubtitleCodec => Codec switch
    {
        "subrip" or "srt" => "SRT", "hdmv_pgs_subtitle" => "PGS", "dvd_subtitle" => "DVD", "dvb_subtitle" => "DVB", null => null, _ => Codec.ToUpperInvariant(),
    };
}

/// <summary>Verbindet Jellyfin mit libmpv: startet Titel, meldet den Fortschritt und räumt auf. Läuft auf dem Thread der Oberfläche.</summary>
public sealed class PlaybackController
{
    /// <summary>Alles außer der laufenden Zeit.</summary>
    public event Action? Changed;
    public event Action? TimeChanged;
    public event Action? ProgressSaved;
    /// <summary>Der Player ist zu, es läuft nichts mehr.</summary>
    public event Action? Stopped;
    /// <summary>Start, Pause und Stopp für die Tracker, mit dem Fortschritt in Prozent.</summary>
    public event Action<TrackingEvent, JellyfinItem, double, JellyfinClient>? Tracking;

    public JellyfinItem? Item { get; private set; }
    public PlaybackPlan? Plan { get; private set; }
    /// <summary>Der Weg, über den der Film gerade läuft.</summary>
    public StreamCandidate? Active { get; private set; }
    public TranscodeSelection Selection { get; private set; } = new();
    public string? Failure { get; private set; }
    /// <summary>Kurzer Hinweis über dem Bild, zum Beispiel wenn Spulen nicht geht.</summary>
    public string? Notice { get; private set; }
    public bool IsFinished { get; private set; }
    public Upscaling Upscaling { get; private set; }
    public bool PassesAudioThrough { get; private set; }
    public double Speed { get; private set; } = 1;
    public double Volume { get; private set; } = 100;
    public bool IsMuted { get; private set; }
    public bool IsPaused { get; private set; }
    public bool HasPicture { get; private set; }
    public bool IsSeeking { get; private set; }
    public bool IsBuffering { get; private set; }
    public bool IsSeekable { get; private set; } = true;
    public double Position { get; private set; }
    public IReadOnlyList<Track> AudioTracks { get; private set; } = [];
    public IReadOnlyList<Track> SubtitleTracks { get; private set; } = [];

    /// <summary>Geladene Titel spielt die App ohne Server.</summary>
    public IOfflineLibrary? Offline { get; set; }

    private Mpv? _mpv;
    private PlayerSettings _settings = new();
    private JellyfinClient? _client;
    /// <summary>Zählt jeden Start und Stopp mit. So erkennt ein laufender Start, dass er überholt ist.</summary>
    private int _generation;
    private bool _hasReportedStart;
    private bool _isOpening;
    private int _retries;
    private DateTime _retriedAt;
    private double _engineDuration;
    private double _cacheEnd;
    private DispatcherTimer? _progress;
    private TrackingEvent _lastTracked = TrackingEvent.Stop;
    private TaskCompletionSource<string?>? _loading;
    private string? _outputGamma;
    private string? _outputFormat;
    private int _outputChannels;
    private (int Width, int Height) _videoSize;
    private (int Width, int Height) _screenSize;
    /// <summary>Der Grafikchip kam mit der Hochskalierung nicht hinterher.</summary>
    private bool _isTooSlow;
    private (DateTime Since, double Dropped) _drops;
    private string? _dolbyVision;
    private string? _sourceGamma;

    // Videofläche

    /// <summary>Startet libmpv in der Videofläche des Fensters.</summary>
    public void Attach(nint window)
    {
        _ = Detach();
        var mpv = new Mpv(
        [
            ("wid", window.ToString()), ("config", "no"), ("terminal", "no"), ("osc", "no"), ("osd-level", "0"), ("load-scripts", "no"), ("ytdl", "no"),
            ("input-default-bindings", "no"), ("input-vo-keyboard", "no"), ("input-cursor", "no"), ("input-media-keys", "yes"),
            // gpu-next beherrscht HDR10 und rechnet Dolby Vision um.
            ("vo", "gpu-next"), ("gpu-api", "d3d11"), ("hwdec", "auto-safe"), ("target-colorspace-hint", "auto"),
            ("idle", "yes"), ("keep-open", "yes"), ("force-window", "no"), ("ao", "wasapi"), ("audio-channels", "auto-safe"), ("volume-max", "100"),
            ("cache", "yes"), ("demuxer-max-bytes", "200MiB"), ("demuxer-max-back-bytes", "100MiB"), ("network-timeout", "30"),
            // Ohne Prüfung des Zertifikats könnte jemand im selben Netz das Token mitlesen.
            ("tls-verify", "yes"), ("user-agent", $"PluuuPlayer/{AppInfo.Version}"),
            ("subs-fallback", "no"), ("sub-auto", "no"), ("sub-font", "Segoe UI"), ("sub-bold", "yes"), ("sub-ass-override", "no"),
            ("screenshot-directory", Folders.Cache), ("media-controls", "yes"),
        ]);
        _mpv = mpv;
        // Am Ende eines Films hält libmpv von selbst an. Der nächste Player beginnt trotzdem ohne Pause.
        (IsPaused, IsMuted, IsSeeking, IsBuffering, IsSeekable) = (false, false, false, false, true);
        mpv.PropertyChanged += (name, value) => Dispatcher.UIThread.Post(() => { if (_mpv == mpv) PropertyChanged(name, value); });
        mpv.FileLoaded += () => Dispatcher.UIThread.Post(() => { if (_mpv == mpv) _loading?.TrySetResult(null); });
        mpv.FileEnded += error => Dispatcher.UIThread.Post(() => { if (_mpv == mpv) FileEnded(error); });
        mpv.PlaybackRestarted += () => Dispatcher.UIThread.Post(() =>
        {
            if (_mpv != mpv || _isOpening && _loading is { Task.IsCompleted: false }) return;
            HasPicture = true;
            Changed?.Invoke();
        });
        if (AppInfo.IsVerbose) mpv.Logged += Console.WriteLine;
        // Erst zuhören, dann fragen. Andersherum ginge der erste Stand manchmal verloren.
        foreach (var name in new[] { "time-pos", "duration", "demuxer-cache-time", "volume", "speed", "frame-drop-count" }) mpv.ObserveNumber(name);
        foreach (var name in new[] { "pause", "mute", "seeking", "paused-for-cache", "eof-reached", "seekable" }) mpv.ObserveFlag(name);
        foreach (var name in new[] { "track-list", "video-target-params/gamma", "video-params/gamma", "audio-out-params/format", "audio-out-params/channel-count", "video-params/w", "video-params/h", "osd-width", "osd-height" })
            mpv.ObserveText(name);
    }

    /// <summary>Fertig, sobald libmpv die Videofläche losgelassen hat.</summary>
    public Task Detach()
    {
        var old = _mpv;
        _mpv = null;
        old?.Dispose();
        return old?.Ended ?? Task.CompletedTask;
    }

    // Starten und stoppen

    public async Task Start(JellyfinItem item, string? version, JellyfinClient client, PlayerSettings settings, bool fromBeginning)
    {
        // Die nächste Folge läuft möglichst in derselben Qualität und Sprache weiter.
        var previous = item.SeriesId is not null && item.SeriesId == Item?.SeriesId ? Plan?.Source : null;
        Track(TrackingEvent.Stop);
        FinishReporting();
        var current = ++_generation;
        (_client, Item, _settings, _retries) = (client, item, settings, 0);
        (Position, _engineDuration, HasPicture, IsFinished, Failure, _isTooSlow, _drops) = (0, 0, false, false, null, false, default);
        PassesAudioThrough = settings.PassesAudioThrough;
        Changed?.Invoke();
        var local = version is null ? Offline?.Plan(item) : null;
        // Ohne Verbindung würde die Frage nach dem Genre der Serie nur aufhalten.
        Upscaling = local is null ? await PreferredUpscaling(item, client, settings) : settings.Upscaling;
        if (current != _generation) return;
        var resume = (local is null ? null : Offline?.Position(item)) ?? item.ResumeSeconds;
        await Open(version, previous, new TranscodeSelection(), fromBeginning ? 0 : resume, local);
    }

    /// <summary>Wechselt auf eine andere Fassung des Films und bleibt an derselben Stelle.</summary>
    public Task SelectVersion(string? id) => id == Plan?.Source.Id ? Task.CompletedTask : Open(id, null, new TranscodeSelection(), Position);

    /// <summary>Wechselt Tonspur oder Untertitel, wenn der Server den Film umwandelt.</summary>
    public Task Select(TranscodeSelection selection) => selection == Selection ? Task.CompletedTask : Open(Plan?.Source.Id, null, selection, Position);

    /// <summary>Öffnet den Film und probiert dabei alle Wege der Reihe nach, bis einer läuft.</summary>
    private async Task Open(string? version, JellyfinMediaSource? like, TranscodeSelection selection, double position, PlaybackPlan? local = null)
    {
        if (Item is not { } item || _client is not { } client || _mpv is not { } mpv) return;
        var current = ++_generation;
        FinishReporting();
        _loading?.TrySetCanceled();
        // Schließt man den Film, bevor er läuft, bleibt die gemerkte Stelle auf dem Server so erhalten.
        Position = position;
        (Selection, Failure, Notice, IsFinished, Speed, HasPicture, _isOpening) = (selection, null, null, false, 1, false, true);
        (AudioTracks, SubtitleTracks, _outputFormat, _outputGamma, _dolbyVision) = ([], [], null, null, null);
        Changed?.Invoke();
        try
        {
            var plan = local ?? await client.PlaybackPlan(item.Id, version, like, selection);
            var support = plan.Source.IsLive ? [] : await StreamProbe.Support(plan.Candidates);
            if (current != _generation) return;
            Plan = plan;
            var candidates = plan.Ordered(support);
            // Eine Auswahl für den Server gilt nur in dessen umgewandelter Fassung.
            if (selection != new TranscodeSelection() && candidates.Any(way => way.Method == StreamMethod.Transcode))
                candidates.RemoveAll(way => way.Method != StreamMethod.Transcode);

            string? lastError = null;
            foreach (var candidate in candidates)
            {
                Prepare(mpv, plan, candidate, position);
                _loading = new TaskCompletionSource<string?>();
                mpv.Command("loadfile", candidate.Url, "replace");
                lastError = await _loading.Task;
                if (current != _generation) return;
                if (lastError is not null) continue;
                Active = candidate;
                _isOpening = false;
                AddExternalSubtitles(mpv, plan, client, current);
                StartReporting(plan, candidate.Method, client);
                Track(TrackingEvent.Start);
                Changed?.Invoke();
                return;
            }
            Failure = JellyfinException.NotPlayable(lastError is null ? null : "Keine der Quellen hat geantwortet").Message;
        }
        catch (OperationCanceledException) { return; }
        catch (Exception error)
        {
            if (current != _generation) return;
            Failure = Formats.ErrorText(error);
        }
        _isOpening = false;
        Changed?.Invoke();
    }

    private void Prepare(Mpv mpv, PlaybackPlan plan, StreamCandidate candidate, double position)
    {
        var isLive = plan.Source.IsLive;
        mpv.Command("change-list", "http-header-fields", "clr", "");
        foreach (var (name, value) in candidate.Headers) mpv.Command("change-list", "http-header-fields", "append", $"{name}: {value}");
        mpv.Set("start", position > 5 && !isLive ? position.ToString("0.###", System.Globalization.CultureInfo.InvariantCulture) : "none");
        mpv.Set("force-media-title", Item?.SeriesName is { } series ? $"{series} – {Item.Title}" : Item?.Title ?? "");
        // Beim Fernsehen lässt sich so weit zurückspulen, wie der Zwischenspeicher reicht, etwa zehn Minuten.
        mpv.Set("demuxer-max-back-bytes", isLive ? "600MiB" : "100MiB");
        mpv.Set("force-seekable", isLive);
        mpv.Set("alang", Codes(_settings.AudioLanguage));
        mpv.Set("slang", Codes(_settings.SubtitleLanguage));
        mpv.Set("aid", "auto");
        mpv.Set("sid", "auto");
        mpv.Set("speed", 1);
        mpv.Set("pause", false);
        ApplyAudio(mpv);
        ApplyUpscaling(mpv);

        // Dateien nennen Deutsch mal "de", mal "ger", mal "deu".
        static string Codes(string language) => language switch
        {
            "" => "", "de" => "de,ger,deu", "en" => "en,eng", "fr" => "fr,fre,fra", "es" => "es,spa", "it" => "it,ita", "ja" => "ja,jpn",
            "ko" => "ko,kor", "tr" => "tr,tur", "pl" => "pl,pol", "ru" => "ru,rus", _ => language,
        };
    }

    /// <summary>Lädt Untertitel-Dateien selbst. So geht das Token nur an den eigenen Server und nie an fremde Quellen.</summary>
    private async void AddExternalSubtitles(Mpv mpv, PlaybackPlan plan, JellyfinClient client, int current)
    {
        var number = 0;
        foreach (var subtitle in plan.ExternalSubtitles)
        {
            var file = subtitle.Url.Contains("://") ? await ExternalFiles.Fetch(client, subtitle, number++) : subtitle.Url;
            if (current != _generation) return;
            if (file is null) continue;
            var matches = _settings.SubtitleLanguage.Length > 0 && !SubtitleTracks.Any(track => track.IsSelected)
                && string.Equals(VersionInfo.LanguageCode(subtitle.Language), _settings.SubtitleLanguage, StringComparison.OrdinalIgnoreCase);
            mpv.Command("sub-add", file, matches ? "select" : "auto", subtitle.Title ?? "", subtitle.Language ?? "");
        }
    }

    public void Stop()
    {
        Track(TrackingEvent.Stop);
        _generation++;
        FinishReporting();
        _loading?.TrySetCanceled();
        _mpv?.Command("stop");
        (Item, Plan, Active, Failure, Notice, IsFinished, _isOpening) = (null, null, null, null, null, false, false);
        Stopped?.Invoke();
    }

    private void FileEnded(string? error)
    {
        if (_loading is { Task.IsCompleted: false } loading)
        {
            loading.TrySetResult(error ?? "Leere Datei");
            return;
        }
        if (_isOpening || Item is null) return;
        Interrupted();
    }

    /// <summary>Der Film ist zu Ende oder die Verbindung ist abgerissen.</summary>
    private void Interrupted()
    {
        var isCut = !IsLive && Duration > 0 && Position < Duration - Math.Max(60, Duration * 0.05);
        if (!IsLive && !isCut)
        {
            Track(TrackingEvent.Stop);
            Position = Duration;
            IsFinished = true;
            Changed?.Invoke();
            return;
        }
        if (_retries >= 4)
        {
            Failure = IsLive ? "Der Sender liefert kein Bild mehr. Versuch es später noch einmal." : "Die Verbindung zur Quelle ist abgerissen.";
            Changed?.Invoke();
            return;
        }
        _retriedAt = DateTime.UtcNow;
        var (current, at) = (_generation, IsLive ? 0 : Position);
        DispatcherTimer.RunOnce(() =>
        {
            if (current == _generation) _ = Open(Plan?.Source.Id, null, Selection, at);
        }, TimeSpan.FromSeconds(++_retries));
    }

    public async Task<JellyfinItem?> NextEpisode()
    {
        if (Item is not { } item || _client is not { } client) return null;
        try { return await client.NextEpisode(item); }
        catch (JellyfinException) { return Offline?.EpisodeAfter(item); }
    }

    // Steuerung

    /// <summary>Länge des Films. Kennt der Player sie nicht, gilt die Angabe des Servers.</summary>
    public double Duration => _engineDuration > 0 ? _engineDuration
        : Plan?.Source.RunTimeTicks is { } ticks ? Ticks.Seconds(ticks) : Item?.RuntimeSeconds ?? 0;

    public bool IsBusy => Failure is null && (!HasPicture || IsBuffering || IsSeeking);

    public void TogglePause() => SetPaused(!IsPaused);

    public void SetPaused(bool isPaused)
    {
        // Am Ende stehen geblieben: noch einmal von vorn.
        if (!isPaused && IsFinished) SeekTo(0);
        _mpv?.Set("pause", isPaused);
    }

    public void Skip(double seconds)
    {
        if (!CheckSeekable()) return;
        // Schnelle Sprünge hintereinander zählt libmpv selbst zusammen.
        _mpv?.Command("seek", seconds.ToString(System.Globalization.CultureInfo.InvariantCulture), "relative+exact");
        Position = Math.Clamp(Position + seconds, 0, Duration > 0 && !IsLive ? Duration : double.MaxValue);
        TimeChanged?.Invoke();
    }

    /// <param name="isExact">false: nächstes Schlüsselbild, viel schneller. Für das Ziehen an der Zeitleiste.</param>
    public void SeekTo(double seconds, bool isExact = true)
    {
        if (!CheckSeekable()) return;
        var target = Math.Clamp(seconds, 0, Duration > 0 && !IsLive ? Duration : double.MaxValue);
        IsFinished = false;
        _mpv?.Command("seek", target.ToString("0.###", System.Globalization.CultureInfo.InvariantCulture), isExact ? "absolute+exact" : "absolute+keyframes");
        Position = target;
        TimeChanged?.Invoke();
    }

    private bool CheckSeekable()
    {
        if (IsSeekable || !HasPicture) return true;
        Notice = "Diese Quelle erlaubt kein Spulen. Versuch es im Menü mit einer anderen Version.";
        Changed?.Invoke();
        DispatcherTimer.RunOnce(() =>
        {
            Notice = null;
            Changed?.Invoke();
        }, TimeSpan.FromSeconds(4));
        return false;
    }

    public void SetSpeed(double speed) => _mpv?.Set("speed", Math.Clamp(speed, 0.25, 4));
    public void SetVolume(double volume)
    {
        _mpv?.Set("volume", Math.Clamp(volume, 0, 100));
        if (volume > 0 && IsMuted) _mpv?.Set("mute", false);
    }

    public void ToggleMute() => _mpv?.Set("mute", !IsMuted);
    public void SelectAudio(Track track) => _mpv?.Set("aid", track.Id.ToString());
    public void SelectSubtitle(Track? track) => _mpv?.Set("sid", track?.Id.ToString() ?? "no");
    /// <summary>Hebt die Untertitel über die Leiste, solange sie zu sehen ist.</summary>
    public void LiftSubtitles(bool isLifted) => _mpv?.Set("sub-pos", isLifted ? 84 : 100);
    public void SetFill(bool fills) => _mpv?.Set("panscan", fills ? 1 : 0);

    public void SetUpscaling(Upscaling upscaling)
    {
        (Upscaling, _isTooSlow, _drops) = (upscaling, false, default);
        if (_mpv is { } mpv) ApplyUpscaling(mpv);
        Changed?.Invoke();
    }

    public void SetPassthrough(bool isOn)
    {
        PassesAudioThrough = isOn;
        if (_mpv is { } mpv) ApplyAudio(mpv);
        Changed?.Invoke();
    }

    /// <summary>Untertitel im eingestellten Aussehen. Farben und Lage aus ASS-Dateien bleiben unverändert.</summary>
    public void ApplyLook(PlayerLook look)
    {
        if (_mpv is not { } mpv) return;
        mpv.Set("sub-font-size", 40);
        mpv.Set("sub-scale", look.SubtitleSize);
        mpv.Set("sub-color", $"#{look.SubtitleColor.Hex:X6}");
        mpv.Set("sub-border-style", look.HasSubtitleBox ? "opaque-box" : "outline-and-shadow");
        mpv.Set("sub-back-color", look.HasSubtitleBox ? "#A6000000" : "#80000000");
        mpv.Set("sub-outline-color", look.HasSubtitleBox ? "#A6000000" : "#FF000000");
        mpv.Set("sub-outline-size", look.HasSubtitleBox ? 4 : 2);
        mpv.Set("sub-shadow-offset", look.HasSubtitleBox ? 0 : 1);
        mpv.Set("sub-margin-y", 40);
    }

    private void ApplyAudio(Mpv mpv)
    {
        // Ein Receiver bekommt den Ton unverändert. Kann das Gerät ein Format nicht, decodiert libmpv es selbst.
        mpv.Set("audio-spdif", PassesAudioThrough ? "ac3,eac3,dts-hd,truehd" : "");
        mpv.Set("audio-exclusive", PassesAudioThrough);
    }

    /// <summary>Lohnt sich nur, wenn das Video kleiner ist als die Fläche, auf der es läuft.</summary>
    private bool IsSmallerThanScreen => _videoSize.Height > 0 && _videoSize.Width < _screenSize.Width * 0.95 && _videoSize.Height < _screenSize.Height * 0.95;

    private bool UsesUpscaling => !_isTooSlow && IsSmallerThanScreen && _sourceGamma is not ("pq" or "hlg") && Upscaling switch
    {
        Upscaling.Off => false,
        Upscaling.LowResolution => _videoSize.Height is > 0 and <= 720 && _videoSize.Width <= 1280,
        _ => _videoSize.Height is > 0 and <= 1088 && _videoSize.Width <= 1920,
    };

    private bool? _appliedUpscaling;
    private Upscaling _appliedKind;

    private void ApplyUpscaling(Mpv mpv, bool isForced = true)
    {
        var isOn = UsesUpscaling;
        if (!isForced && _appliedUpscaling == isOn && _appliedKind == Upscaling) return;
        (_appliedUpscaling, _appliedKind) = (isOn, Upscaling);
        var folder = Path.Combine(AppContext.BaseDirectory, "Shader");
        var shaders = isOn && Upscaling == Upscaling.Anime
            ? new[] { "Anime4K_Clamp_Highlights", "Anime4K_Restore_CNN_S", "Anime4K_Upscale_CNN_x2_S" }.Select(name => Path.Combine(folder, name + ".glsl")) : [];
        mpv.Set("glsl-shaders", string.Join(";", shaders));
        // Ohne Hochskalierung zählt Tempo: Auch ein kleiner Grafikchip soll 4K ohne Ruckeln schaffen.
        mpv.Set("scale", isOn ? "ewa_lanczossharp" : "bicubic");
        mpv.Set("cscale", "bilinear");
        mpv.Set("dscale", "bilinear");
        mpv.Set("correct-downscaling", false);
        mpv.Set("linear-downscaling", false);
        mpv.Set("sigmoid-upscaling", isOn);
        mpv.Set("deband", false);
        mpv.Set("hdr-compute-peak", false);
    }

    // Was gerade läuft

    public bool IsTranscoding => Active?.Method == StreamMethod.Transcode;
    public bool IsLive => Item?.Kind == ItemKind.Channel || Plan?.Source.IsLive == true;
    /// <summary>Wie weit das Bild beim Fernsehen hinter der laufenden Sendung liegt.</summary>
    public double BehindLive => IsLive && _cacheEnd > 0 ? Math.Max(_cacheEnd - Position, 0) : 0;
    public void SeekToLive() => _mpv?.Command("seek", Math.Max(_cacheEnd - 3, 0).ToString("0.#", System.Globalization.CultureInfo.InvariantCulture), "absolute+keyframes");

    private Track? ActiveAudio => AudioTracks.FirstOrDefault(track => track.IsSelected);
    private bool IsPassedThrough => _outputFormat?.StartsWith("spdif", StringComparison.Ordinal) == true;

    /// <summary>"Dolby Atmos" beim Durchreichen, sonst zum Beispiel "DTS-HD MA → PCM 7.1".</summary>
    public string? AudioFormat
    {
        get
        {
            if (ActiveAudio is not { Codec: { } codec } track) return null;
            var isSurroundFormat = codec is "truehd" or "eac3" or "ac3" or "dts" or "dca";
            return IsPassedThrough || !isSurroundFormat || _outputChannels == 0 ? track.FormatName
                : $"{track.FormatName} → PCM {MediaBadges.ChannelLayout(_outputChannels) ?? $"{_outputChannels}.0"}";
        }
    }

    /// <summary>Bildformat auf dem Bildschirm. Kann er das Format der Datei nicht zeigen, stehen beide da.</summary>
    public string VideoFormat
    {
        get
        {
            var output = _outputGamma switch { "pq" => "HDR10", "hlg" => "HLG", _ => "SDR" };
            var source = _dolbyVision ?? MediaBadges.DynamicRange(Plan?.Source.VideoStream?.VideoRangeType ?? "").FirstOrDefault()
                ?? _sourceGamma switch { "pq" => "HDR10", "hlg" => "HLG", _ => null };
            return IsTranscoding || source is null || source == output ? output : $"{source} → {output}";
        }
    }

    public string LosslessStatus
    {
        get
        {
            if (IsTranscoding) return "Der Server wandelt diesen Titel um. Der Originalton ist dabei nicht möglich.";
            if (ActiveAudio is not { } track) return "";
            if (IsPassedThrough) return "Der Ton geht unverändert an deinen Receiver, samt Atmos oder DTS:X.";
            return track.IsLossless ? "Lossless ist aktiv: Die Tonspur wird ohne Verlust ausgegeben."
                : "Diese Tonspur liegt schon in der Datei komprimiert vor.";
        }
    }

    public string UpscalingStatus => UsesUpscaling ? $"{_videoSize.Width}×{_videoSize.Height} wird auf {_screenSize.Width}×{_screenSize.Height} hochgerechnet."
        : _isTooSlow && Upscaling != Upscaling.Off ? "Abgeschaltet, weil der PC nicht hinterherkam."
        : "Nicht aktiv. HDR und Dolby Vision bleiben immer unverändert, ebenso Videos, die schon groß genug sind.";

    public string SourceTitle => Active?.Method switch
    {
        StreamMethod.Remote => "Original, direkt", StreamMethod.Server => "Original vom Server", StreamMethod.Transcode => "Vom Server umgewandelt",
        StreamMethod.Local => "Auf diesem PC", _ => "–",
    };

    /// <summary>Kurze Angaben für den Player, zum Beispiel ["Dolby Vision", "Dolby Atmos"].</summary>
    public IReadOnlyList<string> FormatLabels => HasPicture ? [VideoFormat, .. AudioFormat is { } audio ? new[] { audio } : []] : [];

    // Meldungen von libmpv

    private void PropertyChanged(string name, object? value)
    {
        switch (name)
        {
            case "time-pos":
                if (value is not double time || IsSeeking || _isOpening) return;
                Position = time;
                // Läuft es wieder eine Weile, darf die nächste Störung von vorn zählen.
                if (_retries > 0 && DateTime.UtcNow - _retriedAt > TimeSpan.FromMinutes(1)) _retries = 0;
                TimeChanged?.Invoke();
                return;
            case "duration": _engineDuration = value as double? ?? 0; break;
            case "frame-drop-count": WatchDrops(value as double? ?? 0); return;
            case "demuxer-cache-time": _cacheEnd = value as double? ?? 0; return;
            case "volume": Volume = value as double? ?? Volume; break;
            case "speed": Speed = value as double? ?? 1; break;
            case "mute": IsMuted = value is true; break;
            case "seeking": IsSeeking = value is true; break;
            case "paused-for-cache": IsBuffering = value is true; break;
            case "seekable": if (value is bool isSeekable) IsSeekable = isSeekable; break;
            case "pause":
                var wasPaused = IsPaused;
                IsPaused = value is true;
                if (wasPaused != IsPaused && !_isOpening && !IsFinished && Active is not null) Track(IsPaused ? TrackingEvent.Pause : TrackingEvent.Start);
                break;
            case "eof-reached": if (value is true && !_isOpening && Item is not null) Interrupted(); return;
            case "track-list": ReadTracks(value as string); break;
            case "video-target-params/gamma":
                _outputGamma = value as string;
                UpscalingMayChange();
                break;
            case "video-params/gamma":
                _sourceGamma = value as string;
                UpscalingMayChange();
                break;
            case "osd-width" or "osd-height":
                var edge = int.TryParse(value as string, out var length) ? length : 0;
                _screenSize = name == "osd-width" ? (edge, _screenSize.Height) : (_screenSize.Width, edge);
                UpscalingMayChange();
                break;
            case "video-params/w" or "video-params/h":
                var size = int.TryParse(value as string, out var number) ? number : 0;
                _videoSize = name.EndsWith('w') ? (size, _videoSize.Height) : (_videoSize.Width, size);
                UpscalingMayChange();
                break;
            case "audio-out-params/format": _outputFormat = value as string; break;
            case "audio-out-params/channel-count": _outputChannels = int.TryParse(value as string, out var channels) ? channels : 0; break;
        }
        Changed?.Invoke();
    }

    /// <summary>Fallen beim Hochrechnen dauernd Bilder aus, ist ein flüssiges Bild wichtiger als ein scharfes.</summary>
    private void WatchDrops(double dropped)
    {
        if (!UsesUpscaling || !HasPicture || IsSeeking) return;
        var now = DateTime.UtcNow;
        if (dropped < _drops.Dropped || now - _drops.Since > TimeSpan.FromSeconds(5))
        {
            _drops = (now, dropped);
            return;
        }
        if (dropped - _drops.Dropped < 15) return;
        _isTooSlow = true;
        UpscalingMayChange();
        Changed?.Invoke();
    }

    private void UpscalingMayChange()
    {
        if (_mpv is { } mpv) ApplyUpscaling(mpv, isForced: false);
    }

    private void ReadTracks(string? json)
    {
        if (string.IsNullOrEmpty(json)) return;
        List<Track> tracks = [];
        using var document = JsonDocument.Parse(json);
        foreach (var entry in document.RootElement.EnumerateArray())
        {
            string? Text(string name) => entry.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;
            bool Flag(string name) => entry.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.True;
            int Number(string name) => entry.TryGetProperty(name, out var value) && value.TryGetInt32(out var number) ? number : 0;
            if (Text("type") == "video" && Flag("selected") && Number("dolby-vision-profile") > 0) _dolbyVision = "Dolby Vision";
            tracks.Add(new Track(
                Number("id"), Text("type") ?? "", Text("title"), Text("lang"), Text("codec"), Text("codec-profile"), Number("demux-channel-count"),
                Flag("selected"), Flag("forced"), Flag("hearing-impaired")));
        }
        AudioTracks = tracks.Where(track => track.Type == "audio").ToList();
        SubtitleTracks = tracks.Where(track => track.Type == "sub").ToList();
    }

    // Fortschritt melden

    private static async Task<Upscaling> PreferredUpscaling(JellyfinItem item, JellyfinClient client, PlayerSettings settings)
    {
        if (!settings.DetectsAnime || settings.Upscaling == Upscaling.Off) return settings.Upscaling;
        var isAnime = item.IsAnime;
        // Folgen tragen ihr Genre meist nur an der Serie.
        if (!isAnime && item is { Kind: ItemKind.Episode, SeriesId: { } seriesId })
        {
            try { isAnime = (await client.Item(seriesId)).IsAnime; }
            catch (JellyfinException) { }
        }
        return isAnime ? Upscaling.Anime : settings.Upscaling;
    }

    /// <summary>Meldet nur echte Wechsel. Spulen, Nachladen und ein Wechsel der Version zählen nicht.</summary>
    private void Track(TrackingEvent next)
    {
        if (next == _lastTracked || Item is not { } item || _client is not { } client || item.Kind == ItemKind.Channel) return;
        _lastTracked = next;
        Tracking?.Invoke(next, item, Duration > 0 ? Position / Duration * 100 : 0, client);
    }

    private void StartReporting(PlaybackPlan plan, StreamMethod method, JellyfinClient client)
    {
        _hasReportedStart = true;
        Send(client.ReportStart(plan, method, Position));
        _progress = new DispatcherTimer(TimeSpan.FromSeconds(10), DispatcherPriority.Background,
            (_, _) => Send(client.ReportProgress(plan, method, Position, IsPaused)));
        _progress.Start();

        // Ohne Verbindung läuft der Film trotzdem weiter.
        static async void Send(Task report)
        {
            try { await report; }
            catch (JellyfinException) { }
        }
    }

    /// <summary>Fertig, sobald der Server die letzte Stelle kennt.</summary>
    public Task Reported { get; private set; } = Task.CompletedTask;

    /// <summary>Meldet dem Server die letzte Position.</summary>
    private void FinishReporting()
    {
        _progress?.Stop();
        _progress = null;
        if (!_hasReportedStart || Plan is not { } plan || _client is not { } client || Active is not { } active) return;
        _hasReportedStart = false;
        var position = IsFinished ? Duration : Position;
        if (active.Method == StreamMethod.Local && Item is { } item) Offline?.Remember(position, Duration, item);
        Reported = Send();

        async Task Send()
        {
            try
            {
                await client.ReportStop(plan, active.Method, position);
                if (active.Method == StreamMethod.Local) Offline?.MarkSynced(plan.ItemId);
            }
            catch (JellyfinException) { }
            if (!plan.Source.IsLive) ProgressSaved?.Invoke();
        }
    }
}

/// <summary>Holt Untertitel-Dateien in einen Zwischenspeicher.</summary>
internal static class ExternalFiles
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(30) };
    private static readonly string Folder = Folders.Create(Path.Combine(Folders.Cache, "Untertitel"));

    public static async Task<string?> Fetch(JellyfinClient client, ExternalSubtitle subtitle, int number)
    {
        if (await Load(client, subtitle.Url) is not { } data) return null;
        var file = Path.Combine(Folder, $"{number}.{Extension(subtitle.Format)}");
        try { await File.WriteAllBytesAsync(file, data); }
        catch (IOException) { return null; }
        return file;
    }

    /// <summary>Das Token bekommt nur der eigene Server.</summary>
    public static async Task<byte[]?> Load(JellyfinClient client, string url)
    {
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            if (client.Owns(request.RequestUri!)) request.Headers.TryAddWithoutValidation("Authorization", client.AuthorizationHeader);
            using var response = await Http.SendAsync(request);
            return response.IsSuccessStatusCode ? await response.Content.ReadAsByteArrayAsync() : null;
        }
        catch (Exception error) when (error is HttpRequestException or OperationCanceledException or UriFormatException) { return null; }
    }

    /// <summary>Der Server nennt das Format. Nur bekannte Endungen, denn daraus wird ein Dateiname.</summary>
    public static string Extension(string? format) => format switch
    {
        "ass" or "ssa" or "vtt" or "sub" or "sup" => format, "webvtt" => "vtt", "pgssub" => "sup", _ => "srt",
    };
}
