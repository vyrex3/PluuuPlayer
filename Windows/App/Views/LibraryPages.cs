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
        var sort = new ThemedButton(_model.Sort.Title(), symbol: Symbols.Sort);
        sort.Flyout = Menus.Choice(Enum.GetValues<TitleSort>(), _model.Sort, choice => choice.Title(), choice => _model.Show(_model.Genre, choice));
        sort.Named("Sortieren nach");
        Control Chip(string title, string? genre) => new ThemedButton(title, _model.Genre == genre, () => _model.Show(genre, _model.Sort));
        _head.Children.Add(new ScrollRow([sort, Chip("Alle", null), .. _model.Genres.Select(genre => Chip(genre, genre))], 10));
        if (_model.Genre is null) _head.Children.AddRange(_shelves.Rows(_model.Shelves));
        _head.Children.Add(new SectionTitle(_model.Genre ?? $"Alle {_model.Category.Title()}").Margin(Metrics.Edge, 0, Metrics.Edge, 0));
    }

    private void ShowItems()
    {
        _grid.SetItems(_model.Items);
        _state.Children.Clear();
        if (_model.Failure is { } failure) _state.Children.Add(new FailureView(failure, _model.LoadMore));
        else if (!_model.IsFinished) _state.Children.Add(new BusyRing().Margin(0, 20, 0, 20));
        else if (_model.Items.Count == 0) _state.Children.Add(new EmptyView(_model.Category == Category.Anime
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

/// <summary>Raster mit allen Titeln einer Mediathek oder Sammlung.</summary>
public sealed class FolderPage(JellyfinClient client, JellyfinItem folder) : GridPage(client)
{
    public override string Title => folder.Title;
    protected override string EmptyMessage => "Dieser Ordner ist leer.";
    protected override async Task<List<JellyfinItem>> Next(int count) => (await Client.Titles(folder, count)).Items;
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

/// <summary>Senderliste. Ein Klick schaltet ein, das Info-Zeichen zeigt, was danach kommt.</summary>
public sealed class LiveTvPage : Page
{
    private readonly LiveModel _model;
    private readonly DispatcherTimer _clock;

    public LiveTvPage(JellyfinClient client) : base(client)
    {
        _model = App.Live(client);
        // Einmal pro Minute rücken die Balken der laufenden Sendungen weiter.
        _clock = new DispatcherTimer(TimeSpan.FromMinutes(1), DispatcherPriority.Background, (_, _) =>
        {
            if (!IsEffectivelyVisible) return;
            Refresh();
            _ = _model.Open();
        });
    }

    public override string Title => "Live-TV";

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        _model.Changed += Refresh;
        _clock.Start();
        _ = _model.Open();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        _model.Changed -= Refresh;
        _clock.Stop();
    }

    private Vector _offset;

    protected override Control Build()
    {
        if (_model.Failure is { } failure) return new FailureView(failure, () => _ = _model.Open());
        if (_model.Channels is not { } channels) return new BusyMascot();
        if (channels.Count == 0)
            return new MascotMessage("Keine Sender", "Auf deinem Server ist noch kein Live-TV eingerichtet. Das geht in Jellyfin im Dashboard unter „Live-TV“.");
        var scroll = Ui.Scroll(new AdaptiveGrid(360, 16, channels.Select(channel => new ChannelRow(Client, channel, () => Open(channel)))).Margin(Metrics.Edge, 8, Metrics.Edge, 40));
        var offset = _offset;
        scroll.ScrollChanged += (_, _) => _offset = scroll.Offset;
        scroll.AttachedToVisualTree += (_, _) => Dispatcher.UIThread.Post(() => scroll.Offset = offset, DispatcherPriority.Loaded);
        return scroll;
    }
}

internal sealed class ChannelRow(JellyfinClient client, JellyfinItem channel, Action open) : View
{
    protected override Control Build()
    {
        var program = channel.CurrentProgram;
        var progress = program?.Progress(DateTimeOffset.Now);
        var play = new SquishButton(Ui.Columns("Auto,*", 14, new ChannelLogo(client, channel).Sized(84, 62), Ui.Column(4,
            Ui.Text(string.Join(" · ", new[] { channel.ChannelNumber, channel.Title }.OfType<string>()), 12.5, FontWeight.Bold, 0.75, lines: 1),
            Ui.Text(program?.Title ?? "Keine Programmdaten", 15.5, FontWeight.ExtraBold, lines: 2),
            progress is not { } value ? null : Ui.Columns("*,Auto", 8, new ProgressLine(value, 5).Align(vertical: VerticalAlignment.Center),
                Ui.Text($"bis {Formats.Clock(program!.End)}", 11.5, FontWeight.SemiBold))).Align(vertical: VerticalAlignment.Center)),
            () => AppModel.Shared.Play(channel), 1).Named($"{channel.Title} einschalten", showsTip: false);
        var info = new SquishButton(Ui.Icon(Symbols.Info, 24).Center().Margin(8, 8, 8, 8), open).Named($"Programm von {channel.Title}");
        var box = new Border
        {
            Background = Colors.Surface.Brush, Padding = new Thickness(10, 10, 6, Theme.Spec.Frame == FrameKind.Drip ? 20 : 10), Child = Ui.Columns("*,Auto", 4, play, info),
        };
        TextElement.SetForeground(box, Colors.Surface.Text.Brush());
        return new ThemedFrame(box);
    }
}

/// <summary>Senderlogos sind verschieden breit und oft durchsichtig. Ein heller Grund macht jedes davon sichtbar.</summary>
internal sealed class ChannelLogo : Border
{
    public ChannelLogo(JellyfinClient client, JellyfinItem channel)
    {
        Background = Color.FromRgb(237, 237, 237).Brush();
        CornerRadius = new CornerRadius(8);
        ClipToBounds = true;
        var url = client.ImageUrl(channel, ImageShape.Poster, 240);
        var letters = Ui.Text(channel.Title.Length > 3 ? channel.Title[..3].ToUpper() : channel.Title.ToUpper(), 17, FontWeight.Black, 0.7);
        letters.Foreground = Brushes.Black;
        Child = url is null ? letters.Center() : new RemoteImage(url, 400, fits: true) { Margin = new Thickness(7) };
    }
}

/// <summary>Programm eines Senders: jetzt und danach.</summary>
public sealed class ChannelPage(JellyfinClient client, JellyfinItem channel) : Page(client)
{
    private List<LiveProgram>? _programs;
    private string? _failure;

    public override string Title => channel.Title;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        if (_programs is null) Load();
    }

    private async void Load()
    {
        try { _programs = await Client.Programs(channel.Id); }
        catch (Exception error) { _failure = Formats.ErrorText(error); }
        Refresh();
    }

    protected override Control Build() => Ui.Scroll(Ui.Column(16,
    [
        Ui.Row(18, new ChannelLogo(Client, channel).Sized(120, 86), new ThemedButton("Einschalten", true, () => App.Play(channel), Symbols.Play).Align(vertical: VerticalAlignment.Center)),
        .. (_programs ?? []).Select(Row),
        _programs is null && _failure is null ? new BusyRing() : null,
        _programs?.Count == 0 ? new ThemedPanel(Ui.Text("Für diesen Sender gibt es keine Programmdaten.")) : null,
        _failure is null ? null : new ThemedPanel(Form.Message(Symbols.Warning, _failure)),
    ]).Within(900).Margin(Metrics.Edge, 8, Metrics.Edge, 40));

    private static Control Row(LiveProgram program)
    {
        var progress = program.Progress(DateTimeOffset.Now) ?? 0;
        return new ThemedPanel(Ui.Columns("Auto,*", 16,
            Ui.Text(Formats.Clock(program.Start), 16, FontWeight.Black).Align(vertical: VerticalAlignment.Top),
            Ui.Column(4, Ui.Text(program.Title, 16, FontWeight.ExtraBold),
                program.EpisodeTitle is null ? null : Ui.Text(program.EpisodeTitle, 13, FontWeight.SemiBold, 0.8),
                string.IsNullOrEmpty(program.Overview) ? null : Ui.Text(program.Overview, 13.5, opacity: 0.85, lines: 3),
                progress is > 0 and < 1 ? new ProgressLine(progress, 6).Margin(0, 4, 0, 0) : null)));
    }
}
