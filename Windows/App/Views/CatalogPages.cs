using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Layout;
using Avalonia.Media;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Views;

internal static class CatalogTexts
{
    /// <summary>Nur, was wirklich bekannt ist. Steht der Titel noch nicht in Jellyfin, ist über seine Quelle nichts bekannt.</summary>
    public static string State(CatalogItem item) => item.Library == "checked" ? "In deiner Bibliothek" : "Quelle noch ungeprüft";
}

/// <summary>Plakat eines Titels aus dem Katalog.</summary>
public sealed class CatalogCard : View
{
    private readonly JellyfinClient _client;
    private readonly CatalogItem _item;
    private readonly CatalogPlace? _place;
    private bool _hasEntered;

    public CatalogCard(JellyfinClient client, CatalogItem item, double width = double.NaN, CatalogPlace? place = null)
    {
        (_client, _item, Width, _place) = (client, item, width, place);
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
        if (_item.Library == "checked") picture.Children.Add(new Border
        {
            Background = Avalonia.Media.Colors.Black.Brush(0.78), CornerRadius = new CornerRadius(7), Padding = new Thickness(7, 3),
            Child = new TextBlock { Text = "In deiner Bibliothek", FontSize = 11, FontWeight = FontWeight.Bold, Foreground = Brushes.White, TextWrapping = TextWrapping.Wrap },
        }.Align(HorizontalAlignment.Left, VerticalAlignment.Top).Margin(8, 8, 8, 0));
        var facts = string.Join(" · ", new[] { _item.Rating is { } rating ? $"★ {rating:0.0}" : null, _item.Year?.ToString(), _item.IsMovie ? "Film" : _item.IsAnime ? "Anime" : "Serie" }.OfType<string>());
        var button = new SquishButton(new Ratio(new ThemedFrame(picture), 2d / 3), () => Shell.Of(this)?.Push(new CatalogPage(_client, _item, _place)), lifts: true)
            .Named(string.Join(", ", new[] { _item.Title, _item.Year?.ToString(), "entdecken" }.OfType<string>()), showsTip: false);
        return Ui.Column(8, button, Ui.Column(1, Ui.Text(_item.Title, 13.5, FontWeight.ExtraBold, lines: 1), Ui.Text(facts, 12, FontWeight.SemiBold, 0.75, lines: 1)));
    }
}

/// <summary>Überschrift und darunter eine Reihe aus dem Katalog.</summary>
internal sealed class CatalogRowView : StackPanel
{
    public CatalogRowView(JellyfinClient client, string title, IReadOnlyList<CatalogItem> items, Action? more = null, CatalogPlace? place = null)
    {
        Spacing = 4;
        const double width = Metrics.PosterWidth;
        Children.Add(Ui.Row(14, new SectionTitle(title), more is null ? null : new SquishButton(Ui.Row(4, Ui.Text("Alle", 14, FontWeight.Bold), Ui.Icon(Symbols.ChevronRight, 18)), more)
            .Named($"Alle anzeigen: {title}", showsTip: false).Align(vertical: VerticalAlignment.Center)).Margin(Metrics.Edge, 0, Metrics.Edge, 0));
        Children.Add(new ScrollRow(new CardStrip(items.Count, new Size(width, ItemCard.HeightOf(ImageShape.Poster, width)),
            (index, order) => new CatalogCard(client, items[index], width, place) { Order = order ?? 0, Enters = order is not null }), arrowOffset: ItemCard.CaptionHeight));
    }
}

/// <summary>Eine ganze Reihe oder alle Treffer einer Suche als Raster. Lädt beim Scrollen nach.</summary>
public sealed class CatalogListPage : Page
{
    private sealed class Grid(JellyfinClient client) : TileGrid<CatalogItem>((item, order) => new CatalogCard(client, item) { Order = order }, item => (item.Key, item.Library));

    private readonly Func<int, Task<JellyfinKit.CatalogPage>> _load;
    private readonly Grid _grid;
    private readonly Panel _state = new();
    private readonly List<CatalogItem> _items = [];
    private ScrollViewer? _scroll;
    private int _page;
    private bool _isLoading, _isFinished;
    private string? _failure;

    public override string Title { get; }

    public CatalogListPage(JellyfinClient client, string title, Func<int, Task<JellyfinKit.CatalogPage>> load) : base(client)
    {
        (Title, _load) = (title, load);
        _grid = new Grid(client) { Margin = new Thickness(Metrics.Edge, 6) };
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
        else if (_items.Count == 0) _state.Children.Add(new EmptyView("Hier gibt es gerade nichts."));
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
        catch (CatalogException error) { _failure = error.Message; }
        catch (OperationCanceledException) { _failure = "Die erweiterte Suche ist ausgeschaltet."; }
        _isLoading = false;
        ShowState();
    }
}

/// <summary>Ein Titel aus dem Katalog mit allem, was darüber bekannt ist. „Abspielen“ sucht erst dann eine Quelle.</summary>
/// <param name="place">Folge, nach der gesucht wurde.</param>
public sealed class CatalogPage(JellyfinClient client, CatalogItem item, CatalogPlace? place = null) : Page(client)
{
    private readonly Dictionary<int, List<CatalogEpisode>> _episodes = [];
    private readonly Dictionary<int, string> _missed = [];
    private CatalogItem? _details;
    private int? _season = place?.Season;
    private string? _failure;
    private bool _hasStarted, _hasEntered;
    private ScrollViewer? _scroll;

    public override string Title => item.Title;
    public override bool BleedsToTop => true;
    private CatalogItem Shown => _details ?? item;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        App.LibraryChanged += Reload;
        if (_hasStarted) return;
        _hasStarted = true;
        Load();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        App.LibraryChanged -= Reload;
    }

    private void Reload()
    {
        if (App.Catalog.IsOn) Load();
    }

    private async void Load()
    {
        _failure = null;
        try { _details = await App.Catalog.Details(item); }
        catch (CatalogException error) { _failure = error.Message; }
        catch (OperationCanceledException) { return; }
        Refresh();
        if (item.IsMovie || Shown.Seasons.Count == 0) return;
        Select(_season is { } wanted && Shown.Seasons.Any(season => season.Number == wanted) ? wanted : (Shown.Seasons.FirstOrDefault(season => season.Number > 0) ?? Shown.Seasons[0]).Number);
    }

    private async void Select(int season)
    {
        _season = season;
        _missed.Remove(season);
        Refresh();
        if (_episodes.ContainsKey(season)) return;
        try { _episodes[season] = await App.Catalog.Episodes(item.TmdbId, season); }
        catch (CatalogException error) { _missed[season] = error.Message; }
        catch (OperationCanceledException) { return; }
        if (_season == season) Refresh();
    }

    private void Play(CatalogEpisode? episode = null) => _ = App.Catalog.Play(Shown, episode?.Season, episode?.Episode);

    protected override Control Build()
    {
        var offset = _scroll?.Offset ?? default;
        var shown = Shown;
        T First<T>(T control, int order) where T : Control => _hasEntered ? control : control.Entering(order);
        var facts = new[]
        {
            shown.IsMovie ? "Film" : shown.IsAnime ? "Anime" : "Serie", shown.Year?.ToString(), shown.Runtime is { } minutes ? Formats.ShortDuration(minutes * 60) : null, shown.Age is { } age ? $"FSK {age}" : null,
            shown.Rating is { } rating ? $"★ {rating:0.0}" : null, CatalogTexts.State(shown),
        }.OfType<string>().Concat(shown.Genres.Take(4));
        // Zu welcher Folge der Knopf oben führt, wenn jemand gleich nach ihr gesucht hat.
        var wanted = place is null ? null : _episodes.GetValueOrDefault(place.Season)?.FirstOrDefault(episode => episode.Episode == place.Episode);
        var info = Ui.Column(20,
            Ui.Flow(8, facts.Select((fact, index) => First(new Sticker(fact), index))),
            First(Ui.Flow(12,
                shown.IsMovie ? new ThemedButton("Abspielen", true, () => Play(), Symbols.Play) : wanted is null ? null : new ThemedButton($"S{wanted.Season} E{wanted.Episode} abspielen", true, () => Play(wanted), Symbols.Play),
                Uri.TryCreate(shown.Trailer, UriKind.Absolute, out var trailer) && trailer.Scheme == "https" ? new ThemedButton("Trailer", false, () => TopLevel.GetTopLevel(this)?.Launcher.LaunchUriAsync(trailer), Symbols.Trailer) : null), 3),
            string.IsNullOrEmpty(shown.Overview) ? null : First(new ThemedPanel(Ui.Text(shown.Overview, 15.5)).Limited(), 5),
            _failure is null ? null : new FailureView(_failure, Load),
            shown.Seasons.Count == 0 ? _details is null && _failure is null ? new BusyRing() : null : Seasons(shown)).Margin(Metrics.Edge, 22, Metrics.Edge, 0);
        var scroll = _scroll = Ui.Scroll(Ui.Column(26, Header(shown), info,
            shown.Cast.Count == 0 ? null : new CatalogCast(shown.Cast),
            shown.Similar.Count == 0 ? null : new CatalogRowView(Client, Theme.Spec.Words.Similar, shown.Similar)).Margin(0, 0, 0, 40));
        _hasEntered = true;
        scroll.AttachedToVisualTree += (_, _) => Avalonia.Threading.Dispatcher.UIThread.Post(() => scroll.Offset = offset, Avalonia.Threading.DispatcherPriority.Loaded);
        return scroll;
    }

    private Control Seasons(CatalogItem shown)
    {
        var season = _season ?? shown.Seasons[0].Number;
        var episodes = _episodes.GetValueOrDefault(season);
        return Ui.Column(18,
            new SectionTitle(episodes is null ? $"Staffel {season}" : $"{(season == 0 ? "Extras" : $"Staffel {season}")} · {episodes.Count} {(episodes.Count == 1 ? "Folge" : "Folgen")}"),
            shown.Seasons.Count < 2 ? null : Ui.Flow(12, shown.Seasons.Select(other => new ThemedButton(other.Title, other.Number == season, () => Select(other.Number)))),
            _missed.TryGetValue(season, out var problem) ? new FailureView(problem, () => Select(season)) : episodes is null ? new BusyRing().Margin(0, 20, 0, 20)
                : Ui.Column(14, episodes.Select(episode => new CatalogEpisodeRow(episode, episode.Season == place?.Season && episode.Episode == place.Episode, () => Play(episode)))).Within(1000));
    }

    private Control Header(CatalogItem shown)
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
            shown.OriginalTitle is { } other && other != shown.Title ? new Lettering(() => Ui.Text(other, 17, FontWeight.ExtraBold, lines: 1)) : null)
            .Align(HorizontalAlignment.Left, VerticalAlignment.Bottom).Margin(Metrics.Edge, 0, Metrics.Edge, 20);
        var border = new Border { Background = Theme.Outline.Brush(), Height = Theme.OutlineWidth, VerticalAlignment = VerticalAlignment.Bottom };
        var height = TopLevel.GetTopLevel(this)?.ClientSize.Height ?? 800;
        var header = Ui.Layers(picture, shade, title, border).Sized(height: Math.Clamp(height * 0.5, 260, 460));
        header.ClipToBounds = true;
        return header;
    }
}

internal sealed class CatalogEpisodeRow(CatalogEpisode episode, bool isWanted, Action play) : View
{
    protected override Control Build()
    {
        var title = $"{episode.Episode}. {episode.Title}";
        var isUpcoming = episode.IsUpcoming(DateTime.Today);
        var date = DateTime.TryParse(episode.Date, System.Globalization.CultureInfo.InvariantCulture, out var aired) ? isUpcoming ? $"Ab {aired:d. MMMM yyyy}" : $"{aired:d. MMMM yyyy}" : null;
        var details = string.Join(" · ", new[] { date, episode.Rating is { } rating ? $"★ {rating:0.0}" : null, isWanted ? "Gesucht" : null }.OfType<string>());
        var thumbnail = new Border
        {
            Width = Metrics.EpisodeWidth, Height = Metrics.EpisodeWidth * 9 / 16, CornerRadius = new CornerRadius(8), ClipToBounds = true,
            Child = Ui.Layers(new RemoteImage(episode.Picture, 400), isUpcoming ? null : new PlayBadge()),
        };
        var row = new SquishButton(Ui.Columns("Auto,*", 16, thumbnail, Ui.Column(4, Ui.Text(title, 16, FontWeight.ExtraBold, lines: 2),
            details.Length == 0 ? null : Ui.Text(details, 12.5, FontWeight.SemiBold, 0.75),
            string.IsNullOrEmpty(episode.Overview) ? null : Ui.Text(episode.Overview, 13, opacity: 0.85, lines: 2)).Align(vertical: VerticalAlignment.Center)), play, 1)
        { IsEnabled = !isUpcoming }.Named($"{title} abspielen", showsTip: false);
        var box = new Border { Background = Colors.Surface.Brush, Padding = new Thickness(10, 10, 10, Theme.Spec.Frame == FrameKind.Drip ? 20 : 10), Child = row, Opacity = isUpcoming ? 0.6 : 1 };
        TextElement.SetForeground(box, Colors.Surface.Text.Brush());
        return new ThemedFrame(box);
    }
}

/// <summary>Schauspieler aus dem Katalog. Anders als in der Bibliothek führen sie nirgends hin.</summary>
internal sealed class CatalogCast(IReadOnlyList<CatalogPerson> people) : View
{
    protected override Control Build() => Ui.Column(4, new SectionTitle(Theme.Spec.Words.Cast).Margin(Metrics.Edge, 0, Metrics.Edge, 0), new ScrollRow(people.Select(person =>
    {
        TextBlock Line(string? text, double size, FontWeight weight, double opacity)
        {
            var block = Ui.Text(text, size, weight, opacity, lines: 2);
            block.TextAlignment = TextAlignment.Center;
            return block;
        }
        var portrait = new Border
        {
            Width = Metrics.PersonWidth, Height = Metrics.PersonWidth, CornerRadius = new CornerRadius(Metrics.PersonWidth / 2), ClipToBounds = true, Background = Colors.Surface.Brush,
            BorderBrush = Theme.Outline.Brush(), BorderThickness = new Thickness(Theme.HasThickOutlines ? 3 : 1.5),
            Child = person.Picture is null ? Ui.Icon(Symbols.Person, 48, Colors.Accent.Brush).Center() : new RemoteImage(person.Picture, 240, showsFigure: false),
        }.Align(HorizontalAlignment.Center);
        return (Control)Ui.Column(5, portrait, Line(person.Name, 13, FontWeight.ExtraBold, 1), string.IsNullOrEmpty(person.Role) ? null : Line(person.Role, 12, FontWeight.SemiBold, 0.75)).Sized(Metrics.PersonWidth + 24);
    }), Metrics.Spacing, arrowOffset: 36));
}

/// <summary>Zeigt, was der Server gerade tut, bis der Film von selbst startet.</summary>
internal sealed class CatalogSearchSheet : View
{
    private readonly CatalogSearch _search;
    private readonly Action _close, _again;

    public CatalogSearchSheet(CatalogSearch search, Action close, Action again)
    {
        (_search, _close, _again) = (search, close, again);
        this.Center();
        MaxWidth = 480;
        Margin = new Thickness(24);
        _search.Changed += SearchChanged;
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        _search.Changed -= SearchChanged;
        // Wer das Fenster schließt, wartet nicht mehr.
        if (!_search.IsOver) _search.Cancel();
    }

    private void SearchChanged()
    {
        if (_search is { IsOver: true, Failure: null }) _close();
        else Refresh();
    }

    protected override Control Build()
    {
        var (item, target) = (_search.Item, _search.Target);
        var title = target.Episode is { } episode ? $"{item.Title} · S{target.Season} E{episode}" : item.Title;
        return new ThemedPanel(Ui.Column(18, Ui.Text(title, 21, FontWeight.Black, lines: 2),
            _search.Failure is { } failure ? Ui.Text(failure, 15) : Ui.Row(14, new BusyRing(30), Ui.Text(_search.Text, 16, FontWeight.Bold).Align(vertical: VerticalAlignment.Center)),
            _search.Failure is null ? Ui.Text("Das kann ein paar Minuten dauern. Der Film startet von selbst.", 13.5, FontWeight.SemiBold, 0.75) : null,
            _search.Failure is null ? new ThemedButton("Abbrechen", false, _close).FocusWhenShown()
                : Ui.Flow(12, new ThemedButton("Schließen", true, _close).FocusWhenShown(), new ThemedButton("Noch einmal versuchen", false, _again))), 24);
    }
}

/// <summary>Adresse der Servererweiterung. Meistens findet die App sie von selbst.</summary>
public sealed class CatalogConnectPage(JellyfinClient client) : Page(client)
{
    private readonly TextBox _address = new TextBox { PlaceholderText = "Leer: neben Jellyfin, Anschluss 8790", MinHeight = 40, VerticalContentAlignment = VerticalAlignment.Center }.Named("Adresse der Servererweiterung", showsTip: false);
    private string? _problem;

    public override string Title => "Servererweiterung";

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        _address.Text = App.Catalog.Address;
        App.Catalog.Changed += Refresh;
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        App.Catalog.Changed -= Refresh;
    }

    protected override Control Build()
    {
        (_address.Parent as Decorator)?.Child = null;
        var catalog = App.Catalog;
        return Ui.Scroll(Form.Page(Form.Section("Pluuu Entdecken", "Die Erweiterung läuft auf demselben Rechner wie Jellyfin. Die App meldet sich dort mit deinem Jellyfin-Konto an, deshalb nimmt sie keine anderen Rechner an.",
            catalog.IsReachable == true ? Form.Message(Symbols.CheckCircle, "Verbunden") : catalog.Failure is { } failure ? Form.Message(Symbols.Warning, failure) : Form.Message(Symbols.Info, "Wird geprüft …"),
            new Border { Child = _address },
            _problem is null ? null : Form.Message(Symbols.Warning, _problem),
            new ThemedButton("Übernehmen und prüfen", true, () =>
            {
                _problem = CatalogClient.Locate(Client.BaseUrl, _address.Text) is null ? "Diese Adresse gehört nicht zu deinem Jellyfin-Server, oder sie ist nicht verschlüsselt." : null;
                if (_problem is null)
                {
                    catalog.SetAddress(_address.Text);
                    _ = catalog.Load(isForced: true);
                }
                Refresh();
            }).Margin(0, 8, 0, 10))));
    }
}
