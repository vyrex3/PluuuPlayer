using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Views;

/// <summary>Eine Kategorie als ganze Seite: oben Reihen, darunter alle Titel mit Genre und Sortierung.</summary>
public sealed class CategoryPage : Page
{
    private readonly CategoryModel _model;
    private readonly ShelfList _shelves;
    private readonly StackPanel _head = new() { Spacing = 24 };
    private readonly Panel _state = new();
    private readonly PosterGrid _grid;
    private ScrollViewer? _scroll;

    public CategoryPage(JellyfinClient client, Category category) : base(client)
    {
        _model = App.Model(category, client);
        _shelves = new ShelfList(client);
        _grid = new PosterGrid(client) { Margin = new Thickness(Metrics.Edge, 0) };
        _grid.NearEnd += _model.LoadMore;
    }

    public override string Title => _model.Category.Title();

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        _model.HeadChanged += ShowHead;
        _model.ItemsChanged += ShowItems;
        App.LibraryChanged += Update;
        ShowItems();
        Update();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        _model.HeadChanged -= ShowHead;
        _model.ItemsChanged -= ShowItems;
        App.LibraryChanged -= Update;
    }

    private void Update() => _ = _model.Open(App.LibraryVersion);

    protected override Control Build()
    {
        _scroll ??= Ui.Scroll(Ui.Column(20, _head, _grid, _state).Margin(0, 6, 0, 40));
        (_scroll.Parent as Panel)?.Children.Remove(_scroll);
        ShowHead();
        ShowItems();
        return Ui.Layers(_scroll);
    }

    private void ShowHead()
    {
        _head.Children.Clear();
        var choice = _model.Choice;
        Control Chip(string title, string? genre) => new ThemedButton(title, choice.Genre == genre, () => _model.Show(choice with { Genre = genre }));
        _head.Children.Add(FilterBar.Row(choice, _model.Choices with { Genres = [] }, _model.Show,
            new ThemedButton("Suchen", false, () => Shell.Of(this)?.Search(_model.Category), Symbols.Search),
            _model.Category is Category.Movies or Category.Series ? new ShuffleButton(null, [_model.Category == Category.Series ? "Episode" : "Movie"]) : null));
        _head.Children.Add(new ScrollRow([Chip("Alle", null), .. _model.Genres.Select(genre => Chip(genre, genre))], 10).Margin(0, -22, 0, 0));
        if (!choice.IsFiltered) _head.Children.AddRange(_shelves.Rows(_model.Shelves));
        _head.Children.Add(new SectionTitle(choice.Genre ?? $"Alle {_model.Category.Title()}").Margin(Metrics.Edge, 0, Metrics.Edge, 0));
    }

    private void ShowItems()
    {
        _grid.SetItems(_model.Items);
        _state.Children.Clear();
        if (_model.Failure is { } failure) _state.Children.Add(new FailureView(failure, _model.LoadMore));
        else if (!_model.IsFinished) _state.Children.Add(new BusyRing().Margin(0, 20, 0, 20));
        else if (_model.Items.Count == 0) _state.Children.Add(new EmptyView(_model.Choice.Filter.IsActive ? FilterBar.Nothing : _model.Category == Category.Anime
            ? "Die App erkennt Anime am Genre oder Schlagwort „Anime“ oder an einer Mediathek mit „Anime“ im Namen."
            : "Hier gibt es auf dem Server noch nichts."));
    }
}

public static class Menus
{
    /// <summary>Aufklappende Auswahl mit einem Haken beim aktuellen Wert.</summary>
    public static MenuFlyout Choice<T>(IEnumerable<T> choices, T value, Func<T, string> title, Action<T> changed)
    {
        var menu = new MenuFlyout();
        foreach (var choice in choices)
        {
            var entry = new MenuItem { Header = title(choice), Icon = Equals(choice, value) ? Ui.Icon(Symbols.Check, 18) : null };
            entry.Click += (_, _) => changed(choice);
            menu.Items.Add(entry);
        }
        return menu;
    }
}

/// <summary>Grundlage für Seiten, die nur aus einem Raster bestehen.</summary>
public abstract class GridPage : Page
{
    private readonly PosterGrid _grid;
    private readonly Panel _state = new();
    private ScrollViewer? _scroll;
    private List<JellyfinItem> _items = [];
    private int _version = AppModel.Shared.LibraryVersion;
    private bool _isLoading;
    private bool _isFinished;
    private string? _failure;

    protected GridPage(JellyfinClient client) : base(client)
    {
        _grid = new PosterGrid(client) { Margin = new Thickness(Metrics.Edge, 6) };
        _grid.NearEnd += LoadMore;
    }

    protected abstract string EmptyMessage { get; }
    /// <summary>Knöpfe über dem Raster.</summary>
    protected virtual Control? Tools => null;
    /// <summary>Holt die nächsten Titel. Leer, wenn es keine mehr gibt.</summary>
    protected abstract Task<List<JellyfinItem>> Next(int count);

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        App.LibraryChanged += Update;
        if (_items.Count == 0) LoadMore();
        else Update();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        App.LibraryChanged -= Update;
    }

    /// <summary>Nach dem Anschauen stimmen die Häkchen wieder.</summary>
    private async void Update()
    {
        if (_version == App.LibraryVersion || _isLoading) return;
        _version = App.LibraryVersion;
        _isLoading = true;
        _items = await Client.WithFreshStates(_items);
        _isLoading = false;
        _grid.SetItems([.. _items]);
    }

    protected override Control Build()
    {
        _scroll ??= Ui.Scroll(Ui.Column(20, Tools?.Margin(Metrics.Edge, 6, Metrics.Edge, 0), _grid, _state).Margin(0, 0, 0, 40));
        (_scroll.Parent as Panel)?.Children.Remove(_scroll);
        ShowState();
        return Ui.Layers(_scroll);
    }

    private void ShowState()
    {
        _state.Children.Clear();
        if (_failure is not null) _state.Children.Add(new FailureView(_failure, LoadMore));
        else if (!_isFinished) _state.Children.Add(new BusyRing(_items.Count == 0 ? 52 : 36).Margin(0, 40, 0, 40));
        else if (_items.Count == 0) _state.Children.Add(new EmptyView(EmptyMessage));
    }

    private async void LoadMore()
    {
        if (_isLoading || _isFinished) return;
        (_isLoading, _failure) = (true, null);
        ShowState();
        try
        {
            var page = await Next(_items.Count);
            // Ändert sich die Mediathek beim Blättern, kann ein Titel doppelt kommen.
            var known = _items.Select(item => item.Id).ToHashSet();
            var fresh = page.Where(item => known.Add(item.Id)).ToList();
            _items.AddRange(fresh);
            _isFinished = fresh.Count == 0;
            _grid.SetItems([.. _items]);
        }
        catch (Exception error) { _failure = Formats.ErrorText(error); }
        _isLoading = false;
        ShowState();
    }
}

/// <summary>Sortierung und Filter über einer Liste.</summary>
internal static class FilterBar
{
    public const string Nothing = "Dazu passt hier nichts. Mit „Zurücksetzen“ siehst du wieder alles.";

    /// <param name="more">Weitere Knöpfe am Ende.</param>
    public static Control Row(ListChoice choice, FilterChoices choices, Action<ListChoice> changed, params Control?[] more)
    {
        var filter = choice.Filter;
        ThemedButton Button<T>(string title, string symbol, string purpose, bool isOn, IEnumerable<T> values, T value, Func<T, string> name, Action<T> chosen)
        {
            var button = new ThemedButton(title, isOn, symbol: symbol) { Flyout = Menus.Choice(values, value, name, chosen) };
            button.Named($"{purpose}: {title}");
            return button;
        }
        var sort = Button(choice.Sort.Title(), Symbols.Sort, "Sortieren nach", false, Enum.GetValues<TitleSort>(), choice.Sort, value => value.Title(), value => changed(choice with { Sort = value }));
        var reverse = new MenuItem { Header = "Umgekehrte Reihenfolge", Icon = choice.IsReversed ? Ui.Icon(Symbols.Check, 18) : null };
        reverse.Click += (_, _) => changed(choice with { IsReversed = !choice.IsReversed });
        ((MenuFlyout)sort.Flyout!).Items.Add(new Separator());
        ((MenuFlyout)sort.Flyout!).Items.Add(reverse);
        List<Control> row =
        [
            sort,
            Button(filter.Watched == WatchState.All ? "Gesehen?" : filter.Watched.Title(), Symbols.Eye, "Nach Stand filtern", filter.Watched != WatchState.All, WatchStates.All, filter.Watched,
                value => value.Title(), value => changed(choice with { Filter = filter with { Watched = value } })),
            new ThemedButton("Favoriten", filter.OnlyFavorites, () => changed(choice with { Filter = filter with { OnlyFavorites = !filter.OnlyFavorites } }), filter.OnlyFavorites ? Symbols.Heart : Symbols.HeartLine)
                .Named("Nur Favoriten"),
        ];
        if (choices.Genres.Count > 0)
            row.Add(Button(choice.Genre ?? "Genre", Symbols.Masks, "Nach Genre filtern", choice.Genre is not null, choices.Genres.Prepend(null), choice.Genre, value => value ?? "Alle", value => changed(choice with { Genre = value })));
        if (choices.Eras.Count > 0)
            row.Add(Button(filter.Era?.Title ?? "Jahr", Symbols.Calendar, "Nach Jahr filtern", filter.Era is not null, choices.Eras.Prepend<Era?>(null), filter.Era, value => value?.Title ?? "Alle",
                value => changed(choice with { Filter = filter with { Era = value } })));
        if (choices.Ratings.Count > 0)
            row.Add(Button(filter.Rating ?? "Altersfreigabe", Symbols.People, "Nach Altersfreigabe filtern", filter.Rating is not null, choices.Ratings.Prepend(null), filter.Rating, value => value ?? "Alle",
                value => changed(choice with { Filter = filter with { Rating = value } })));
        if (filter.IsActive || choices.Genres.Count > 0 && choice.Genre is not null)
            row.Add(new ThemedButton("Zurücksetzen", false, () => changed(choice with { Filter = new TitleFilter(), Genre = choices.Genres.Count > 0 ? null : choice.Genre }), Symbols.Close));
        return new ScrollRow(row.Concat(more.OfType<Control>()), 10);
    }
}

/// <summary>Raster mit allen Titeln einer Mediathek, Sammlung oder Wiedergabeliste.</summary>
public sealed class FolderPage : Page
{
    private readonly FolderModel _model;
    private readonly StackPanel _head = new() { Spacing = 12 };
    private readonly Panel _state = new();
    private readonly PosterGrid _grid;
    private ScrollViewer? _scroll;

    public FolderPage(JellyfinClient client, JellyfinItem folder) : base(client)
    {
        _model = new FolderModel(client, folder);
        _grid = new PosterGrid(client) { Margin = new Thickness(Metrics.Edge, 0) };
        _grid.NearEnd += _model.LoadMore;
        _model.HeadChanged += ShowHead;
        _model.ItemsChanged += ShowItems;
    }

    public override string Title => _model.Parent.Title;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        App.LibraryChanged += Update;
        Update();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        App.LibraryChanged -= Update;
    }

    private void Update() => _ = _model.Open(App.LibraryVersion);

    protected override Control Build()
    {
        _scroll ??= Ui.Scroll(Ui.Column(16, _head, _grid, _state).Margin(0, 6, 0, 40));
        (_scroll.Parent as Panel)?.Children.Remove(_scroll);
        ShowHead();
        ShowItems();
        return Ui.Layers(_scroll);
    }

    private void ShowHead()
    {
        _head.Children.Clear();
        var folder = _model.Parent;
        // Sammlungen und Wiedergabelisten spielt man als Ganzes, Mediatheken nicht.
        var isList = folder.IsPlaylist || folder.Type == "BoxSet";
        if (isList)
        {
            var playable = _model.Items.Where(item => item.IsPlayable).ToList();
            _head.Children.Add(Ui.Flow(12,
                playable.Count == 0 ? null : new ThemedButton("Alle abspielen", true, () => App.PlayAll(playable), Symbols.Play),
                playable.Count == 0 ? null : new ThemedButton("Zufällig", false, () => App.PlayAll([.. playable.Shuffle()]), Symbols.Wand),
                new FavoriteButton(Client, folder)).Margin(Metrics.Edge, 0, Metrics.Edge, 0));
        }
        if (!folder.IsPlaylist) _head.Children.Add(FilterBar.Row(_model.Choice, _model.Choices, _model.Show, isList ? null : new ShuffleButton(folder.Id, ["Movie", "Episode", "Video"])));
    }

    private void ShowItems()
    {
        _grid.SetItems(_model.Items);
        _state.Children.Clear();
        if (_model.Failure is { } failure) _state.Children.Add(new FailureView(failure, _model.LoadMore));
        else if (!_model.IsFinished) _state.Children.Add(new BusyRing(_model.Items.Count == 0 ? 52 : 36).Margin(0, 40, 0, 40));
        else if (_model.Items.Count == 0) _state.Children.Add(new EmptyView(_model.Choice.IsFiltered ? FilterBar.Nothing : "Dieser Ordner ist leer."));
    }
}

/// <summary>Alles mit einem Herz, dazu die Playlists und Sammlungen des Servers.</summary>
public sealed class FavoritesPage(JellyfinClient client) : Page(client)
{
    private readonly ShelfList _shelves = new(client);
    private List<Shelf>? _found;
    private string? _failure;
    private int? _version;
    private ScrollViewer? _scroll;

    public override string Title => "Favoriten";

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        App.LibraryChanged += Update;
        Update();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        App.LibraryChanged -= Update;
    }

    private void Update()
    {
        if (_version != App.LibraryVersion) Load();
    }

    private async void Load()
    {
        var version = App.LibraryVersion;
        (_version, _failure) = (version, null);
        try
        {
            var found = await FavoriteShelves.Load(Client);
            // Inzwischen fragt schon ein neuerer Aufruf.
            if (version != _version) return;
            _found = found;
        }
        catch (Exception error)
        {
            if (version != _version) return;
            _failure = Formats.ErrorText(error);
            // Beim nächsten Öffnen noch einmal versuchen.
            _version = null;
        }
        Refresh();
    }

    protected override Control Build()
    {
        if (_found is null) return _failure is null ? new BusyMascot() : new FailureView(_failure, Load);
        if (_found.Count == 0) return new MascotMessage("Noch keine Favoriten", "Klick mit der rechten Maustaste auf ein Plakat oder drück auf der Seite eines Films das Herz.");
        var offset = _scroll?.Offset ?? default;
        if (_scroll?.Content is Panel old) old.Children.Clear();
        var list = Ui.Column(26, _shelves.Rows(_found).ToArray()).Margin(0, 6, 0, 40);
        var scroll = _scroll = Ui.Scroll(list);
        scroll.AttachedToVisualTree += (_, _) => Dispatcher.UIThread.Post(() => scroll.Offset = offset, DispatcherPriority.Loaded);
        return scroll;
    }
}

/// <summary>Alle Titel eines Genres, die besten zuerst.</summary>
public sealed class GenrePage(JellyfinClient client, string genre) : GridPage(client)
{
    private readonly TitlePager _pager = new([new TitleQuery(["Movie", "Series"], Genre: genre, Sort: TitleSort.Rating)]);

    public override string Title => genre;
    protected override string EmptyMessage => "Zu diesem Genre gibt es auf dem Server nichts.";
    protected override Task<List<JellyfinItem>> Next(int count) => _pager.Next((query, start, limit) => Client.Titles(query, start, limit));
}

/// <summary>Alles auf dem Server, in dem jemand mitspielt.</summary>
public sealed class PersonPage(JellyfinClient client, JellyfinPerson person) : GridPage(client)
{
    public override string Title => person.Name ?? "Person";
    protected override string EmptyMessage => $"Auf dem Server gibt es nichts weiter mit {person.Name ?? "dieser Person"}.";
    protected override async Task<List<JellyfinItem>> Next(int count) => count > 0 ? [] : await Client.Titles(person);
}

/// <summary>Die Mediatheken so, wie sie auf dem Server angelegt sind.</summary>
public sealed class FoldersPage(JellyfinClient client) : Page(client)
{
    private List<JellyfinItem>? _libraries;
    private string? _failure;

    public override string Title => "Ordner";

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        if (_libraries is null) Load();
    }

    private async void Load()
    {
        _failure = null;
        try { _libraries = (await Client.Libraries()).Where(library => library.IsVideoLibrary).ToList(); }
        catch (Exception error) { _failure = Formats.ErrorText(error); }
        Refresh();
    }

    protected override Control Build()
    {
        if (_failure is not null) return new FailureView(_failure, Load);
        if (_libraries is null) return new BusyMascot();
        return Ui.Scroll(new AdaptiveGrid(260, Metrics.Spacing + 4, _libraries.Select((library, index) => new LibraryCard(Client, library, index, () => Open(library))))
            .Margin(Metrics.Edge, 8, Metrics.Edge, 40));
    }
}

/// <summary>Raster, das so viele Spalten zeigt, wie nebeneinander passen.</summary>
internal sealed class AdaptiveGrid : Panel
{
    private readonly double _smallest;
    private readonly double _spacing;

    public AdaptiveGrid(double smallest, double spacing, IEnumerable<Control> children)
    {
        (_smallest, _spacing) = (smallest, spacing);
        Children.AddRange(children);
    }

    private (int Columns, double Width) Split(double width)
    {
        var columns = Math.Max((int)((width + _spacing) / (_smallest + _spacing)), 1);
        return (columns, (width - (columns - 1) * _spacing) / columns);
    }

    protected override Size MeasureOverride(Size available)
    {
        var (columns, width) = Split(available.Width);
        foreach (var child in Children) child.Measure(new Size(width, double.PositiveInfinity));
        var height = Children.Chunk(columns).Sum(row => row.Max(child => child.DesiredSize.Height) + _spacing);
        return new Size(available.Width, Math.Max(height - _spacing, 0));
    }

    protected override Size ArrangeOverride(Size final)
    {
        var (columns, width) = Split(final.Width);
        double y = 0;
        foreach (var row in Children.Chunk(columns))
        {
            var height = row.Max(child => child.DesiredSize.Height);
            for (var column = 0; column < row.Length; column++) row[column].Arrange(new Rect(column * (width + _spacing), y, width, height));
            y += height + _spacing;
        }
        return final;
    }
}

internal sealed class LibraryCard(JellyfinClient client, JellyfinItem library, int number, Action open) : View
{
    private List<JellyfinItem>? _posters;
    private bool _hasStarted;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        if (_hasStarted || client.ImageUrl(library, ImageShape.Landscape, 1) is not null) return;
        _hasStarted = true;
        Load();
    }

    /// <summary>Hat eine Mediathek kein eigenes Bild, zeigt ihre Kachel Plakate daraus.</summary>
    private async void Load()
    {
        try { _posters = (await client.Titles(library, limit: 8)).Items.Where(item => client.ImageUrl(item, ImageShape.Poster, 1) is not null).Take(3).ToList(); }
        catch (JellyfinException) { _posters = []; }
        Refresh();
    }

    protected override Control Build()
    {
        var url = client.ImageUrl(library, ImageShape.Landscape, 700);
        return Ui.Column(8,
            new SquishButton(new Ratio(new ThemedFrame(url is null ? Fan() : new RemoteImage(url, 700)), 16d / 9), open).Named(library.Title, showsTip: false),
            Ui.Text(library.Title, 14, FontWeight.ExtraBold, lines: 1));
    }

    /// <summary>Bis zu drei Plakate, aufgefächert wie Spielkarten.</summary>
    private Control Fan()
    {
        var background = new[] { Colors.Highlight, Colors.Accent, Colors.Surface }[number % 3].Brush;
        var shown = _posters ?? [];
        if (shown.Count == 0) return new Border { Background = background, Child = new ThemedFigure { Margin = new Thickness(12), Opacity = _posters is null ? 0.4 : 1 } };
        var cards = shown.Select((item, index) =>
        {
            var position = index - (shown.Count - 1) / 2d;
            return new Border
            {
                Width = 92, Height = 138, CornerRadius = new CornerRadius(8), ClipToBounds = true, BorderBrush = Theme.Outline.Brush(), BorderThickness = new Thickness(2),
                Child = new RemoteImage(client.ImageUrl(item, ImageShape.Poster, 400), 400),
                RenderTransform = new TransformGroup { Children = { new RotateTransform(position * 11), new TranslateTransform(position * 70, 22 + 8 * Math.Abs(position)) } },
            }.Center();
        });
        return new Border { Background = background, ClipToBounds = true, Child = Ui.Layers(cards) };
    }
}
