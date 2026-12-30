using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Trackers;

namespace PluuuPlayer.Views;

/// <summary>Kataloge der Tracker: Merkliste, Empfehlungen und was gerade angesagt ist. Oben wechselt man zwischen den Diensten.</summary>
public sealed class DiscoverPage : Page
{
    private readonly TextBox _field = new()
    {
        FontSize = 17, MinHeight = 48, VerticalContentAlignment = VerticalAlignment.Center, CornerRadius = new CornerRadius(14), Padding = new Thickness(14, 8),
    };
    private readonly StackPanel _head = new() { Spacing = 16 };
    private readonly StackPanel _list = new() { Spacing = 26 };
    private readonly Dictionary<string, (string Shape, Control Row)> _rows = [];
    private ScrollViewer? _scroll;
    private DiscoverModel _model;
    private (TrackerService, DiscoverCenter.Choice, bool)? _shownHead;

    public DiscoverPage(JellyfinClient client) : base(client)
    {
        var chosen = App.Discover.Chosen.Service;
        _model = App.Discover.Model(DiscoverCenter.Services.Contains(chosen) ? chosen : DiscoverCenter.Services[0]);
        _field.KeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter || (_field.Text ?? "").Trim() is not { Length: > 0 } term) return;
            e.Handled = true;
            Open(new DiscoverListPage(Client, _model, term));
        };
    }

    public override string Title => "Erkunden";

    protected override async void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        _model.Changed += Fill;
        _ = _model.Open();
        // Ohne die Titelliste wüsste die App nicht, was davon auf dem eigenen Server liegt.
        await App.Titles.Open(Client);
        if (!IsShown) return;
        _rows.Clear();
        Fill();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        _model.Changed -= Fill;
    }

    protected override Control Build()
    {
        _scroll ??= Ui.Scroll(Ui.Column(24, _head, _list).Margin(0, 6, 0, 40));
        (_scroll.Parent as Panel)?.Children.Remove(_scroll);
        _rows.Clear();
        _shownHead = null;
        Fill();
        return Ui.Layers(_scroll);
    }

    private void Choose(TrackerService service)
    {
        if (service == _model.Service) return;
        _model.Changed -= Fill;
        _model = App.Discover.Model(service);
        _model.Changed += Fill;
        App.Discover.Chosen = App.Discover.Chosen with { Service = service };
        _rows.Clear();
        _scroll?.ScrollToHome();
        Fill();
        _ = _model.Open();
    }

    private void Filter(DiscoverCenter.Choice choice)
    {
        App.Discover.Chosen = choice;
        _rows.Clear();
        Fill();
    }

    private bool IsWanted(DiscoverItem item) => App.Discover.Chosen is var choice && (choice.Filter == DiscoverFilter.All || item.IsMovie == (choice.Filter == DiscoverFilter.Movies))
        && (!choice.OnlyServer || App.Discover.OnServer(item) is not null);

    private void Surprise()
    {
        if (_model.Surprise(IsWanted) is { } item) Open(new DiscoverDetailPage(Client, _model, item));
    }

    private void Fill()
    {
        if (!IsShown) return;
        FillHead();
        var filter = App.Discover.Chosen;
        List<Control> rows = [];
        foreach (var row in _model.Rows)
        {
            if (row.IsMovies is { } isMovies && filter.Filter != DiscoverFilter.All && isMovies != (filter.Filter == DiscoverFilter.Movies)) continue;
            if (_model.Page(row) is not { } page) continue;
            var items = page.Items.Where(IsWanted).ToList();
            if (items.Count == 0) continue;
            // Unveränderte Reihen bleiben stehen, damit beim Auffrischen nichts springt.
            var shape = string.Join(",", items.Select(item => item.Key));
            if (!_rows.TryGetValue(row.Id, out var known) || known.Shape != shape) _rows[row.Id] = known = (shape, new DiscoverRowView(Client, _model, row, items, page));
            rows.Add(known.Row);
        }
        _list.Children.Clear();
        _list.Children.AddRange(rows);
        if (rows.Count == 0)
            _list.Children.Add(_model.IsLoading ? new BusyMascot().Margin(0, 60, 0, 60)
                : _model.Failure is { } failure ? new FailureView(failure, () => _ = _model.Open(isForced: true))
                : new EmptyView(filter.OnlyServer ? "Von diesen Titeln liegt gerade keiner auf deinem Server." : $"{_model.Service} hat gerade nichts für diese Auswahl."));
        else if (_model.IsLoading) _list.Children.Add(new BusyRing());
        _list.Children.Add(Ui.Text(DiscoverTexts.Credit(_model.Service), 12.5, FontWeight.SemiBold, 0.7).Margin(Metrics.Edge, 6, Metrics.Edge, 0));
    }

    private void FillHead()
    {
        var choice = App.Discover.Chosen;
        // Nur bei echten Änderungen neu bauen, sonst verlöre das Suchfeld beim Tippen den Fokus.
        if (_shownHead == (_model.Service, choice, _model.IsConnected)) return;
        _shownHead = (_model.Service, choice, _model.IsConnected);
        (_field.Parent as Panel)?.Children.Remove(_field);
        _field.PlaceholderText = $"{_model.Service} durchsuchen";
        _field.Named($"{_model.Service} durchsuchen", showsTip: false);
        var box = Ui.Layers(new Border { Background = Colors.Surface.Brush, CornerRadius = new CornerRadius(14) }, _field);
        TextElement.SetForeground(box, Colors.Surface.Text.Brush());
        var isSearchable = !TrackerClient.SearchNeedsLogin(_model.Service) || _model.IsConnected;
        ThemedButton Kind(string title, DiscoverFilter filter) => new(title, choice.Filter == filter, () => Filter(choice with { Filter = filter }));

        _head.Children.Clear();
        _head.Children.AddRange(new Control?[]
        {
            Ui.Flow(10, DiscoverCenter.Services.Select(service => new ThemedButton($"{service}", service == _model.Service, () => Choose(service)))
                .Append(App.Trackers.IsConnected(TrackerService.Trakt) ? new ThemedButton("Trakt-Bibliothek", false, () => Open(new TraktLibraryPage(Client)), Symbols.Bookmark) : null)
                .Append(new ThemedButton("Wünsche", false, () => Open(new WishesPage(Client)), Symbols.Plus))).Margin(Metrics.Edge, 0, Metrics.Edge, 0),
            isSearchable ? box.Within(720).Margin(Metrics.Edge, 0, Metrics.Edge, 0) : null,
            Ui.Flow(10,
                Kind("Alles", DiscoverFilter.All), Kind("Filme", DiscoverFilter.Movies), Kind("Serien", DiscoverFilter.Shows),
                new ThemedButton("Auf meinem Server", choice.OnlyServer, () => Filter(choice with { OnlyServer = !choice.OnlyServer }), Symbols.Server),
                new ThemedButton("Überrasch mich!", false, Surprise, Symbols.Dice),
                new ThemedButton(Ui.Icon(Symbols.Retry, 20), false, () => _ = _model.Open(isForced: true)).Named("Neu laden")).Margin(Metrics.Edge, 0, Metrics.Edge, 0),
            _model.IsConnected ? null : new ThemedPanel(Ui.Column(12,
                Ui.Text($"Melde dich bei {_model.Service} an, dann siehst du hier auch deine Merkliste und persönliche Vorschläge.", 15, FontWeight.SemiBold),
                new ThemedButton($"Bei {_model.Service} anmelden", true, () => Open(new TrackerPage(Client, _model.Service)), Symbols.PersonCheck))).Limited(720).Margin(Metrics.Edge, 0, Metrics.Edge, 0),
        }.OfType<Control>());
    }
}

/// <summary>Alles, was man bei Trakt gesammelt, gesehen, bewertet und in Listen geordnet hat.</summary>
public sealed class TraktLibraryPage(JellyfinClient client) : Page(client)
{
    private readonly StackPanel _list = new() { Spacing = 24 };
    private readonly Dictionary<string, (string Shape, Control Row)> _known = [];
    private DiscoverFilter _filter;
    private static TrackerLibrary Library => App.Discover.Library;

    public override string Title => "Trakt-Bibliothek";

    protected override async void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        Library.Changed += Fill;
        _ = Library.Load();
        // Ohne die Titelliste wüsste die App nicht, was davon auf dem eigenen Server liegt.
        await App.Titles.Open(Client);
        if (!IsShown) return;
        _known.Clear();
        Fill();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        Library.Changed -= Fill;
    }

    protected override Control Build()
    {
        (_list.Parent as Panel)?.Children.Remove(_list);
        _known.Clear();
        Fill();
        ThemedButton Kind(string title, DiscoverFilter filter) => new(title, _filter == filter, () =>
        {
            _filter = filter;
            Refresh();
        });
        return Ui.Scroll(Ui.Column(22,
            Ui.Flow(10, Kind("Alles", DiscoverFilter.All), Kind("Filme", DiscoverFilter.Movies), Kind("Serien", DiscoverFilter.Shows),
                new ThemedButton(Ui.Icon(Symbols.Retry, 20), false, () => _ = Library.Load(isForced: true)).Named("Neu laden")).Margin(Metrics.Edge, 0, Metrics.Edge, 0), _list).Margin(0, 8, 0, 40));
    }

    private void Fill()
    {
        if (!IsShown) return;
        List<Control> rows = [];
        foreach (var (row, page) in Library.Rows)
        {
            var items = page.Items.Where(item => _filter == DiscoverFilter.All || item.IsMovie == (_filter == DiscoverFilter.Movies)).ToList();
            if (items.Count == 0) continue;
            // Unveränderte Reihen bleiben stehen, damit beim Auffrischen nichts springt.
            var shape = string.Join(",", items.Select(item => item.Key));
            if (!_known.TryGetValue(row.Id, out var known) || known.Shape != shape)
                _known[row.Id] = known = (shape, new DiscoverRowView(Client, App.Discover.Model(TrackerService.Trakt), row, items, new Trackers.DiscoverPage(items, items.Count)));
            rows.Add(known.Row);
        }
        _list.Children.Clear();
        _list.Children.AddRange(rows);
        if (Library.IsLoading) _list.Children.Add(rows.Count == 0 ? new BusyMascot().Margin(0, 60, 0, 60) : new BusyRing());
        else if (Library.Failure is { } failure) _list.Children.Add(new FailureView(failure, () => _ = Library.Load(isForced: true)));
        else if (rows.Count == 0) _list.Children.Add(new EmptyView("In deiner Trakt-Bibliothek ist noch nichts."));
        _list.Children.Add(Ui.Text(DiscoverTexts.Credit(TrackerService.Trakt), 12.5, FontWeight.SemiBold, 0.7).Margin(Metrics.Edge, 6, Metrics.Edge, 0));
    }
}

internal static class DiscoverTexts
{
    /// <summary>Jeder Dienst schreibt vor, wie die App ihn nennen muss.</summary>
    public static string Credit(TrackerService service) => service switch
    {
        TrackerService.Trakt => "Listen und Bilder von Trakt. Pluuu Player nutzt Trakt, wird von Trakt aber weder unterstützt noch geprüft.",
        TrackerService.WeTrakr => "Listen von WeTrakr, Bilder von TMDB. Pluuu Player nutzt TMDB, wird von TMDB aber weder unterstützt noch geprüft.",
        _ => $"Listen und Bilder von {service}.",
    };

    public static string Symbol(DiscoverRow row) => row.Id switch
    {
        DiscoverRow.Watchlist => Symbols.Bookmark, var id when id.StartsWith("sammlung", StringComparison.Ordinal) || id.StartsWith("eigene", StringComparison.Ordinal) => Symbols.Bookmark,
        var id when id.StartsWith("gesehen", StringComparison.Ordinal) => Symbols.CheckCircle, DiscoverRow.Upcoming or "naechste" => Symbols.Calendar,
        var id when id.StartsWith("empfohlen", StringComparison.Ordinal) || id is "passend" => Symbols.ThumbUp,
        var id when id.StartsWith("angesagt", StringComparison.Ordinal) || id.StartsWith("heute", StringComparison.Ordinal) => Symbols.Trending,
        var id when id.StartsWith("erwartet", StringComparison.Ordinal) || id.StartsWith("vorgemerkt", StringComparison.Ordinal) => Symbols.Calendar,
        "kino" or "heimkino" => Symbols.Film, _ => Symbols.Star,
    };

    /// <summary>„★ 8,5 · 2026 · 135 Min.", kurz genug für eine Kachel.</summary>
    public static string Facts(DiscoverItem item) => string.Join(" · ", new[]
    {
        item.Rating is { } rating ? $"★ {rating:0.0}" : null, item.Year?.ToString(), item.Minutes is { } minutes ? $"{minutes} Min." : null,
    }.OfType<string>());

    public static string? Length(DiscoverItem item) => item.Episodes is { } count ? $"{count} {(count == 1 ? "Folge" : "Folgen")}" : null;

    public static string? When(DiscoverItem item) => item.Date is { } date ? string.Join(" · ", new[] { Formats.Upcoming(date), item.Episode }.OfType<string>()) : null;
}

/// <summary>Überschrift mit Anzahl, darunter die Kacheln.</summary>
internal sealed class DiscoverRowView : StackPanel
{
    public DiscoverRowView(JellyfinClient client, DiscoverModel model, DiscoverRow row, List<DiscoverItem> items, Trackers.DiscoverPage page)
    {
        Spacing = 4;
        const double width = Metrics.PosterWidth;
        Children.Add(new Heading(row, page, () => Shell.Of(this)?.Push(new DiscoverListPage(client, model, row))).Margin(Metrics.Edge, 0, Metrics.Edge, 0));
        Children.Add(new ScrollRow(new CardStrip(items.Count, new Size(width, ItemCard.HeightOf(ImageShape.Poster, width)),
            (index, order) => new DiscoverCard(client, model, items[index], width) { Order = order ?? 0, Enters = order is not null }), arrowOffset: ItemCard.CaptionHeight));
    }

    private sealed class Heading(DiscoverRow row, Trackers.DiscoverPage page, Action open) : View
    {
        protected override Control Build() => Ui.Row(14,
            Ui.Icon(DiscoverTexts.Symbol(row), 24, Colors.Accent.Brush), new SectionTitle(row.Title),
            page.Total is > 0 and var total ? Ui.Text($"{total:N0} Titel", 14, FontWeight.Bold, 0.75) : null,
            page.HasMore ? new SquishButton(Ui.Row(4, Ui.Text("Alle", 14, FontWeight.Bold), Ui.Icon(Symbols.ChevronRight, 18)), open).Named($"Alle anzeigen: {row.Title}", showsTip: false).Align(vertical: VerticalAlignment.Center) : null);
    }
}

/// <summary>Plakat aus dem Katalog eines Dienstes. Ein Zeichen zeigt, was auf dem eigenen Server liegt.</summary>
public sealed class DiscoverCard : View
{
    private readonly JellyfinClient _client;
    private readonly DiscoverModel _model;
    private readonly DiscoverItem _item;
    private bool _hasEntered;

    public DiscoverCard(JellyfinClient client, DiscoverModel model, DiscoverItem item, double width = double.NaN)
    {
        (_client, _model, _item, Width) = (client, model, item, width);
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
        var badges = new[] { DiscoverTexts.When(_item) ?? _item.Note, DiscoverTexts.Length(_item) }.OfType<string>().Select(Badge).ToList();
        if (badges.Count > 0) picture.Children.Add(Ui.Column(5, badges).Align(HorizontalAlignment.Left, VerticalAlignment.Top).Margin(8, 8, 8, 0));
        var isOnServer = AppModel.Shared.Discover.OnServer(_item) is not null;
        if (isOnServer) picture.Children.Add(new Border
        {
            Width = 28, Height = 28, CornerRadius = new CornerRadius(14), Background = Colors.Accent.Brush, BorderBrush = Theme.Outline.Brush(), BorderThickness = new Thickness(2),
            Child = Ui.Icon(Symbols.Play, 15, Colors.Accent.Text.Brush()).Center(),
        }.Align(HorizontalAlignment.Right, VerticalAlignment.Bottom).Margin(0, 0, 8, 8));
        var facts = DiscoverTexts.Facts(_item);
        var button = new SquishButton(new Ratio(new ThemedFrame(picture), 2d / 3), () => Shell.Of(this)?.Push(new DiscoverDetailPage(_client, _model, _item)), lifts: true)
            .Named(string.Join(", ", new[] { _item.Title, _item.Year?.ToString(), isOnServer ? "auf deinem Server" : null }.OfType<string>()), showsTip: false);
        return Ui.Column(8, button, Ui.Column(1, Ui.Text(_item.Title, 13.5, FontWeight.ExtraBold, lines: 1), facts.Length == 0 ? null : Ui.Text(facts, 12, FontWeight.SemiBold, 0.75, lines: 1)));
    }

    private static Control Badge(string text) => new Border
    {
        Background = Avalonia.Media.Colors.Black.Brush(0.74), CornerRadius = new CornerRadius(7), Padding = new Thickness(7, 3), HorizontalAlignment = HorizontalAlignment.Left,
        Child = new TextBlock { Text = text, FontSize = 11, FontWeight = FontWeight.Bold, Foreground = Brushes.White, TextTrimming = TextTrimming.CharacterEllipsis },
    };
}

/// <summary>Alle Titel einer Reihe oder die Treffer einer Suche als Raster.</summary>
public sealed class DiscoverListPage : Page
{
    private sealed class Grid(JellyfinClient client, DiscoverModel model) : TileGrid<DiscoverItem>((item, order) => new DiscoverCard(client, model, item) { Order = order }, item => item.Key);

    private readonly Func<int, Task<Trackers.DiscoverPage>> _load;
    private readonly string _empty;
    private readonly Grid _grid;
    private readonly Panel _state = new();
    private readonly List<DiscoverItem> _items = [];
    private ScrollViewer? _scroll;
    private int _page;
    private bool _isLoading;
    private bool _isFinished;
    private string? _failure;

    public override string Title { get; }

    public DiscoverListPage(JellyfinClient client, DiscoverModel model, DiscoverRow row) : this(client, model, row.Title, "Hier gibt es gerade nichts.", page => model.Load(row, page)) { }
    public DiscoverListPage(JellyfinClient client, DiscoverModel model, string term) : this(client, model, $"„{term}“ bei {model.Service}", $"{model.Service} kennt nichts zu „{term}“.", page => model.Search(term, page)) { }

    private DiscoverListPage(JellyfinClient client, DiscoverModel model, string title, string empty, Func<int, Task<Trackers.DiscoverPage>> load) : base(client)
    {
        (Title, _empty, _load) = (title, empty, load);
        _grid = new Grid(client, model) { Margin = new Thickness(Metrics.Edge, 6) };
        _grid.NearEnd += LoadMore;
    }

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        if (_items.Count == 0) LoadMore();
    }

    protected override Control Build()
    {
        _scroll ??= Ui.Scroll(Ui.Column(20, _grid, _state).Margin(0, 0, 0, 40));
        (_scroll.Parent as Panel)?.Children.Remove(_scroll);
        ShowState();
        return Ui.Layers(_scroll);
    }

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
            _grid.SetItems([.. _items]);
        }
        catch (Exception error) when (error is TrackerException or HttpRequestException or OperationCanceledException) { _failure = Formats.TrackerError(error); }
        _isLoading = false;
        ShowState();
    }
}

/// <summary>Alles zu einem Titel aus dem Katalog: Beschreibung, Trailer, Merkliste, Bewertung und der Weg zum eigenen Server.</summary>
public sealed class DiscoverDetailPage(JellyfinClient client, DiscoverModel model, DiscoverItem item) : Page(client)
{
    private DiscoverDetails? _details;
    private JellyfinItem? _found;
    private bool _isSearching = true;
    private bool _isWorking;
    private bool _isRating;
    private int? _stars;
    private string? _message;
    private bool _hasStarted;
    private bool _hasEntered;

    public override string Title => item.Title;
    public override bool BleedsToTop => true;
    private DiscoverItem Shown => _details?.Item ?? item;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        model.Changed += Refresh;
        if (_hasStarted) return;
        _hasStarted = true;
        LoadDetails();
        LookOnServer();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        model.Changed -= Refresh;
    }

    private async void LoadDetails()
    {
        _details = await model.Details(item);
        Refresh();
    }

    private async void LookOnServer()
    {
        _found = await App.Discover.FindOnServer(item, Client);
        _isSearching = false;
        Refresh();
    }

    private async void Work(Func<Task> action, string done)
    {
        if (_isWorking) return;
        (_isWorking, _message) = (true, null);
        try
        {
            await action();
            _message = done;
        }
        catch (Exception error) when (error is TrackerException or HttpRequestException or OperationCanceledException) { _message = Formats.TrackerError(error); }
        _isWorking = false;
        Refresh();
    }

    protected override Control Build()
    {
        var shown = Shown;
        T First<T>(T control, int order) where T : Control => _hasEntered ? control : control.Entering(order);
        var facts = new[]
        {
            shown.Kind switch { DiscoverKind.Movie => "Film", DiscoverKind.Anime => "Anime", _ => "Serie" }, shown.Year?.ToString(), shown.Minutes is { } minutes ? Formats.ShortDuration(minutes * 60d) : null,
            DiscoverTexts.Length(shown), shown.Rating is { } rating ? $"★ {rating:0.0}" : null, DiscoverTexts.When(shown) ?? shown.Note,
        }.OfType<string>().Concat(shown.Genres.Take(4));
        var info = Ui.Column(20,
            Ui.Flow(8, facts.Select((fact, index) => First(new Sticker(fact), index))),
            First(Buttons(shown), 3), _isRating ? Stars() : null,
            _message is null ? null : Ui.Text(_message, 15, FontWeight.Bold),
            string.IsNullOrEmpty(shown.Overview) ? null : First(new ThemedPanel(Ui.Text(shown.Overview, 15.5)).Limited(), 5)).Margin(Metrics.Edge, 22, Metrics.Edge, 0);
        var related = _details?.Related ?? [];
        var page = Ui.Scroll(Ui.Column(26, Header(shown), info,
            related.Count == 0 ? null : new DiscoverRowView(Client, model, new DiscoverRow("aehnlich", "Das könnte dir auch gefallen"), related, new Trackers.DiscoverPage(related)),
            Ui.Text(DiscoverTexts.Credit(model.Service), 12.5, FontWeight.SemiBold, 0.7).Margin(Metrics.Edge, 0, Metrics.Edge, 0)).Margin(0, 0, 0, 40));
        _hasEntered = true;
        return page;
    }

    private Control Buttons(DiscoverItem shown)
    {
        var isSaved = model.IsOnWatchlist(shown);
        return Ui.Flow(12,
            _found is { } found ? new ThemedButton("Auf deinem Server öffnen", true, () => Open(found), Symbols.Play)
                : _isSearching ? Ui.Row(10, new BusyRing(22), Ui.Text("Suche auf deinem Server …", 15, FontWeight.Bold)).Align(vertical: VerticalAlignment.Center)
                : App.Wishes.IsConnected ? new ThemedButton("Wünschen", true, () => Wish(shown), Symbols.Plus) : Ui.Label(Symbols.Info, "Nicht auf deinem Server"),
            model.IsConnected ? new ThemedButton(isSaved ? "Von der Merkliste nehmen" : "Auf die Merkliste", false,
                () => Work(() => model.SetWatchlist(shown, !isSaved), isSaved ? "Von der Merkliste genommen." : "Steht jetzt auf deiner Merkliste."), isSaved ? Symbols.Bookmark : Symbols.BookmarkLine) : null,
            model.IsConnected ? new ThemedButton(_stars is { } stars ? $"Bewertet: {stars}" : "Bewerten", _isRating, () =>
            {
                _isRating = !_isRating;
                Refresh();
            }, Symbols.Star) : null,
            model.IsConnected && model.Service == TrackerService.Trakt ? new ThemedButton("In die Bibliothek", false, () => Work(() => model.Collect(shown), "Steht jetzt in deiner Trakt-Bibliothek."), Symbols.Plus) : null,
            shown.Trailer is { } trailer ? new ThemedButton("Trailer", false, () => Launch(trailer), Symbols.Trailer) : null,
            shown.Link is { } link ? new ThemedButton($"Bei {model.Service} ansehen", false, () => Launch(link), Symbols.OpenOutside) : null,
            model.IsConnected ? null : new ThemedButton($"Bei {model.Service} anmelden", false, () => Open(new TrackerPage(Client, model.Service)), Symbols.PersonCheck));
    }

    /// <summary>Kennt der Dienst die Nummer bei TMDB, geht es direkt zum Titel. Sonst muss die Suche helfen, etwa bei Anime.</summary>
    private void Wish(DiscoverItem shown) => Open(shown.Ids.TryGetValue("tmdb", out var id) && int.TryParse(id, out var number)
        ? new WishDetailPage(Client, new WishItem
        {
            TmdbId = number, TvdbId = !shown.IsMovie && int.TryParse(shown.Ids.GetValueOrDefault("tvdb"), out var tvdb) ? tvdb : null, IsMovie = shown.IsMovie, Title = shown.Title, OtherTitle = shown.OtherTitle, Year = shown.Year, Poster = shown.Poster, Backdrop = shown.Backdrop, Overview = shown.Overview, Rating = shown.Rating,
        })
        : new WishListPage(Client, shown.Title));

    private Control Stars() => Ui.Flow(8, Enumerable.Range(1, 10).Select(value => new ThemedButton($"{value}", _stars == value, () => Work(async () =>
    {
        await model.Rate(Shown, value);
        (_stars, _isRating) = (value, false);
    }, $"Mit {value} von 10 bewertet.")).Named($"Mit {value} bewerten", showsTip: false)));

    private void Launch(string address)
    {
        if (Uri.TryCreate(address, UriKind.Absolute, out var url) && url.Scheme is "https" or "http") TopLevel.GetTopLevel(this)?.Launcher.LaunchUriAsync(url);
    }

    private Control Header(DiscoverItem shown)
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
        if (!_hasEntered) title.Entering(2, x: -50, y: 0);
        var border = new Border { Background = Theme.Outline.Brush(), Height = Theme.OutlineWidth, VerticalAlignment = VerticalAlignment.Bottom };
        var height = TopLevel.GetTopLevel(this)?.ClientSize.Height ?? 800;
        var header = Ui.Layers(picture, shade, title, border).Sized(height: Math.Clamp(height * 0.5, 260, 460));
        header.ClipToBounds = true;
        return header;
    }
}
