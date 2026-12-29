using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Trackers;

namespace PluuuPlayer.Views;

/// <summary>Filme und Serien wünschen, die auf dem Server noch fehlen, und sehen, was gerade lädt.</summary>
public sealed class WishesPage : Page
{
    private readonly TextBox _field = new()
    {
        FontSize = 17, MinHeight = 48, VerticalContentAlignment = VerticalAlignment.Center, CornerRadius = new CornerRadius(14), Padding = new Thickness(14, 8), PlaceholderText = "Film oder Serie suchen",
    };
    private readonly StackPanel _list = new() { Spacing = 26 };
    private readonly Dictionary<string, (string Shape, Control Row)> _rows = [];
    private readonly DispatcherTimer _watch;
    private ScrollViewer? _scroll;

    public WishesPage(JellyfinClient client) : base(client)
    {
        _field.Named("Film oder Serie suchen", showsTip: false);
        _field.KeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter || (_field.Text ?? "").Trim() is not { Length: > 0 } term) return;
            e.Handled = true;
            Open(new WishListPage(Client, term));
        };
        _watch = new DispatcherTimer(TimeSpan.FromSeconds(10), DispatcherPriority.Background, (_, _) => _ = App.Wishes.Refresh());
        _watch.Stop();
    }

    public override string Title => "Wünsche";

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        App.Wishes.Changed += Fill;
        _ = App.Wishes.Load();
        _watch.Start();
        Fill();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        App.Wishes.Changed -= Fill;
        _watch.Stop();
    }

    protected override Control Build()
    {
        _scroll ??= Ui.Scroll(_list.Margin(0, 6, 0, 40));
        (_scroll.Parent as Panel)?.Children.Remove(_scroll);
        _rows.Clear();
        _isFieldShown = false;
        Fill();
        return Ui.Layers(_scroll);
    }

    private bool _isFieldShown;
    private Control? _box;

    private void Fill()
    {
        if (!IsShown) return;
        var wishes = App.Wishes;
        if (!wishes.IsConnected)
        {
            _rows.Clear();
            _isFieldShown = false;
            _list.Children.Clear();
            _list.Children.Add(new MascotMessage("Wünsch dir was!", "Verbinde Seerr oder Radarr. Dann suchst du hier Filme und Serien, die auf deinem Server noch fehlen, und ein Klick holt sie.",
                new ThemedButton("Seerr oder Radarr verbinden", true, () => Open(new WishConnectPage(Client)), Symbols.Plus)).Margin(0, 30, 0, 0));
            return;
        }
        // Das Suchfeld bleibt stehen, sonst verlöre es beim Tippen alle zehn Sekunden den Fokus.
        if (!_isFieldShown)
        {
            _list.Children.Clear();
            (_field.Parent as Panel)?.Children.Remove(_field);
            _box = Ui.Layers(new Border { Background = Colors.Surface.Brush, CornerRadius = new CornerRadius(14) }, _field);
            TextElement.SetForeground(_box, Colors.Surface.Text.Brush());
            _list.Children.Add(Ui.Flow(12, _box.Sized(520), new ThemedButton(Ui.Icon(Symbols.Retry, 20), false, () => _ = wishes.Load(isForced: true)).Named("Neu laden"),
                new ThemedButton(Ui.Icon(Symbols.Gear, 20), false, () => Open(new WishConnectPage(Client))).Named("Verbindung einstellen")).Margin(Metrics.Edge, 0, Metrics.Edge, 0));
            _isFieldShown = true;
        }
        List<Control> rows = [];
        void Add(string id, string title, List<WishItem> items, Action? more)
        {
            if (items.Count == 0) return;
            var shown = items.Select(wishes.Latest).ToList();
            // Unveränderte Reihen bleiben stehen, damit nichts springt.
            var shape = string.Join(",", shown.Select(item => $"{item.Key}{item.State}{(int)((item.Progress ?? 0) * 100)}"));
            if (!_rows.TryGetValue(id, out var known) || known.Shape != shape) _rows[id] = known = (shape, new WishRowView(Client, title, shown, more));
            rows.Add(known.Row);
        }
        Add("laedt", "Lädt gerade", wishes.Queue, null);
        Add("deine", "Deine Wünsche", wishes.Requests, null);
        foreach (var row in wishes.Rows) Add(row.Id, row.Title, row.Items, row.More is null ? null : () => Open(new WishListPage(Client, row)));
        if (_list.Children.Skip(1).SequenceEqual(rows) && rows.Count > 0) return;
        _list.Children.RemoveRange(1, _list.Children.Count - 1);
        _list.Children.AddRange(rows);
        if (rows.Count == 0)
            _list.Children.Add(wishes.IsLoading ? new BusyMascot().Margin(0, 60, 0, 60) : wishes.Failure is { } failure ? new FailureView(failure, () => _ = wishes.Load(isForced: true))
                : new EmptyView(wishes.HasSeerr ? "Seerr hat gerade keine Vorschläge." : "Such oben nach einem Film. Was Radarr lädt, siehst du dann hier."));
        else if (wishes.IsLoading) _list.Children.Add(new BusyRing());
        if (wishes.HasSeerr) _list.Children.Add(Ui.Text("Listen aus deinem Seerr, Bilder von TMDB. Pluuu Player nutzt TMDB, wird von TMDB aber weder unterstützt noch geprüft.", 12.5, FontWeight.SemiBold, 0.7).Margin(Metrics.Edge, 6, Metrics.Edge, 0));
    }
}

internal sealed class WishRowView : StackPanel
{
    public WishRowView(JellyfinClient client, string title, List<WishItem> items, Action? more)
    {
        Spacing = 4;
        const double width = Metrics.PosterWidth;
        Children.Add(Ui.Row(14, new SectionTitle(title), more is null ? null : new SquishButton(Ui.Row(4, Ui.Text("Alle", 14, FontWeight.Bold), Ui.Icon(Symbols.ChevronRight, 18)), more)
            .Named($"Alle anzeigen: {title}", showsTip: false).Align(vertical: VerticalAlignment.Center)).Margin(Metrics.Edge, 0, Metrics.Edge, 0));
        Children.Add(new ScrollRow(new CardStrip(items.Count, new Size(width, ItemCard.HeightOf(ImageShape.Poster, width)),
            (index, order) => new WishCard(client, items[index], width) { Order = order ?? 0, Enters = order is not null }), arrowOffset: ItemCard.CaptionHeight));
    }
}

/// <summary>Plakat mit dem Stand des Wunsches und dem Fortschritt des Downloads.</summary>
public sealed class WishCard : View
{
    private readonly JellyfinClient _client;
    private readonly WishItem _item;
    private bool _hasEntered;

    public WishCard(JellyfinClient client, WishItem item, double width = double.NaN)
    {
        (_client, _item, Width) = (client, item, width);
        VerticalAlignment = VerticalAlignment.Top;
    }

    public int Order { get; init; }
    public bool Enters { get; init; } = true;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        if (_hasEntered || !Enters) return;
        _hasEntered = true;
        Animate.Enter(this, Order);
    }

    protected override Control Build()
    {
        var picture = Ui.Layers(new RemoteImage(_item.Poster, 400) { LoadsAhead = true });
        var state = WishTexts.State(_item);
        if (state is not null) picture.Children.Add(new Border
        {
            Background = Avalonia.Media.Colors.Black.Brush(0.78), CornerRadius = new CornerRadius(7), Padding = new Thickness(7, 3),
            Child = new TextBlock { Text = state, FontSize = 11, FontWeight = FontWeight.Bold, Foreground = Brushes.White, TextTrimming = TextTrimming.CharacterEllipsis },
        }.Align(HorizontalAlignment.Left, VerticalAlignment.Top).Margin(8, 8, 8, 0));
        if (_item is { State: WishState.Loading, Progress: { } progress }) picture.Children.Add(new ProgressLine(progress).Align(vertical: VerticalAlignment.Bottom).Margin(9, 0, 9, 9));
        var facts = string.Join(" · ", new[] { _item.Rating is { } rating ? $"★ {rating:0.0}" : null, _item.Year?.ToString(), _item.IsMovie ? "Film" : "Serie" }.OfType<string>());
        var button = new SquishButton(new Ratio(new ThemedFrame(picture), 2d / 3), () => Shell.Of(this)?.Push(new WishDetailPage(_client, _item)), lifts: true)
            .Named(string.Join(", ", new[] { _item.Title, _item.Year?.ToString(), state }.OfType<string>()), showsTip: false);
        return Ui.Column(8, button, Ui.Column(1, Ui.Text(_item.Title, 13.5, FontWeight.ExtraBold, lines: 1), Ui.Text(WishTexts.Left(_item) ?? facts, 12, FontWeight.SemiBold, 0.75, lines: 1)));
    }
}

/// <summary>Treffer einer Suche oder eine ganze Reihe als Raster.</summary>
public sealed class WishListPage : Page
{
    private sealed class Grid(JellyfinClient client) : TileGrid<WishItem>((item, order) => new WishCard(client, item) { Order = order }, item => (item.Key, item.State));

    private readonly Func<int, Task<WishPage>> _load;
    private readonly string _empty;
    private readonly Grid _grid;
    private readonly Panel _state = new();
    private readonly List<WishItem> _items = [];
    private ScrollViewer? _scroll;
    private int _page;
    private bool _isLoading, _isFinished;
    private string? _failure;

    public override string Title { get; }

    public WishListPage(JellyfinClient client, string term) : this(client, $"„{term}“ wünschen", $"Zu „{term}“ ist nichts bekannt.", page => App.Wishes.Search(term, page)) { }
    public WishListPage(JellyfinClient client, WishRow row) : this(client, row.Title, "Hier gibt es gerade nichts.", row.More ?? (_ => Task.FromResult(new WishPage(row.Items, false)))) { }

    private WishListPage(JellyfinClient client, string title, string empty, Func<int, Task<WishPage>> load) : base(client)
    {
        (Title, _empty, _load) = (title, empty, load);
        _grid = new Grid(client) { Margin = new Thickness(Metrics.Edge, 6) };
        _grid.NearEnd += LoadMore;
    }

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        App.Wishes.Changed += Show;
        if (_items.Count == 0) LoadMore();
        else Show();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        App.Wishes.Changed -= Show;
    }

    protected override Control Build()
    {
        _scroll ??= Ui.Scroll(Ui.Column(20, _grid, _state).Margin(0, 0, 0, 40));
        (_scroll.Parent as Panel)?.Children.Remove(_scroll);
        ShowState();
        return Ui.Layers(_scroll);
    }

    private void Show() => _grid.SetItems([.. _items.Select(App.Wishes.Latest)]);

    private void ShowState()
    {
        _state.Children.Clear();
        if (_failure is not null) _state.Children.Add(new FailureView(_failure, LoadMore));
        else if (!_isFinished) _state.Children.Add(new BusyRing(_items.Count == 0 ? 52 : 36).Margin(0, 40, 0, 40));
        else if (_items.Count == 0) _state.Children.Add(new EmptyView(_empty));
    }

    private async void LoadMore()
    {
        if (_isLoading || _isFinished) return;
        (_isLoading, _failure) = (true, null);
        ShowState();
        try
        {
            var page = await _load(_page + 1);
            _page++;
            var known = _items.Select(item => item.Key).ToHashSet();
            _items.AddRange(page.Items.Where(item => known.Add(item.Key)));
            _isFinished = !page.HasMore;
            Show();
        }
        catch (WishException error) { _failure = error.Message; }
        _isLoading = false;
        ShowState();
    }
}

/// <summary>Ein Titel zum Wünschen, bei Serien mit Staffeln zum Auswählen.</summary>
public sealed class WishDetailPage(JellyfinClient client, WishItem item) : Page(client)
{
    private readonly HashSet<int> _seasons = [];
    private WishItem? _details;
    private JellyfinItem? _found;
    private string? _message;
    private bool _isWorking, _hasStarted, _hasEntered;

    public override string Title => item.Title;
    public override bool BleedsToTop => true;
    private WishItem Shown => App.Wishes.Latest(_details ?? item);

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        App.Wishes.Changed += Refresh;
        if (_hasStarted) return;
        _hasStarted = true;
        Load();
        LookOnServer();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        App.Wishes.Changed -= Refresh;
    }

    private async void Load()
    {
        try { _details = await App.Wishes.Details(item); }
        catch (WishException error) { _message = error.Message; }
        Refresh();
    }

    private async void LookOnServer()
    {
        var wanted = new DiscoverItem
        {
            Service = TrackerService.Trakt, Id = "", Title = item.Title, OtherTitle = item.OtherTitle, Year = item.Year, Kind = item.IsMovie ? DiscoverKind.Movie : DiscoverKind.Show, Ids = { ["tmdb"] = $"{item.TmdbId}" },
        };
        await App.Titles.Open(Client);
        _found = await App.Discover.FindOnServer(wanted, Client);
        if (_found is not null) Refresh();
    }

    private async void Work(Func<Task> action, string done)
    {
        if (_isWorking) return;
        (_isWorking, _message) = (true, null);
        Refresh();
        try
        {
            await action();
            _message = done;
            _seasons.Clear();
            // Seerr kennt danach auch den Stand jeder Staffel.
            _details = await App.Wishes.Details(item);
        }
        catch (WishException error) { _message = error.Message; }
        _isWorking = false;
        Refresh();
    }

    protected override Control Build()
    {
        var shown = Shown;
        T First<T>(T control, int order) where T : Control => _hasEntered ? control : control.Entering(order);
        var facts = new[] { shown.IsMovie ? "Film" : "Serie", shown.Year?.ToString(), shown.Rating is { } rating ? $"★ {rating:0.0}" : null, WishTexts.State(shown), WishTexts.Left(shown), shown.By is { } by ? $"Gewünscht von {by}" : null }.OfType<string>();
        var info = Ui.Column(20,
            Ui.Flow(8, facts.Select((fact, index) => First(new Sticker(fact), index))),
            shown is { State: WishState.Loading, Progress: { } progress } ? new ProgressLine(progress, 12).Within(520) : null,
            First(Buttons(shown), 3),
            _message is null ? null : Ui.Text(_message, 15, FontWeight.Bold),
            shown.IsMovie || shown.Seasons.Count == 0 ? null : Seasons(shown),
            string.IsNullOrEmpty(shown.Overview) ? null : First(new ThemedPanel(Ui.Text(shown.Overview, 15.5)).Limited(), 5)).Margin(Metrics.Edge, 22, Metrics.Edge, 0);
        var page = Ui.Scroll(Ui.Column(26, Header(shown), info).Margin(0, 0, 0, 40));
        _hasEntered = true;
        return page;
    }

    private Control Buttons(WishItem shown)
    {
        var wishes = App.Wishes;
        var chosen = _seasons.Order().ToList();
        var canWish = shown.IsOpen && (wishes.HasSeerr || shown.IsMovie);
        Control? wish = _isWorking ? Ui.Row(10, new BusyRing(22), Ui.Text("Einen Moment …", 15, FontWeight.Bold)).Align(vertical: VerticalAlignment.Center)
            : canWish ? new ThemedButton(shown.IsMovie ? wishes.HasSeerr ? "Wünschen" : "Zu Radarr hinzufügen" : chosen.Count == 0 ? "Alle fehlenden Staffeln wünschen" : chosen.Count == 1 ? $"Staffel {chosen[0]} wünschen" : $"{chosen.Count} Staffeln wünschen",
                _found is null, () => Work(() => wishes.Wish(shown, chosen.Count == 0 ? null : chosen), "Ist gewünscht. Sobald es da ist, findest du es in deiner Mediathek."), Symbols.Plus)
            : !shown.IsMovie && !wishes.HasSeerr ? Ui.Label(Symbols.Info, "Serien gehen nur über Seerr") : null;
        return Ui.Flow(12,
            _found is { } found ? new ThemedButton("Auf deinem Server öffnen", true, () => Open(found), Symbols.Play) : null, wish,
            !_isWorking && wishes is { HasSeerr: true, HasRadarr: true } && shown.IsMovie && shown.IsOpen
                ? new ThemedButton("Direkt zu Radarr", false, () => Work(() => wishes.AddToRadarr(shown), "Radarr sucht den Film jetzt."), Symbols.Download) : null,
            !_isWorking && shown is { State: WishState.Pending, RequestId: not null } ? new ThemedButton("Wunsch zurücknehmen", false, () => Work(() => wishes.Withdraw(shown), "Der Wunsch ist zurückgenommen."), Symbols.Close) : null);
    }

    private Control Seasons(WishItem shown) => Ui.Column(12, new SectionTitle("Staffeln"), Ui.Flow(10, shown.Seasons.Select(season =>
    {
        var isOpen = season.State is WishState.None or WishState.Declined or WishState.Partly;
        var state = WishTexts.State(new WishItem { TmdbId = 0, Title = "", State = season.State });
        var button = new ThemedButton($"Staffel {season.Number} · {state ?? $"{season.Episodes} Folgen"}", _seasons.Contains(season.Number), () =>
        {
            if (!_seasons.Remove(season.Number)) _seasons.Add(season.Number);
            Refresh();
        }, season.State == WishState.Available ? Symbols.Check : null) { IsEnabled = isOpen && !_isWorking };
        return button;
    })));

    private Control Header(WishItem shown)
    {
        var picture = new RemoteImage(shown.Backdrop ?? shown.Poster);
        var shade = new Border
        {
            Background = new LinearGradientBrush
            {
                StartPoint = new RelativePoint(0, 0.35, RelativeUnit.Relative), EndPoint = new RelativePoint(0, 1, RelativeUnit.Relative),
                GradientStops = { new GradientStop(Avalonia.Media.Colors.Transparent, 0), new GradientStop(Color.FromArgb(150, 0, 0, 0), 1) },
            },
        };
        var title = Ui.Column(4, new Lettering(() => Ui.Text(shown.Title, 44, FontWeight.Black, lines: 2)),
            shown.OtherTitle is { } other ? new Lettering(() => Ui.Text(other, 17, FontWeight.ExtraBold, lines: 1)) : null).Align(HorizontalAlignment.Left, VerticalAlignment.Bottom).Margin(Metrics.Edge, 0, Metrics.Edge, 20);
        var border = new Border { Background = Theme.Outline.Brush(), Height = Theme.OutlineWidth, VerticalAlignment = VerticalAlignment.Bottom };
        var height = TopLevel.GetTopLevel(this)?.ClientSize.Height ?? 800;
        var header = Ui.Layers(picture, shade, title, border).Sized(height: Math.Clamp(height * 0.5, 260, 460));
        header.ClipToBounds = true;
        return header;
    }
}

/// <summary>Seerr und Radarr verbinden.</summary>
public sealed class WishConnectPage(JellyfinClient client) : Page(client)
{
    private readonly TextBox _seerrAddress = Field("Adresse von Seerr"), _seerrKey = Field("API-Schlüssel von Seerr", isSecret: true);
    private readonly TextBox _radarrAddress = Field("Adresse von Radarr"), _radarrKey = Field("API-Schlüssel von Radarr", isSecret: true);
    private (List<RadarrChoice> Profiles, List<RadarrFolder> Folders)? _choices;
    private string? _seerrFailure, _radarrFailure;
    private bool _isWorking, _usesKey;

    public override string Title => "Radarr und Seerr";

    private static TextBox Field(string name, bool isSecret = false) =>
        new TextBox { PlaceholderText = isSecret ? "API-Schlüssel" : "Adresse, zum Beispiel 192.168.1.5", MinHeight = 40, VerticalContentAlignment = VerticalAlignment.Center, PasswordChar = isSecret ? '•' : default }.Named(name, showsTip: false);

    protected override async void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        App.Wishes.Changed += Refresh;
        Refresh();
        if (App.Wishes.HasRadarr) await LoadChoices();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        App.Wishes.Changed -= Refresh;
    }

    private async Task LoadChoices()
    {
        try { _choices = await App.Wishes.RadarrChoices(); }
        catch (WishException error) { _radarrFailure = error.Message; }
        Refresh();
    }

    private async void Work(Func<Task> action, Action<string?> fail)
    {
        if (_isWorking) return;
        _isWorking = true;
        fail(null);
        Refresh();
        try { await action(); }
        catch (WishException error) { fail(error.Message); }
        _isWorking = false;
        Refresh();
    }

    protected override Control Build()
    {
        var (wishes, saved) = (App.Wishes, App.Wishes.Saved);
        foreach (var field in new[] { _seerrAddress, _seerrKey, _radarrAddress, _radarrKey }) (field.Parent as Decorator)?.Child = null;
        Control Button(string text, Action action) => (_isWorking ? (Control)Ui.Row(12, new BusyRing(24), Ui.Text("Verbinde …")) : new ThemedButton(text, true, action)).Align(HorizontalAlignment.Left).Margin(0, 8, 0, 10);

        Control seerr = wishes.HasSeerr
            ? Form.Section("Seerr", "Neue Wünsche gehen an Seerr. Ob sie erst jemand freigeben muss, legt der Verwalter dort fest.",
                Form.Message(Symbols.CheckCircle, $"Verbunden als {saved.Account}"), Form.Value("Adresse", saved.Seerr),
                Form.Link(Symbols.Sparkles, "Wünsche öffnen", () => Open(new WishesPage(Client))),
                Form.Link(Symbols.Logout, "Trennen", wishes.DisconnectSeerr, isDestructive: true))
            : Form.Section("Seerr", _usesKey ? "Den Schlüssel findest du in Seerr unter Einstellungen, Allgemein. Er bleibt verschlüsselt auf diesem PC."
                    : "Für Filme und Serien, auch mit Jellyseerr. Die App meldet dich dort mit deinem Jellyfin-Konto an, ein Passwort brauchst du nicht.",
                new Border { Child = _seerrAddress }, _usesKey ? new Border { Child = _seerrKey } : null,
                Ui.Flow(12, Button(_usesKey ? "Verbinden" : "Mit Jellyfin verbinden", () => Work(() => wishes.ConnectSeerr(_seerrAddress.Text ?? "", _usesKey ? (_seerrKey.Text ?? "").Trim() : null), text => _seerrFailure = text)),
                    _isWorking ? null : new ThemedButton(_usesKey ? "Lieber mit Jellyfin" : "Lieber mit Schlüssel", false, () =>
                    {
                        _usesKey = !_usesKey;
                        Refresh();
                    }).Margin(0, 8, 0, 10)),
                _seerrFailure is null ? null : Form.Message(Symbols.Warning, _seerrFailure));

        Control radarr = wishes.HasRadarr
            ? Form.Section("Radarr", wishes.HasSeerr ? "Zeigt, was gerade lädt. Mit „Direkt zu Radarr“ geht ein Film auch ohne Seerr dorthin." : "Neue Filme gehen direkt an Radarr und werden sofort gesucht.",
                Form.Message(Symbols.CheckCircle, "Verbunden"), Form.Value("Adresse", saved.Radarr),
                _choices is not { Profiles: { Count: > 0 } profiles } ? null : Form.Picker("Qualität", profiles, profiles.FirstOrDefault(entry => entry.Id == saved.Profile) ?? profiles[0], entry => entry.Name, entry => wishes.SetRadarr(profile: entry.Id)),
                _choices is not { Folders: { Count: > 0 } folders } ? null : Form.Picker("Ordner", folders, folders.FirstOrDefault(entry => entry.Path == saved.Folder) ?? folders[0],
                    entry => entry.FreeGigabytes is { } free ? $"{entry.Path} · {free:N0} GB frei" : entry.Path, entry => wishes.SetRadarr(folder: entry.Path)),
                _radarrFailure is null ? null : Form.Message(Symbols.Warning, _radarrFailure),
                Form.Link(Symbols.Logout, "Trennen", () => { _choices = null; wishes.DisconnectRadarr(); }, isDestructive: true))
            : Form.Section("Radarr", "Nur für Filme. Den Schlüssel findest du in Radarr unter Settings, General, Security. Er bleibt verschlüsselt auf diesem PC.",
                new Border { Child = _radarrAddress }, new Border { Child = _radarrKey },
                Button("Radarr verbinden", () => Work(async () =>
                {
                    await wishes.ConnectRadarr(_radarrAddress.Text ?? "", (_radarrKey.Text ?? "").Trim());
                    await LoadChoices();
                }, text => _radarrFailure = text)),
                _radarrFailure is null ? null : Form.Message(Symbols.Warning, _radarrFailure));
        return Ui.Scroll(Form.Page(seerr, radarr));
    }
}
