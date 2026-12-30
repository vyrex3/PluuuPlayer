using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Input;
using Avalonia.Input.Platform;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Views;

/// <summary>Andere Geräte steuern und gemeinsam schauen.</summary>
public sealed class TogetherPage(JellyfinClient client) : Page(client)
{
    private readonly Decorator _devices = new();
    private readonly Decorator _party = new();
    private readonly DispatcherTimer _look = new() { Interval = TimeSpan.FromSeconds(4) };
    private readonly TextBox _field = new()
    {
        FontSize = 22, FontWeight = FontWeight.Black, MinHeight = 52, Width = 200, MaxLength = 9, VerticalContentAlignment = VerticalAlignment.Center, CornerRadius = new CornerRadius(14), Padding = new Thickness(14, 8), PlaceholderText = "Code",
    };
    private string _shownDevices = "";

    public override string Title => "Verbinden";

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        App.Connect.Changed += ShowDevices;
        App.Party.Changed += ShowParty;
        _look.Tick += LookAgain;
        _field.KeyDown += FieldKey;
        _look.Start();
        _ = App.Connect.Look();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        App.Connect.Changed -= ShowDevices;
        App.Party.Changed -= ShowParty;
        _look.Tick -= LookAgain;
        _field.KeyDown -= FieldKey;
        _look.Stop();
    }

    private void LookAgain(object? sender, EventArgs e)
    {
        if (IsEffectivelyVisible && App.Connect.Target is null) _ = App.Connect.Look();
    }

    private void FieldKey(object? sender, KeyEventArgs e)
    {
        if (e.Key != Key.Enter) return;
        e.Handled = true;
        Join();
    }

    private void Join() => _ = App.Party.Join(Client, _field.Text ?? "");

    protected override Control Build()
    {
        foreach (var part in new Control[] { _devices, _party }) (part.Parent as Panel)?.Children.Remove(part);
        _shownDevices = "";
        var page = Ui.Scroll(Ui.Column(30, _party, _devices).Margin(Metrics.Edge, 8, Metrics.Edge, 40).Within(900));
        ShowParty();
        ShowDevices();
        return page;
    }

    private void ShowParty()
    {
        if (!IsShown) return;
        (_field.Parent as Panel)?.Children.Remove(_field);
        _field.Named("Code der Watch Party", showsTip: false);
        var party = App.Party;
        Control content = party.Phase switch
        {
            PartyPhase.Joining => Ui.Row(14, new BusyRing(28), Ui.Text("Einen Moment …", 16, FontWeight.Bold)),
            PartyPhase.Active => new PartyCard(Client),
            _ => Ui.Column(16,
                Ui.Text("Schaut zusammen, jeder auf seinem Gerät. Pause und Spulen gelten für alle. Alle müssen am selben Jellyfin-Server angemeldet sein.", 15),
                Ui.Flow(12, new ThemedButton("Watch Party eröffnen", true, () => _ = party.Start(Client), Symbols.People)),
                Ui.Text("Oder tritt mit einem Code bei:", 15, FontWeight.Bold),
                Ui.Flow(12, _field, new ThemedButton("Beitreten", false, Join, Symbols.Check)),
                party.Failure is { } failure ? Form.Message(Symbols.Warning, failure) : null),
        };
        _party.Child = Ui.Column(14, new SectionTitle("Watch Party"), new ThemedPanel(content));
    }

    private void ShowDevices()
    {
        if (!IsShown) return;
        var connect = App.Connect;
        var state = $"{connect.Failure}{connect.Target?.Id}{connect.Devices is null}{string.Join('|', (connect.Devices ?? []).Select(device => $"{device.Id}{device.Name}{device.NowPlayingItem?.Id}{device.IsPaused}"))}";
        if (state == _shownDevices) return;
        _shownDevices = state;
        IEnumerable<Control> rows = connect.Devices is not { } devices ? [new BusyRing()]
            : devices.Count == 0 ? [new ThemedPanel(Ui.Text("Gerade ist kein anderes Gerät da. Öffne Pluuu Player auf dem Handy, Fernseher oder einem anderen PC und melde dich dort mit demselben Benutzer an.", 15))]
            : devices.Select(device => (Control)new DeviceRow(Client, device, device.Id == connect.Target?.Id, () =>
            {
                connect.Choose(device);
                Open(new RemotePage(Client));
            }));
        _devices.Child = Ui.Column(14,
        [
            new SectionTitle("Andere Geräte steuern"),
            Ui.Text("Such dir hier einen Film aus, und er läuft auf dem Fernseher. Pause, Spulen und Lautstärke steuerst du von diesem Gerät.", 14.5, opacity: 0.85),
            .. rows,
            connect.Failure is { } failure ? Form.Message(Symbols.Warning, failure) : null,
        ]);
    }
}

/// <summary>Code, Teilnehmer und Knöpfe der laufenden Watch Party.</summary>
internal sealed class PartyCard(JellyfinClient client) : View
{
    protected override Control Build()
    {
        var party = AppModel.Shared.Party;
        var code = party.Code ?? "";
        var copy = new ThemedButton("Code kopieren", symbol: Symbols.Copy);
        copy.Click += async (_, _) =>
        {
            if (TopLevel.GetTopLevel(this)?.Clipboard is { } clipboard) await clipboard.SetTextAsync(code);
            copy.Content = Ui.Label(Symbols.Check, "Kopiert", 15, FontWeight.ExtraBold);
        };
        _ = client;
        return Ui.Column(16,
            Ui.Text("Dein Code", 14, FontWeight.Bold, 0.8),
            new SelectableTextBlock { Text = code, FontSize = 46, FontWeight = FontWeight.Black, LetterSpacing = 8 }.Named($"Code {string.Join(' ', code.ToCharArray())}", showsTip: false),
            Ui.Flow(8, party.Members.Select(name => new Sticker(name))),
            Ui.Text(party.CanReturn ? "Die anderen schauen gerade." : "Such dir jetzt einen Film oder eine Folge aus. Sobald du auf Abspielen drückst, startet sie bei allen.", 15),
            Ui.Flow(12, party.CanReturn ? new ThemedButton("Wieder einsteigen", true, party.Return, Symbols.Play) : null, copy,
                new ThemedButton("Party verlassen", false, () => _ = party.Leave(), Symbols.Logout)),
            party.Failure is { } failure ? Form.Message(Symbols.Warning, failure) : null);
    }
}

internal sealed class DeviceRow(JellyfinClient client, RemoteDevice device, bool isChosen, Action choose) : View
{
    internal static string Symbol(RemoteDevice device)
    {
        var name = $"{device.Name} {device.Client}".ToLowerInvariant();
        return new[] { "tv", "fernseh", "firetv", "shield", "wohnzimmer", "chromecast" }.Any(name.Contains) ? Symbols.Television
            : new[] { "phone", "handy", "pixel", "galaxy", "ipad", "ios", "android" }.Any(name.Contains) ? Symbols.Phone : Symbols.Monitor;
    }

    protected override Control Build()
    {
        var playing = device.NowPlayingItem;
        var line = playing is null ? device.Client : $"{(device.IsPaused ? "Pausiert" : "Läuft")}: {(playing.SeriesName is { } series ? $"{series} – " : "")}{playing.Title}";
        var url = playing is null ? null : client.ImageUrl(playing, ImageShape.Poster, 160);
        var box = new Border
        {
            Background = Colors.Surface.Brush, Padding = new Thickness(16, 12),
            Child = Ui.Columns("Auto,*,Auto,Auto", 16, Ui.Icon(Symbol(device), 34),
                Ui.Column(2, Ui.Text(device.Name, 17, FontWeight.Black, lines: 1), Ui.Text(line, 13.5, FontWeight.SemiBold, 0.8, lines: 1)).Align(vertical: VerticalAlignment.Center),
                url is null ? null : new Border { Width = 40, Height = 58, CornerRadius = new CornerRadius(6), ClipToBounds = true, Child = new RemoteImage(url, 120) },
                isChosen ? Ui.Icon(Symbols.CheckCircle, 24) : Ui.Icon(Symbols.ChevronRight, 24)),
        };
        TextElement.SetForeground(box, Colors.Surface.Text.Brush());
        return new SquishButton(new ThemedFrame(box), choose, 1.01) { HorizontalContentAlignment = HorizontalAlignment.Stretch }.Named($"{device.Name} steuern", showsTip: false);
    }
}

/// <summary>Fernbedienung für ein anderes Gerät.</summary>
public sealed class RemotePage(JellyfinClient client) : Page(client)
{
    private readonly DispatcherTimer _clock = new() { Interval = TimeSpan.FromMilliseconds(500) };
    private readonly Slider _time = new() { Minimum = 0, Maximum = 1, Focusable = true };
    private readonly Slider _volume = new() { Minimum = 0, Maximum = 100, Width = 200 };
    private readonly TextBlock _start = Ui.Text("", 14, FontWeight.Bold), _end = Ui.Text("", 14, FontWeight.Bold);
    private string _shown = "";
    private bool _isSetting;
    private DateTime _touched, _touchedVolume;
    /// <summary>Die Auswahl bleibt stehen, auch wenn sich oben der Film ändert. Sonst verlöre das Suchfeld beim Tippen den Text.</summary>
    private readonly Decorator _top = new(), _details = new(), _bottom = new(), _labels = new();
    private readonly RemoteSettings _settings = new();
    private readonly TextBlock _chapter = Ui.Text("", 15, FontWeight.Bold, 0.8, lines: 1);
    private string _shownLabels = "";
    private RemotePicker? _picker;

    public override string Title => App.Connect.Target?.Name ?? "Fernbedienung";

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        App.Connect.Changed += Update;
        _clock.Tick += Tick;
        _time.ValueChanged += TimeMoved;
        _volume.ValueChanged += VolumeMoved;
        _clock.Start();
        App.Connect.WantsReport = true;
        Update();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        App.Connect.Changed -= Update;
        _clock.Tick -= Tick;
        _time.ValueChanged -= TimeMoved;
        _volume.ValueChanged -= VolumeMoved;
        _clock.Stop();
        App.Connect.WantsReport = false;
    }

    private void TimeMoved(object? sender, Avalonia.Controls.Primitives.RangeBaseValueChangedEventArgs e)
    {
        if (!_isSetting) _touched = DateTime.UtcNow;
    }

    private void VolumeMoved(object? sender, Avalonia.Controls.Primitives.RangeBaseValueChangedEventArgs e)
    {
        if (!_isSetting) _touchedVolume = DateTime.UtcNow;
    }

    private void Tick(object? sender, EventArgs e)
    {
        var now = DateTime.UtcNow;
        // Erst wenn der Regler einen Moment ruht, geht der Befehl hinaus. Sonst wären es beim Ziehen Dutzende.
        if (_touched != default && now - _touched > TimeSpan.FromMilliseconds(400))
        {
            _touched = default;
            App.Connect.Seek(_time.Value);
        }
        if (_touchedVolume != default && now - _touchedVolume > TimeSpan.FromMilliseconds(300))
        {
            _touchedVolume = default;
            var volume = (int)_volume.Value;
            App.Connect.Do((client, device) => client.Command(device, "SetVolume", ("Volume", $"{volume}")));
        }
        ShowTime();
        (_details.Child as RemoteDetails)?.Update();
    }

    private void ShowTime()
    {
        if (App.Connect.Target is not { } target) return;
        _isSetting = true;
        var length = target.NowPlayingItem?.RuntimeSeconds ?? 0;
        _time.Maximum = Math.Max(length, 1);
        if (_touched == default) _time.Value = App.Connect.Position;
        if (_touchedVolume == default && target.PlayState?.VolumeLevel is { } volume) _volume.Value = volume;
        (_start.Text, _end.Text) = (Formats.PlaybackTime(_time.Value), length > 0 ? Formats.PlaybackTime(length) : "");
        ShowState(target);
        _isSetting = false;
    }

    /// <summary>Kapitel, Format und alles zum Umstellen. Baut nur neu, was sich geändert hat.</summary>
    private void ShowState(RemoteDevice target)
    {
        _settings.IsVisible = target.NowPlayingItem is not null;
        if (target.NowPlayingItem is null) return;
        var details = _details.Child as RemoteDetails;
        var state = new RemoteState(target, details?.Details, App.Connect.Report, Formats.Language);
        _settings.Update(target, state);
        var parts = details?.Parts ?? [];
        var current = Chapters.Current(parts, _time.Value);
        (_chapter.Text, _chapter.IsVisible) = (current < 0 ? "" : $"{parts[current].Title} · {current + 1} von {parts.Count}", current >= 0);
        var labels = string.Join("|", state.Labels);
        if (labels == _shownLabels) return;
        _shownLabels = labels;
        _labels.Child = labels.Length == 0 ? null : Ui.Flow(8, state.Labels.Select(label => new Sticker(label)));
    }

    private void Update()
    {
        var target = App.Connect.Target;
        var state = $"{target?.Id}{target?.NowPlayingItem?.Id}{target?.IsPaused}{target?.PlayState?.IsMuted}{App.Connect.Failure}";
        if (state != _shown)
        {
            // Nur mit oder ohne Gerät sieht die ganze Seite anders aus.
            if (target is null || _shown.Length == 0) Refresh();
            else ShowDevice(target);
        }
        if (target is not null) ShowDetails(target);
        ShowTime();
    }

    /// <summary>Je nachdem, was dort läuft: Kapitel, Figuren und Sprache, oder die Senderliste.</summary>
    private void ShowDetails(RemoteDevice target)
    {
        if (target.NowPlayingItem is not { } item)
        {
            _details.Child = null;
            _picker?.Suggest([]);
        }
        else if (item.Kind == ItemKind.Channel)
        {
            if (_details.Child is RemoteChannels channels) channels.Update();
            else
            {
                _picker?.Suggest([]);
                _details.Child = new RemoteChannels(Client);
            }
        }
        else if (_details.Child is RemoteDetails details && details.ItemId == item.Id) details.Update();
        else _details.Child = new RemoteDetails(Client, item, found => { if (App.Connect.Target?.NowPlayingItem?.Id == item.Id) _picker?.Suggest(found); });
    }

    protected override Control Build()
    {
        if (App.Connect.Target is not { } target)
        {
            _shown = "";
            return new MascotMessage("Nicht mehr verbunden", "Das Gerät ist gerade nicht erreichbar.", new ThemedButton("Geräte zeigen", true, () => Shell.Of(this)?.Open(Area.Together)));
        }
        _picker ??= new RemotePicker(Client);
        foreach (var part in new Control[] { _top, _settings, _details, _bottom, _picker }) (part.Parent as Panel)?.Children.Remove(part);
        ShowDevice(target);
        ShowDetails(target);
        return Ui.Scroll(Ui.Column(22, _top.Within(980).Margin(Metrics.Edge, 8, Metrics.Edge, 0), _settings.Within(980).Margin(Metrics.Edge, 0, Metrics.Edge, 0), _details, _picker, _bottom.Within(980).Margin(Metrics.Edge, 0, Metrics.Edge, 40)));
    }

    private void ShowDevice(RemoteDevice target)
    {
        foreach (Control part in new Control[] { _time, _volume, _start, _end, _chapter, _labels }) (part.Parent as Panel)?.Children.Remove(part);
        var connect = App.Connect;
        _shown = $"{target.Id}{target.NowPlayingItem?.Id}{target.IsPaused}{target.PlayState?.IsMuted}{connect.Failure}";
        Control Tool(string symbol, string name, Action action, bool isBig = false) => new ThemedButton(Ui.Icon(symbol, isBig ? 34 : 24), isBig, action) { MinWidth = isBig ? 84 : 58, MinHeight = isBig ? 64 : 52 }.Named(name);
        void Steer(string command) => connect.Do((client, device) => client.Steer(device, command));
        void General(string command) => connect.Do((client, device) => client.Command(device, command));

        Control now;
        if (target.NowPlayingItem is { } item)
        {
            var picture = new Border { Width = 190, Height = item.Kind == ItemKind.Channel ? 130 : 285, CornerRadius = new CornerRadius(14), ClipToBounds = true, VerticalAlignment = VerticalAlignment.Top, Child = new RemoteImage(Client.ImageUrl(item, ImageShape.Poster, 400), 400, fits: item.Kind == ItemKind.Channel) };
            var isLive = item.Kind == ItemKind.Channel;
            var controls = Ui.Column(16,
                Ui.Column(2, Ui.Text(item.SeriesName is { } series ? series : item.Title, 26, FontWeight.Black, lines: 2),
                    item.SeriesName is null ? null : Ui.Text(string.Join(" · ", new[] { item.EpisodeLabel, item.Title }.OfType<string>()), 15, FontWeight.Bold, 0.8, lines: 1), _chapter),
                _labels,
                isLive ? null : Ui.Column(0, _time.Named("Stelle", showsTip: false), Ui.Columns("*,Auto", 0, _start.Align(HorizontalAlignment.Left), _end)),
                Ui.Flow(12, isLive ? null : Tool(Symbols.Back10, "10 Sekunden zurück", () => connect.Seek(Math.Max(connect.Position - 10, 0))),
                    Tool(target.IsPaused ? Symbols.Play : Symbols.Pause, target.IsPaused ? "Weiter" : "Pause", () => Steer("PlayPause"), isBig: true),
                    isLive ? null : Tool(Symbols.Forward30, "30 Sekunden vor", () => connect.Seek(connect.Position + 30)),
                    item.Kind == ItemKind.Episode ? Tool(Symbols.Next, "Nächste Folge", () => Steer("NextTrack")) : null,
                    isLive && target.Can("ChannelDown") ? Tool(Symbols.ChevronUp, "Voriger Sender", () => General("ChannelDown")) : null,
                    isLive && target.Can("ChannelUp") ? Tool(Symbols.ChevronDown, "Nächster Sender", () => General("ChannelUp")) : null,
                    Tool(Symbols.Close, "Beenden", () => Steer("Stop"))),
                target.Can("SetVolume") ? Ui.Row(12, Tool(target.PlayState?.IsMuted == true ? Symbols.Muted : Symbols.Volume, "Stumm", () => General("ToggleMute")), _volume.Named("Lautstärke", showsTip: false)) : null,
                isLive ? null : Ui.Flow(12, new ThemedButton("Andere Quelle", false, () => { if (connect.Target is { } device) App.ChangeSource(device); }, Symbols.List), new ThemedButton("Hier weiterschauen", false, () => Fetch(item), Symbols.Monitor)));
            now = new ThemedPanel(Bounds.Width is > 0 and < 720 ? Ui.Column(18, picture, controls) : Ui.Columns("Auto,*", 26, picture, controls));
        }
        else now = new ThemedPanel(Ui.Column(8, Ui.Text("Auf diesem Gerät läuft gerade nichts.", 17, FontWeight.Bold),
            Ui.Text($"Wähl unten einen Film oder eine Serie aus. Ein Klick, und es läuft auf „{target.Name}“.", 15),
            Ui.Text("Sobald etwas läuft, stehen hier Kapitel, Sprache, Untertitel, Tonausgabe, Bildformat, Charaktere und Bewertung.", 14, FontWeight.Normal, 0.8)));

        // Nur Fernseher kennen Tasten wie auf einer Fernbedienung.
        var pad = !target.Can("MoveUp") ? null : new ThemedPanel(Ui.Column(8,
            Tool(Symbols.ChevronUp, "Hoch", () => General("MoveUp")).Center(),
            Ui.Row(8, Tool(Symbols.ChevronLeft, "Links", () => General("MoveLeft")), Tool(Symbols.Check, "OK", () => General("Select"), isBig: true), Tool(Symbols.ChevronRight, "Rechts", () => General("MoveRight"))).Center(),
            Tool(Symbols.ChevronDown, "Runter", () => General("MoveDown")).Center(),
            Ui.Row(8, Tool(Symbols.Back, "Zurück", () => General("Back")), Tool(Symbols.Home, "Startseite", () => General("GoHome"))).Center()));
        _top.Child = Ui.Column(14, now, connect.Failure is { } failure ? Form.Message(Symbols.Warning, failure) : null);
        _bottom.Child = Ui.Column(22, pad, Ui.Flow(12, new ThemedButton("Trennen", false, () =>
            {
                connect.Release();
                Shell.Of(this)?.GoBack();
            }, Symbols.Logout)));
    }

    /// <summary>Holt den Film vom anderen Gerät hierher, an derselben Stelle.</summary>
    private void Fetch(JellyfinItem item)
    {
        var (position, version) = (App.Connect.Position, App.Connect.Target?.PlayState?.MediaSourceId);
        App.Connect.Do((client, device) => client.Steer(device, "Stop"));
        App.Connect.Release();
        App.PlayHere(item, position, version);
    }
}

/// <summary>Filme und Serien zum sofortigen Abspielen auf dem anderen Gerät: Suche, Angefangenes und Neues.</summary>
internal sealed class RemotePicker : StackPanel
{
    private readonly JellyfinClient _client;
    private readonly Decorator _results = new();
    private readonly TextBlock _state = Ui.Text("", 14.5, FontWeight.Bold);
    private readonly TextBox _field = new()
    {
        PlaceholderText = "Film oder Serie suchen", FontSize = 17, MinHeight = 48, VerticalContentAlignment = VerticalAlignment.Center, CornerRadius = new CornerRadius(14), Padding = new Thickness(14, 8),
    };
    private List<(string Title, List<JellyfinItem> Items, bool IsWide)>? _rows;
    private List<JellyfinItem> _similar = [];
    private int _run;

    private static ConnectCenter Connect => AppModel.Shared.Connect;

    public RemotePicker(JellyfinClient client)
    {
        _client = client;
        Spacing = 14;
        _state.IsVisible = false;
        _field.Named("Film oder Serie suchen", showsTip: false);
        _field.TextChanged += (_, _) => Search();
        Children.AddRange([new SectionTitle("Etwas abspielen").Margin(Metrics.Edge, 0, Metrics.Edge, 0), _field.Within(620).Margin(Metrics.Edge, 0, Metrics.Edge, 0), _state.Margin(Metrics.Edge, 0, Metrics.Edge, 0), _results]);
        Load();
    }

    private async void Load()
    {
        _results.Child = new BusyRing().Margin(0, 20, 0, 20);
        // Fällt eine Reihe aus, stehen die anderen trotzdem da.
        async Task<List<JellyfinItem>> Try(Task<List<JellyfinItem>> request) { try { return await request; } catch (Exception error) when (error is JellyfinException or OperationCanceledException) { return []; } }
        var (resume, next, movies, series) = (Try(_client.ResumeItems(limit: 12)), Try(_client.NextUp(12)), Try(_client.Titles(new TitleQuery(["Movie"], Sort: TitleSort.Newest), limit: 20)),
            Try(_client.Titles(new TitleQuery(["Series"], Sort: TitleSort.Newest), limit: 20)));
        _rows = [("Weiterschauen", await resume, true), ("Nächste Folgen", await next, true), ("Neue Filme", await movies, false), ("Neue Serien", await series, false)];
        if (string.IsNullOrWhiteSpace(_field.Text)) ShowRows();
        // Trakt und die anderen Dienste brauchen länger. Ihre Reihe kommt dazu, sobald sie da ist.
        await AppModel.Shared.Resume.Open(_client);
        if (string.IsNullOrWhiteSpace(_field.Text)) ShowRows();
    }

    /// <summary>Vorschläge, die zum laufenden Film passen.</summary>
    public void Suggest(List<JellyfinItem> similar)
    {
        if (_similar.Select(item => item.Id).SequenceEqual(similar.Select(item => item.Id))) return;
        _similar = similar;
        if (string.IsNullOrWhiteSpace(_field.Text) && _rows is not null) ShowRows();
    }

    private string _shownRows = "";

    private void ShowRows()
    {
        List<(string Title, List<JellyfinItem> Items, bool IsWide)> rows = [("Das könnte dir auch gefallen", _similar, false)];
        if (AppModel.Shared.Resume.Shelf is { } shelf) rows.Add((shelf.Name, shelf.Items, true));
        rows.AddRange(_rows ?? []);
        // Unverändert bleibt alles stehen, sonst spränge die Seite beim Lesen.
        var state = string.Join("|", rows.Select(row => row.Title + string.Join(",", row.Items.Select(item => item.Id))));
        if (_shownRows == state && _results.Child is StackPanel) return;
        _shownRows = state;
        _results.Child = Ui.Column(18, rows.Where(row => row.Items.Count > 0).Select(row => (Control)new ItemRow(_client, _ => row.Title, row.Items, row.IsWide ? ImageShape.Landscape : ImageShape.Poster, Play)));
    }

    private async void Search()
    {
        var run = ++_run;
        var term = (_field.Text ?? "").Trim();
        if (term.Length == 0)
        {
            ShowRows();
            return;
        }
        // Erst wenn man kurz innehält, fragt die App. Sonst wäre es bei jedem Buchstaben eine Anfrage.
        await Task.Delay(300);
        if (run != _run) return;
        List<JellyfinItem> found;
        try { found = (await _client.Items(types: ["Movie", "Series"], searchTerm: term, limit: 24)).Items; }
        catch (Exception error) when (error is JellyfinException or OperationCanceledException)
        {
            if (run == _run) _results.Child = Form.Message(Symbols.Warning, Formats.ErrorText(error)).Margin(Metrics.Edge, 0, Metrics.Edge, 0);
            return;
        }
        if (run != _run) return;
        _results.Child = found.Count == 0 ? Ui.Text($"Zu „{term}“ gibt es auf dem Server nichts.", 15).Margin(Metrics.Edge, 0, Metrics.Edge, 0) : new ItemRow(_client, _ => "Treffer", found, chosen: Play);
    }

    private void Play(JellyfinItem item)
    {
        if (Connect.Target is not { } target) return;
        // Bei einer Serie die nächste offene Folge
        _ = Connect.Pick(async () => (item.Kind == ItemKind.Series ? await _client.EpisodeToPlay(item.Id) : item) is { } title ? AppModel.Shared.Resume.Apply(title) : null, (title, failure) =>
        {
            if (title is null) Say(failure ?? $"Zu „{item.Title}“ gibt es noch keine Folgen.");
        }, title => AppModel.Shared.PlayOn(target, title, started: () =>
            Say($"„{(title.SeriesName is { } series ? $"{series}, {title.EpisodeLabel}" : title.Title)}“ startet auf „{target.Name}“ …")));
    }

    private async void Say(string text)
    {
        (_state.Text, _state.IsVisible) = (text, true);
        await Task.Delay(6000);
        if (_state.Text == text) _state.IsVisible = false;
    }
}

/// <summary>Schmale Leiste unten, solange ein anderes Gerät verbunden ist oder eine Watch Party läuft.</summary>
internal sealed class TogetherBar : View
{
    private readonly JellyfinClient _client;
    private readonly Shell _shell;
    private string _shown = "";

    public TogetherBar(JellyfinClient client, Shell shell)
    {
        (_client, _shell) = (client, shell);
        this.Align(HorizontalAlignment.Center, VerticalAlignment.Bottom);
        Margin = new Thickness(20, 0, 20, 14);
    }

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        AppModel.Shared.Connect.Changed += Update;
        AppModel.Shared.Party.Changed += Update;
        Update();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        AppModel.Shared.Connect.Changed -= Update;
        AppModel.Shared.Party.Changed -= Update;
    }

    private string? _message;

    /// <summary>Kurze Meldung, solange kein Player offen ist. Sie steht in der Leiste, damit nicht zwei übereinander liegen.</summary>
    public async void Say(string text)
    {
        _message = text;
        Update();
        await Task.Delay(TimeSpan.FromSeconds(6));
        if (_message != text) return;
        _message = null;
        Update();
    }

    private string State => $"{_message}{_shell.ShowsRemote}{AppModel.Shared.Connect.Target?.Id}{AppModel.Shared.Connect.Target?.Name}{AppModel.Shared.Connect.Target?.NowPlayingItem?.Id}{AppModel.Shared.Connect.Target?.IsPaused}{AppModel.Shared.Party.Phase}{AppModel.Shared.Party.Code}{AppModel.Shared.Party.Members.Count}{AppModel.Shared.Party.CanReturn}";

    internal void Update()
    {
        if (_shown != State) Refresh();
    }

    protected override Control Build()
    {
        _shown = State;
        var (connect, party) = (AppModel.Shared.Connect, AppModel.Shared.Party);
        IsVisible = _message is not null || (connect.Target is not null || party.IsActive) && !_shell.ShowsRemote;
        if (!IsVisible) return new Panel();
        Control content;
        if (_message is { } message) content = Ui.Text(message, 14, FontWeight.Bold).Within(620);
        else if (connect.Target is { } target)
        {
            var item = target.NowPlayingItem;
            var open = new SquishButton(Ui.Row(12, Ui.Icon(DeviceRow.Symbol(target), 24), Ui.Column(0, Ui.Text(target.Name, 14, FontWeight.Black, lines: 1),
                Ui.Text(item is null ? "Verbunden" : item.SeriesName ?? item.Title, 12.5, FontWeight.SemiBold, 0.8, lines: 1))), _shell.OpenRemote, 1).Named($"{target.Name} steuern", showsTip: false);
            content = Ui.Row(14, open,
                item is null ? null : new SquishButton(Ui.Icon(target.IsPaused ? Symbols.Play : Symbols.Pause, 26).Margin(8, 6, 8, 6), () => connect.Do((client, device) => client.Steer(device, "PlayPause"))).Named(target.IsPaused ? "Weiter" : "Pause"),
                new SquishButton(Ui.Icon(Symbols.Close, 20).Margin(8, 6, 8, 6), connect.Release).Named("Trennen"));
        }
        else content = Ui.Row(14, new SquishButton(Ui.Row(12, Ui.Icon(Symbols.People, 24), Ui.Text($"Watch Party {party.Code} · {party.Members.Count} dabei", 14, FontWeight.Black, lines: 1)), () => _shell.Open(Area.Together), 1).Named("Watch Party zeigen", showsTip: false),
            party.CanReturn ? new ThemedButton("Wieder einsteigen", true, party.Return) : null);
        var box = new Border { Background = Colors.Surface.Brush, Padding = new Thickness(18, 10), Child = content };
        TextElement.SetForeground(box, Colors.Surface.Text.Brush());
        return new ThemedFrame(box);
    }
}
