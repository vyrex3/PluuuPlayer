using Avalonia;
using Avalonia.Animation;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Layout;
using Avalonia.Media;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Views;

public enum Area { Home, Movies, Series, Anime, Live, Folders, Downloads, Search, Settings }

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
    private readonly Sidebar _sidebar;
    private readonly PageHeader _header;
    private Area _area = Area.Home;

    public Shell(JellyfinClient client)
    {
        _client = client;
        ColumnDefinitions = new ColumnDefinitions("Auto,*");
        _sidebar = new Sidebar(this);
        _header = new PageHeader(() => GoBack());
        var stage = new Panel { Children = { _content, _header } };
        SetColumn(stage, 1);
        Children.Add(_sidebar);
        Children.Add(stage);
        SizeChanged += (_, e) => _sidebar.IsCompact = e.NewSize.Width < 1000;
        Show();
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
        Area.Folders => new FoldersPage(_client),
        Area.Downloads => new DownloadsPage(_client),
        Area.Search => new SearchPage(_client),
        Area.Settings => new SettingsPage(_client),
        _ => new HomePage(_client),
    };

    public bool Open(Area area)
    {
        // Ein zweiter Klick auf denselben Bereich führt an seinen Anfang zurück.
        if (area == _area && Stack.Count > 1) Stack.RemoveRange(1, Stack.Count - 1);
        _area = area;
        _sidebar.Update();
        Show();
        if (Stack[^1] is SearchPage search) search.FocusField();
        return true;
    }

    public bool OpenAt(int index) => index < Sidebar.Order.Length && Open(Sidebar.Order[index]);
    public void Open(Category category) => Open(category switch
    {
        Category.Movies => Area.Movies, Category.Series => Area.Series, Category.Anime => Area.Anime, _ => Area.Live,
    });

    public void Push(Page page)
    {
        Stack.Add(page);
        Show();
    }

    public bool GoBack()
    {
        if (Stack.Count > 1) Stack.RemoveAt(Stack.Count - 1);
        else if (_area != Area.Home) return Open(Area.Home);
        else return false;
        Show();
        return true;
    }

    private void Show()
    {
        var page = Stack[^1];
        page.Margin = new Thickness(0, page.BleedsToTop ? 0 : PageHeader.Space, 0, 0);
        // Alle geöffneten Seiten bleiben erhalten, nur die oberste ist zu sehen. So stimmt beim Zurückgehen auch die Scrollstelle.
        var open = _stacks.Values.SelectMany(stack => stack).ToHashSet();
        foreach (var old in _content.Children.OfType<Page>().Where(old => !open.Contains(old)).ToList()) _content.Children.Remove(old);
        if (!_content.Children.Contains(page)) _content.Children.Add(page);
        foreach (var child in _content.Children) child.IsVisible = child == page;
        _header.Set(page.BleedsToTop ? "" : page.Title, Stack.Count > 1, page.BleedsToTop);
        page.Opacity = 0;
        page.Transitions ??= [new DoubleTransition { Property = OpacityProperty, Duration = TimeSpan.FromMilliseconds(160) }];
        page.Opacity = 1;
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
        [Area.Home, Area.Movies, Area.Series, Area.Anime, Area.Live, Area.Folders, Area.Downloads, Area.Search, Area.Settings];

    private readonly Shell _shell;

    public Sidebar(Shell shell) => _shell = shell;

    public bool IsCompact { get; set { if (field == value) return; field = value; Refresh(); } }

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
            Area.Folders => (symbols.Libraries, "Ordner"),
            Area.Downloads => (Symbols.Download, "Downloads"),
            Area.Search => (symbols.Search, "Suche"),
            _ => (symbols.Settings, "Einstellungen"),
        };
    }

    protected override Control Build()
    {
        var active = AppModel.Shared.Downloads.ActiveCount;
        _shown = (_shell.Area, active, IsCompact);
        var items = Order.Select(area =>
        {
            var (symbol, title) = Describe(area);
            var isSelected = area == _shell.Area;
            var color = (isSelected ? Colors.Accent.Text : Colors.Surface.Text).Brush();
            Control? badge = area == Area.Downloads && active > 0 ? new Border
            {
                Background = Colors.Highlight.Brush, CornerRadius = new CornerRadius(9), MinWidth = 18, Height = 18, Padding = new Thickness(5, 0),
                Child = new TextBlock { Text = $"{active}", FontSize = 11, FontWeight = FontWeight.Black, Foreground = Colors.Highlight.Text.Brush() }.Center(),
            } : null;
            Control content = IsCompact
                ? Ui.Layers(Ui.Icon(symbol, 24, color).Center(), badge?.Align(HorizontalAlignment.Right, VerticalAlignment.Top)).Sized(48, 44)
                : Ui.Columns("Auto,*,Auto", 14, Ui.Icon(symbol, 22, color), new TextBlock
                {
                    Text = title, FontSize = Theme.Spec.Font == FontDesign.Monospaced ? 13 : 15, FontWeight = isSelected ? FontWeight.Black : FontWeight.Bold, Foreground = color, VerticalAlignment = VerticalAlignment.Center,
                }, badge).Margin(16, 0, 14, 0).Sized(height: 44);
            var shape = new ShapeBox(content, default, (context, area) =>
            {
                if (isSelected) context.DrawGeometry(Colors.Accent.Brush, Theme.HasThickOutlines ? new Pen(Theme.Outline.Brush(), 2) : null, Shapes.Of(Theme.ButtonShape, area));
            }).Align(HorizontalAlignment.Stretch);
            var button = new SquishButton(shape, () => _shell.Open(area)).Named(title, showsTip: IsCompact);
            return (Control)button;
        }).ToList();
        // Die Einstellungen stehen ganz unten, getrennt vom Inhalt.
        var settings = items[^1];
        items.RemoveAt(items.Count - 1);
        settings.VerticalAlignment = VerticalAlignment.Bottom;
        var figure = new ThemedFigure().Sized(IsCompact ? 48 : 84, IsCompact ? 48 : 84).Margin(0, 0, 0, 10);
        return new Border
        {
            Background = Colors.Surface.Color.Brush(0.82), Width = IsCompact ? 72 : 216,
            Child = Ui.Layers(Ui.Column(4, [figure, .. items]), settings).Margin(12, MainWindow.TitleBar - 8, 12, 16),
        };
    }
}
