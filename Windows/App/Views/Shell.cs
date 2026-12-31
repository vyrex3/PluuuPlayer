using Avalonia;
using Avalonia.Animation;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using Avalonia.VisualTree;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Views;

public enum Area { Home, Movies, Series, Anime, Live, Favorites, Folders, Discover, Together, Downloads, Search, Settings }

/// <summary>Eine Seite in der Mediathek.</summary>
public abstract class Page(JellyfinClient client) : View
{
    protected JellyfinClient Client { get; } = client;
    protected static AppModel App => AppModel.Shared;
    public abstract string Title { get; }
    /// <summary>true: Das Bild der Seite reicht bis unter die Titelleiste.</summary>
    public virtual bool BleedsToTop => false;

    protected void Open(Page page) => Shell.Of(this)?.Push(page);
    protected void Open(JellyfinItem item) => Shell.Of(this)?.Push(For(Client, item));

    public static Page For(JellyfinClient client, JellyfinItem item) => item.Kind switch
    {
        ItemKind.Collection => new FolderPage(client, item),
        ItemKind.Channel => new ChannelPage(client, item),
        _ => new DetailPage(client, item),
    };
}

/// <summary>Links die Bereiche, rechts die Seiten. Jeder Bereich merkt sich, wo man war.</summary>
public sealed class Shell : Grid
{
    private readonly JellyfinClient _client;
    private readonly Dictionary<Area, List<Page>> _stacks = [];
    private readonly Panel _content = new();
    private readonly TogetherBar _together;
    private readonly DispatcherTimer _tidy = new() { Interval = TimeSpan.FromSeconds(8) };
    private long _tidied;
    private readonly Sidebar _sidebar;
    private readonly PageHeader _header;
    private readonly MascotCorner _figure;
    /// <summary>Liegt über allem und fängt keine Klicks ab. Hier erscheinen die Sprechblasen.</summary>
    private readonly Canvas _overlay = new() { IsHitTestVisible = false };
    private Area _area = Area.Home;

    public Shell(JellyfinClient client)
    {
        _client = client;
        ColumnDefinitions = new ColumnDefinitions("Auto,*");
        _sidebar = new Sidebar(this);
        _header = new PageHeader(() => GoBack());
        var stage = new Panel { Children = { _content, _header } };
        _figure = new MascotCorner(_overlay, () => OpenFigure());
        SetColumn(stage, 1);
        SetColumnSpan(_overlay, 2);
        // Die Leiste für verbundene Geräte liegt über den Seiten, damit sie überall zu erreichen ist.
        stage.Children.Add(_together = new TogetherBar(client, this));
        Children.AddRange([_sidebar, stage, _figure, _overlay]);
        SizeChanged += (_, e) => Arrange(e.NewSize);
        _tidy.Tick += (_, _) => Tidy();
        DetachedFromVisualTree += (_, _) => _tidy.Stop();
        Show(default);
        // Was ohne Verbindung geschaut wurde, erfährt der Server gleich beim Start.
        _ = AppModel.Shared.Downloads.SyncPositions();
    }

    private void Arrange(Size size)
    {
        var isCompact = size.Width < 1000;
        _figure.Set(isCompact, size.Height < 640);
        _sidebar.Set(isCompact, _figure.Side);
    }

    protected override void OnPropertyChanged(AvaloniaPropertyChangedEventArgs change)
    {
        base.OnPropertyChanged(change);
        if (change.Property == Look.MascotProperty && _figure is not null && Bounds.Width > 0) Arrange(Bounds.Size);
    }

    private void OpenFigure()
    {
        Open(Area.Settings);
        if (Stack[^1] is not FigurePage) Push(new FigurePage(_client));
    }

    public Area Area => _area;

    public static Shell? Of(Control control)
    {
        for (var parent = control.Parent; parent is not null; parent = parent.Parent)
            if (parent is Shell shell) return shell;
        return null;
    }

    private List<Page> Stack => _stacks.TryGetValue(_area, out var stack) ? stack : _stacks[_area] = [First(_area)];

    private Page First(Area area) => area switch
    {
        Area.Movies => new CategoryPage(_client, Category.Movies),
        Area.Series => new CategoryPage(_client, Category.Series),
        Area.Anime => new CategoryPage(_client, Category.Anime),
        Area.Live => new LiveTvPage(_client),
        Area.Favorites => new FavoritesPage(_client),
        Area.Folders => new FoldersPage(_client),
        Area.Discover => new DiscoverPage(_client),
        Area.Together => new TogetherPage(_client),
        Area.Downloads => new DownloadsPage(_client),
        Area.Search => new SearchPage(_client),
        Area.Settings => new SettingsPage(_client),
        _ => new HomePage(_client),
    };

    public bool Open(Area area)
    {
        // Ein zweiter Klick auf denselben Bereich führt an seinen Anfang zurück.
        if (area == _area && Stack.Count > 1) Stack.RemoveRange(1, Stack.Count - 1);
        var isDown = Array.IndexOf(Sidebar.Order, area) > Array.IndexOf(Sidebar.Order, _area);
        _area = area;
        _sidebar.Update();
        _figure.React(Reaction.Nod);
        // Die Seite kommt aus der Richtung, in der ihr Bereich in der Leiste liegt.
        Show(new Vector(0, isDown ? 46 : -46));
        if (Stack[^1] is SearchPage search) search.FocusField();
        return true;
    }

    public bool OpenAt(int index) => index < Sidebar.Order.Length && Open(Sidebar.Order[index]);
    public void Open(Category category) => Open(category switch
    {
        Category.Movies => Area.Movies, Category.Series => Area.Series, Category.Anime => Area.Anime, Category.Favorites => Area.Favorites, _ => Area.Live,
    });

    /// <summary>Öffnet die Suche, die nur in diesem Bereich sucht.</summary>
    public void Search(Category scope)
    {
        AppModel.Shared.SearchScope = scope;
        Open(Area.Search);
        if (Stack[^1] is SearchPage search) search.ScopeChanged();
    }

    public void Push(Page page)
    {
        Stack.Add(page);
        Show(new Vector(70, 0));
    }

    /// <summary>Die Fernbedienung ist schon offen? Dann dieselbe zeigen. Jede weitere liefe verdeckt weiter.</summary>
    public void OpenRemote()
    {
        if (_area != Area.Together) Open(Area.Together);
        if (ShowsRemote) return;
        Stack.RemoveAll(page => page is RemotePage);
        Push(new RemotePage(_client));
    }

    public void Say(string text) => _together.Say(text);

    public bool GoBack()
    {
        if (Stack.Count > 1) Stack.RemoveAt(Stack.Count - 1);
        else if (_area != Area.Home) return Open(Area.Home);
        else return false;
        Show(new Vector(-70, 0));
        return true;
    }

    /// <summary>
    /// Kurz nach dem Wechsel einer Seite: Bilder auf verdeckten Seiten freigeben und den Speicher aufräumen. Beim Zurückgehen liegen sie auf der Festplatte
    /// und sind gleich wieder da.
    /// </summary>
    private void Tidy()
    {
        _tidy.Stop();
        foreach (var hidden in _content.Children.Where(child => !child.IsVisible))
            foreach (var picture in hidden.GetVisualDescendants().OfType<RemoteImage>()) picture.Rest(true);
        ImageStore.Shrink();
        // Gelesene Listen hinterlassen viel Abfall, den .NET sonst lange liegen lässt. Das Aufräumen hält die App kurz an, deshalb nur, wenn es sich lohnt.
        var allocated = GC.GetTotalAllocatedBytes();
        if (allocated - _tidied < 64L * 1024 * 1024) return;
        _tidied = allocated;
        _ = Task.Run(() => GC.Collect(GC.MaxGeneration, GCCollectionMode.Aggressive, blocking: true, compacting: true));
    }

    /// <summary>In der Fernbedienung selbst wäre die Leiste darunter doppelt und verdeckte die Auswahl.</summary>
    internal bool ShowsRemote => Stack[^1] is RemotePage;

    private void Show(Vector from)
    {
        var page = Stack[^1];
        page.Margin = new Thickness(0, page.BleedsToTop ? 0 : PageHeader.Space, 0, 0);
        // Alle geöffneten Seiten bleiben erhalten, nur die oberste ist zu sehen. So stimmt beim Zurückgehen auch die Scrollstelle.
        var open = _stacks.Values.SelectMany(stack => stack).ToHashSet();
        foreach (var old in _content.Children.OfType<Page>().Where(old => !open.Contains(old)).ToList()) _content.Children.Remove(old);
        if (!_content.Children.Contains(page)) _content.Children.Add(page);
        foreach (var child in _content.Children) child.IsVisible = child == page;
        // Was auf der verdeckten Seite ausgewählt war, soll keine Tasten mehr bekommen.
        if (TopLevel.GetTopLevel(this)?.FocusManager?.GetFocusedElement() is Visual { IsEffectivelyVisible: false }) Ui.TakeKeys(_content);
        foreach (var picture in page.GetVisualDescendants().OfType<RemoteImage>()) picture.Rest(false);
        _together.Update();
        _tidy.Stop();
        _tidy.Start();
        _header.Set(page.BleedsToTop ? "" : page.Title, Stack.Count > 1, page.BleedsToTop);
        Animate.Enter(page, 0, from.X, from.Y, 340);
        Animate.Slide(_header, from.X * 0.6, 0, 340);
    }
}

/// <summary>Titel der Seite und Knopf zum Zurückgehen.</summary>
internal sealed class PageHeader : View
{
    public const double Space = 104;

    private readonly Action _back;
    private string _title = "";
    private bool _canGoBack;
    private bool _floats;

    public PageHeader(Action back)
    {
        _back = back;
        this.Align(HorizontalAlignment.Left, VerticalAlignment.Top);
    }

    public void Set(string title, bool canGoBack, bool floats)
    {
        (_title, _canGoBack, _floats) = (title, canGoBack, floats);
        Refresh();
    }

    protected override Control Build()
    {
        Control? back = null;
        if (_canGoBack)
        {
            var arrow = Ui.Icon(Symbols.Back, 24, _floats ? Brushes.White : null);
            back = new SquishButton(new Border
            {
                Child = arrow, Width = 44, Height = 44, CornerRadius = new CornerRadius(22),
                Background = _floats ? Avalonia.Media.Colors.Black.Brush(0.5) : Colors.Surface.Brush,
                [TextElement.ForegroundProperty] = Colors.Surface.Text.Brush(),
            }, _back).Named("Zurück");
        }
        return Ui.Row(14, back, _title.Length == 0 ? null : Ui.Text(_title, 32, FontWeight.Black, lines: 1)).Margin(28, MainWindow.TitleBar + 4, 28, 0);
    }
}

/// <summary>Leiste mit allen Bereichen. In schmalen Fenstern bleiben nur die Symbole.</summary>
internal sealed class Sidebar : View
{
    public static readonly Area[] Order =
        [Area.Home, Area.Movies, Area.Series, Area.Anime, Area.Live, Area.Favorites, Area.Folders, Area.Discover, Area.Together, Area.Downloads, Area.Search, Area.Settings];

    private readonly Shell _shell;

    public Sidebar(Shell shell) => _shell = shell;

    /// <summary>In schmalen Fenstern bleiben nur die Symbole.</summary>
    public bool IsCompact { get; private set; }
    /// <summary>Größe der Figur. Sie steht über der Leiste, die ihr nur den Platz frei lässt.</summary>
    private double _figure = 84;
    private Area? _marked;

    public void Set(bool isCompact, double figure)
    {
        if (IsCompact == isCompact && _figure == figure) return;
        (IsCompact, _figure) = (isCompact, figure);
        Refresh();
    }

    private const double ItemSpacing = 4;

    /// <summary>In flachen Fenstern rücken die Einträge zusammen, damit sie nicht in die Einstellungen ganz unten laufen.</summary>
    private double ItemHeight => Bounds.Height <= 0 ? 44
        : Math.Floor(Math.Clamp((Bounds.Height - (MainWindow.TitleBar - 8) - 16 - _figure - 10) / Order.Length - ItemSpacing, 26, 44));
    private double _builtHeight = 44;

    /// <summary>Abstand der farbigen Markierung vom oberen Rand. Die Einstellungen stehen ganz unten.</summary>
    private double Top(Area area) => area == Area.Settings
        ? Bounds.Height - (MainWindow.TitleBar - 8) - 16 - ItemHeight : _figure + 10 + Array.IndexOf(Order, area) * (ItemHeight + ItemSpacing);

    protected override void OnSizeChanged(SizeChangedEventArgs e)
    {
        base.OnSizeChanged(e);
        if (_builtHeight != ItemHeight) Refresh();
    }

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        AppModel.Shared.Downloads.Changed += Update;
        Update();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        AppModel.Shared.Downloads.Changed -= Update;
    }

    private (Area, int, bool)? _shown;

    public void Update()
    {
        var now = (_shell.Area, AppModel.Shared.Downloads.ActiveCount, IsCompact);
        if (_shown == now) return;
        Refresh();
    }

    private (string Symbol, string Title) Describe(Area area)
    {
        var symbols = Theme.Spec.Areas;
        return area switch
        {
            Area.Home => (symbols.Home, "Start"),
            Area.Movies => (Category.Movies.Symbol(), "Filme"),
            Area.Series => (Category.Series.Symbol(), "Serien"),
            Area.Anime => (Category.Anime.Symbol(), "Anime"),
            Area.Live => (Category.Live.Symbol(), "Live-TV"),
            Area.Favorites => (Category.Favorites.Symbol(), "Favoriten"),
            Area.Folders => (symbols.Libraries, "Ordner"),
            Area.Discover => (Symbols.Compass, "Erkunden"),
            Area.Together => (Symbols.Cast, "Verbinden"),
            Area.Downloads => (Symbols.Download, "Downloads"),
            Area.Search => (symbols.Search, "Suche"),
            _ => (symbols.Settings, "Einstellungen"),
        };
    }

    protected override Control Build()
    {
        var active = AppModel.Shared.Downloads.ActiveCount;
        _shown = (_shell.Area, active, IsCompact);
        _builtHeight = ItemHeight;
        var items = Order.Select(area =>
        {
            var (symbol, title) = Describe(area);
            var isSelected = area == _shell.Area;
            var color = (isSelected ? Colors.Accent.Text : Colors.Surface.Text).Brush();
            var icon = Ui.Icon(symbol, IsCompact ? 24 : 22, color);
            if (isSelected && _marked != area) icon.AttachedToVisualTree += (_, _) => Animate.Grow(icon, new Size(icon.Width, icon.Height), 0.3, 480);
            Control? badge = area == Area.Downloads && active > 0 ? new Border
            {
                Background = Colors.Highlight.Brush, CornerRadius = new CornerRadius(9), MinWidth = 18, Height = 18, Padding = new Thickness(5, 0),
                Child = new TextBlock { Text = $"{active}", FontSize = 11, FontWeight = FontWeight.Black, Foreground = Colors.Highlight.Text.Brush() }.Center(),
            } : null;
            Control content = IsCompact
                ? Ui.Layers(icon.Center(), badge?.Align(HorizontalAlignment.Right, VerticalAlignment.Top)).Sized(48, ItemHeight)
                : Ui.Columns("Auto,*,Auto", 14, icon, new TextBlock
                {
                    Text = title, FontSize = Theme.Spec.Font == FontDesign.Monospaced ? 13 : 15, FontWeight = isSelected ? FontWeight.Black : FontWeight.Bold, Foreground = color, VerticalAlignment = VerticalAlignment.Center,
                }, badge).Margin(16, 0, 14, 0).Sized(height: ItemHeight);
            var button = new SquishButton(content, () => _shell.Open(area), 1.06).Named(title, showsTip: IsCompact);
            return (Control)button;
        }).ToList();
        // Die Einstellungen stehen ganz unten, getrennt vom Inhalt.
        var settings = items[^1];
        items.RemoveAt(items.Count - 1);
        settings.VerticalAlignment = VerticalAlignment.Bottom;
        // Die Markierung liegt hinter den Einträgen und rutscht vom alten zum neuen Bereich.
        var selected = _shell.Area;
        var mark = new ShapeBox(null, default, (context, area) =>
            context.DrawGeometry(Colors.Accent.Brush, Theme.HasThickOutlines ? new Pen(Theme.Outline.Brush(), 2) : null, Shapes.Of(Theme.ButtonShape, area))).Sized(height: ItemHeight);
        mark.HorizontalAlignment = HorizontalAlignment.Stretch;
        mark.VerticalAlignment = selected == Area.Settings ? VerticalAlignment.Bottom : VerticalAlignment.Top;
        if (selected != Area.Settings) mark.Margin = new Thickness(0, Top(selected), 0, 0);
        if (_marked is { } before && before != selected && Bounds.Height > 0)
        {
            var way = Top(before) - Top(selected);
            mark.AttachedToVisualTree += (_, _) => Animate.Slide(mark, 0, way, 360);
        }
        _marked = selected;
        return new Border
        {
            Background = Colors.Surface.Color.Brush(0.82), Width = IsCompact ? 72 : 216,
            Child = Ui.Layers(mark, Ui.Column(ItemSpacing, items).Margin(0, _figure + 10, 0, 0), settings).Margin(12, MainWindow.TitleBar - 8, 12, 16),
        };
    }
}

/// <summary>Die Figur oben in der Leiste. Ein Klick bringt sie zum Lachen, ein Rechtsklick führt zum Gestalten.</summary>
internal sealed class MascotCorner : Decorator
{
    private static readonly Reaction[] Answers = [Reaction.Hop, Reaction.Spin, Reaction.Love, Reaction.Party, Reaction.Wiggle, Reaction.Wave];

    private readonly Canvas _overlay;
    private readonly Mascot _figure = new();
    private SpeechBubble? _bubble;
    private string? _said;
    private int _answer = Random.Shared.Next(Answers.Length);
    private bool _hasGreeted;
    private bool _isCompact;

    public MascotCorner(Canvas overlay, Action design)
    {
        _overlay = overlay;
        this.Align(HorizontalAlignment.Left, VerticalAlignment.Top);
        ClipToBounds = false;
        var button = new SquishButton(_figure, Answer, 1.05).Named("Figur", showsTip: false);
        ToolTip.SetTip(button, "Klick mich! Mit der rechten Maustaste gestaltest du mich.");
        ToolTip.SetShowDelay(button, 1200);
        var menu = new ContextMenu();
        void Add(string title, string symbol, Action action)
        {
            var entry = new MenuItem { Header = title, Icon = Ui.Icon(symbol, 18) };
            entry.Click += (_, _) => action();
            menu.Items.Add(entry);
        }
        Add("Figur gestalten", Symbols.Brush, design);
        Add("Überrasch mich!", Symbols.Wand, () =>
        {
            AppModel.Shared.Mascot = AppModel.Shared.Mascot.Shuffled(Random.Shared);
            React(Reaction.Party);
            Say("Wie seh ich aus?");
        });
        button.ContextMenu = menu;
        Child = button;
    }

    /// <summary>Kantenlänge der Figur.</summary>
    public double Side { get; private set; } = 84;

    /// <param name="isShort">Flaches Fenster: Die Figur macht den Einträgen Platz.</param>
    public void Set(bool isCompact, bool isShort)
    {
        var size = isShort ? Level.Low : Look.GetMascot(this).Size;
        _isCompact = isCompact;
        Side = isCompact ? size switch { Level.Low => 40, Level.Medium => 48, _ => 58 } : size switch { Level.Low => 60, Level.Medium => 84, _ => 124 };
        (_figure.Width, _figure.Height) = (Side, Side);
        Margin = new Thickness(((isCompact ? 72 : 216) - Side) / 2, MainWindow.TitleBar - 8, 0, 0);
    }

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        if (_hasGreeted) return;
        _hasGreeted = true;
        Avalonia.Threading.DispatcherTimer.RunOnce(() =>
        {
            React(Reaction.Wave);
            Say(MascotWords.Greeting(Look.GetMascot(this).Name, DateTime.Now));
        }, TimeSpan.FromSeconds(1.4));
    }

    public void React(Reaction reaction) => _figure.React(reaction);

    private void Answer()
    {
        // Reihum, damit nie zweimal dasselbe kommt.
        _answer = (_answer + 1) % Answers.Length;
        React(Answers[_answer]);
        Say(MascotWords.Next(Look.GetMascot(this).Name, _said, Random.Shared));
    }

    private void Say(string text)
    {
        if (!Look.GetMascot(this).Talks || VisualRoot is null) return;
        _said = text;
        if (_bubble is not null) _overlay.Children.Remove(_bubble);
        var bubble = _bubble = new SpeechBubble(text);
        Canvas.SetLeft(bubble, Margin.Left + Side + (_isCompact ? 8 : 0));
        // Über dem Titel der Seite, damit er lesbar bleibt.
        Canvas.SetTop(bubble, 5);
        _overlay.Children.Add(bubble);
        _figure.Talk(TimeSpan.FromSeconds(1.3));
        Avalonia.Threading.DispatcherTimer.RunOnce(() => _overlay.Children.Remove(bubble), TimeSpan.FromSeconds(3.2));
    }
}
