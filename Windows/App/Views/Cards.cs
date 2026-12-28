using Avalonia;
using Avalonia.Animation;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Views;

/// <summary>Maße der Kacheln am PC, zwischen iPhone und Apple TV.</summary>
public static class Metrics
{
    public const double PosterWidth = 150;
    public const double LandscapeWidth = 280;
    public const double EpisodeWidth = 168;
    public const double PersonWidth = 96;
    public const double Spacing = 20;
    /// <summary>Abstand zum Rand der Seite.</summary>
    public const double Edge = 28;
}

/// <summary>Bild vom Server, das genau den angebotenen Platz füllt. Lädt erst, wenn es in die Nähe des sichtbaren Bereichs kommt.</summary>
public sealed class RemoteImage : Control
{
    private readonly string? _url;
    private readonly bool _fits;
    private readonly bool _showsFigure;
    private Bitmap? _image;
    private bool _isMissing;
    private bool _hasStarted;

    /// <param name="fits">Zeigt das Bild ganz und ohne Hintergrund, etwa bei Senderlogos.</param>
    public RemoteImage(string? url, bool fits = false, bool showsFigure = true)
    {
        (_url, _fits, _showsFigure, _isMissing) = (url, fits, showsFigure, url is null);
        ClipToBounds = true;
        IsHitTestVisible = false;
        RenderOptions.SetBitmapInterpolationMode(this, BitmapInterpolationMode.MediumQuality);
        if (url is not null && ImageStore.Cached(url) is { } known) (_image, _hasStarted) = (known, true);
        else if (url is not null) EffectiveViewportChanged += ViewportChanged;
    }

    private void ViewportChanged(object? sender, Avalonia.Layout.EffectiveViewportChangedEventArgs e)
    {
        if (_hasStarted || Bounds.Width <= 0 || !e.EffectiveViewport.Inflate(300).Intersects(new Rect(Bounds.Size))) return;
        EffectiveViewportChanged -= ViewportChanged;
        _hasStarted = true;
        Load(_url!);
    }

    private async void Load(string url)
    {
        _image = await ImageStore.Load(url);
        _isMissing = _image is null;
        InvalidateVisual();
    }

    public override void Render(DrawingContext context)
    {
        var area = new Rect(Bounds.Size);
        var theme = Look.GetTheme(this);
        if (!_fits) context.DrawRectangle(theme.Colors.Surface.Brush, null, area);
        var image = _image ?? (_isMissing && !_fits && _showsFigure ? Look.Figure(theme.Style) : null);
        if (image is null || area.Width <= 0) return;
        var isFigure = _image is null;
        double x = area.Width / image.Size.Width, y = area.Height / image.Size.Height;
        var scale = _fits || isFigure ? Math.Min(x, y) * (isFigure ? 0.8 : 1) : Math.Max(x, y);
        var size = image.Size * scale;
        using (context.PushOpacity(isFigure ? 0.6 : 1))
            context.DrawImage(image, new Rect(image.Size), new Rect((area.Width - size.Width) / 2, (area.Height - size.Height) / 2, size.Width, size.Height));
    }
}

/// <summary>Hält ein Seitenverhältnis ein.</summary>
public sealed class Ratio(Control child, double ratio) : Decorator
{
    private readonly Control _child = child;

    protected override void OnInitialized()
    {
        base.OnInitialized();
        Child ??= _child;
    }

    protected override Size MeasureOverride(Size available)
    {
        Child ??= _child;
        var size = new Size(available.Width, available.Width / ratio);
        Child.Measure(size);
        return size;
    }

    protected override Size ArrangeOverride(Size final)
    {
        Child?.Arrange(new Rect(final));
        return final;
    }
}

/// <summary>Balken, der zeigt, wie weit ein Titel geschaut ist.</summary>
public sealed class ProgressLine : Control
{
    private readonly double _value;

    public ProgressLine(double value, double height = 10) => (_value, Height, IsHitTestVisible) = (Math.Clamp(value, 0, 1), height, false);

    public override void Render(DrawingContext context)
    {
        var theme = Look.GetTheme(this);
        var area = new RoundedRect(new Rect(Bounds.Size), Bounds.Height / 2);
        using (context.PushClip(area))
        {
            context.DrawRectangle(Brushes.White, null, area.Rect);
            context.DrawRectangle(theme.Colors.Accent.Brush, null, new Rect(0, 0, Bounds.Width * _value, Bounds.Height));
        }
        if (Bounds.Height >= 8) context.DrawRectangle(null, new Pen(theme.Outline.Brush(), 2), area);
    }
}

/// <summary>Kachel mit Bild, Titel und Fortschritt. Führt zur Detailseite.</summary>
public sealed class ItemCard : View
{
    public const double CaptionHeight = 46;

    private readonly JellyfinClient _client;
    private readonly JellyfinItem _item;
    private readonly ImageShape _shape;

    /// <param name="width">NaN: füllt die Spalte eines Rasters.</param>
    public ItemCard(JellyfinClient client, JellyfinItem item, ImageShape shape = ImageShape.Poster, double width = double.NaN)
    {
        (_client, _item, _shape, Width) = (client, item, shape, width);
        VerticalAlignment = VerticalAlignment.Top;
    }

    /// <summary>Der wievielte in der Reihe. Spätere Kacheln treten etwas später auf.</summary>
    public int Order { get; init; }
    private bool _hasEntered;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        if (_hasEntered) return;
        _hasEntered = true;
        Animate.Enter(this, Order);
    }

    private string Title => _item.Kind == ItemKind.Episode ? _item.SeriesName ?? _item.Title : _item.Title;

    private string? Subtitle => _item.Kind == ItemKind.Episode
        ? string.Join(" · ", new[] { _item.EpisodeLabel, _item.Title }.OfType<string>()) : _item.ProductionYear?.ToString();

    protected override Control Build()
    {
        // Doppelte Punkte für scharfe Bilder auf 4K-Bildschirmen, gerundet, damit die Adresse gleich bleibt.
        var pixels = _shape == ImageShape.Poster ? 400 : 640;
        var picture = Ui.Layers(new RemoteImage(_client.ImageUrl(_item, _shape, pixels)));
        if (_item.UserData?.PlayedPercentage is > 0 and < 100 and var percentage)
            picture.Children.Add(new ProgressLine(percentage / 100).Align(vertical: VerticalAlignment.Bottom)
                .Margin(10, 0, 10, Theme.Spec.Frame == FrameKind.Drip ? 20 : 10));
        if (_item.UserData?.Played == true) picture.Children.Add(new PlayedMark().Align(HorizontalAlignment.Right, VerticalAlignment.Top).Margin(0, 7, 7, 0));

        var button = new SquishButton(new Ratio(new ThemedFrame(picture), _shape == ImageShape.Poster ? 2d / 3 : 16d / 9), Open, lifts: true)
            .Named(string.Join(", ", new[] { Title, Subtitle }.OfType<string>()), showsTip: false);
        button.ContextMenu = ItemMenu.For(_client, _item, this);
        return Ui.Column(8, button, Ui.Column(1,
            Ui.Text(Title, 13.5, FontWeight.ExtraBold, lines: 1), Subtitle is null ? null : Ui.Text(Subtitle, 12, FontWeight.SemiBold, 0.75, lines: 1)));
    }

    private void Open() => Shell.Of(this)?.Push(Page.For(_client, _item));

    private sealed class PlayedMark : View
    {
        protected override Control Build() => new Border
        {
            Width = 26, Height = 26, CornerRadius = new CornerRadius(13), Background = Colors.Accent.Brush,
            BorderBrush = Theme.Outline.Brush(), BorderThickness = new Thickness(2), Child = Ui.Icon(Symbols.Check, 14, Colors.Accent.Text.Brush()).Center(),
        };
    }
}

/// <summary>Rechtsklick auf eine Kachel.</summary>
public static class ItemMenu
{
    public static ContextMenu? For(JellyfinClient client, JellyfinItem item, Control owner)
    {
        if (item.Kind is ItemKind.Collection or ItemKind.Other) return null;
        var menu = new ContextMenu();
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            void Add(string title, string symbol, Action action)
            {
                var entry = new MenuItem { Header = title, Icon = Ui.Icon(symbol, 18) };
                entry.Click += (_, _) => action();
                menu.Items.Add(entry);
            }
            var app = AppModel.Shared;
            if (item.IsPlayable) Add(item.ResumeSeconds > 5 ? "Weiterschauen" : "Abspielen", Symbols.Play, () => app.Play(item));
            if (item.IsPlayable && item.ResumeSeconds > 5) Add("Von vorn", Symbols.Retry, () => app.Play(item, fromBeginning: true));
            Add("Infos", Symbols.Info, () => Shell.Of(owner)?.Push(Page.For(client, item)));
            if (item.Kind == ItemKind.Channel) return;
            var isPlayed = item.UserData?.Played == true;
            Add(isPlayed ? "Als ungesehen markieren" : "Als gesehen markieren", isPlayed ? Symbols.EyeLine : Symbols.Eye, async () =>
            {
                try { await client.SetPlayed(!isPlayed, item.Id); }
                catch (JellyfinException) { return; }
                app.NotifyLibraryChanged();
            });
            if (item.IsPlayable && app.Downloads[item.Id] is null) Add("Herunterladen", Symbols.DownloadLine, () => app.Download(item));
        };
        return menu;
    }
}

/// <summary>Waagerechte Reihe, die sich mit Pfeilen, Touchpad oder Umschalt und Mausrad verschieben lässt.</summary>
public sealed class ScrollRow : Panel
{
    private readonly ScrollViewer _scroll;
    private readonly ArrowButton _left;
    private readonly ArrowButton _right;

    public ScrollRow(IEnumerable<Control> items, double spacing, double edge = Metrics.Edge, double arrowOffset = 0)
    {
        var row = Ui.Row(spacing, items);
        // Platz für Schatten und die leichte Vergrößerung beim Darüberfahren.
        row.Margin = new Thickness(edge, 10, edge, 12);
        _scroll = new ScrollViewer
        {
            Content = row, HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Transitions = null,
        };
        _left = new ArrowButton(Symbols.ChevronLeft, "Zurückblättern", () => Move(-1)) { HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(6, 0, 0, arrowOffset) };
        _right = new ArrowButton(Symbols.ChevronRight, "Weiterblättern", () => Move(1)) { HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 0, 6, arrowOffset) };
        Children.AddRange([_scroll, _left, _right]);
        _scroll.ScrollChanged += (_, _) => Update();
        PointerEntered += (_, _) => Update();
        PointerExited += (_, _) => Update();
        Update();
    }

    private void Update()
    {
        _left.IsVisible = IsPointerOver && _scroll.Offset.X > 1;
        _right.IsVisible = IsPointerOver && _scroll.Offset.X < _scroll.Extent.Width - _scroll.Viewport.Width - 1;
    }

    private void Move(int direction)
    {
        var start = _scroll.Offset.X;
        var target = Math.Clamp(start + direction * _scroll.Viewport.Width * 0.8, 0, Math.Max(_scroll.Extent.Width - _scroll.Viewport.Width, 0));
        TimeSpan? began = null;
        void Step(TimeSpan now)
        {
            began ??= now;
            var part = Math.Min((now - began.Value).TotalMilliseconds / 320, 1);
            var eased = 1 - Math.Pow(1 - part, 3);
            _scroll.Offset = new Vector(start + (target - start) * eased, 0);
            if (part < 1) TopLevel.GetTopLevel(this)?.RequestAnimationFrame(Step);
        }
        TopLevel.GetTopLevel(this)?.RequestAnimationFrame(Step);
    }

    private sealed class ArrowButton : View
    {
        private readonly (string Symbol, string Name, Action Action) _button;

        public ArrowButton(string symbol, string name, Action action)
        {
            _button = (symbol, name, action);
            VerticalAlignment = VerticalAlignment.Center;
        }

        protected override Control Build() => new SquishButton(new Border
        {
            Width = 44, Height = 44, CornerRadius = new CornerRadius(22), Background = Colors.Accent.Brush, BorderBrush = Theme.Outline.Brush(),
            BorderThickness = new Thickness(Theme.OutlineWidth), Child = Ui.Icon(_button.Symbol, 26, Colors.Accent.Text.Brush()).Center(),
        }, _button.Action) { Focusable = false }.Named(_button.Name, showsTip: false);
    }
}

/// <summary>Überschrift und darunter eine Reihe mit Kacheln.</summary>
public sealed class ItemRow : StackPanel
{
    public ItemRow(JellyfinClient client, Func<StyleWords, string> title, IEnumerable<JellyfinItem> items, ImageShape shape = ImageShape.Poster)
    {
        Spacing = 4;
        Children.Add(new TitleView(title).Margin(Metrics.Edge, 0, Metrics.Edge, 0).Entering(x: -40, y: 0));
        Children.Add(new ScrollRow(items.Select((item, index) => new ItemCard(client, item, shape, shape == ImageShape.Poster ? Metrics.PosterWidth : Metrics.LandscapeWidth) { Order = index }),
            Metrics.Spacing, arrowOffset: ItemCard.CaptionHeight));
    }

    /// <summary>Jeder Stil nennt die Reihe anders, deshalb entsteht der Titel erst mit dem Design.</summary>
    private sealed class TitleView(Func<StyleWords, string> title) : View
    {
        protected override Control Build() => new SectionTitle(title(Theme.Spec.Words));
    }
}

/// <summary>Raster aus Plakaten. Baut nur die Kacheln, die zu sehen sind, damit auch Tausende Titel flüssig scrollen.</summary>
public sealed class PosterGrid : Panel
{
    private readonly JellyfinClient _client;
    private readonly Dictionary<int, Control> _shown = [];
    private IReadOnlyList<JellyfinItem> _items = [];
    private Rect _viewport;
    private int _columns = 1;
    private double _width;

    /// <summary>Kurz vor dem Ende der Liste.</summary>
    public event Action? NearEnd;

    public PosterGrid(JellyfinClient client)
    {
        _client = client;
        EffectiveViewportChanged += (_, e) =>
        {
            _viewport = e.EffectiveViewport;
            Realize();
        };
    }

    public void SetItems(IReadOnlyList<JellyfinItem> items)
    {
        // Kommen nur Titel dazu, bleiben die sichtbaren Kacheln stehen.
        var isLonger = items.Count >= _items.Count && _items.Select(Key).SequenceEqual(items.Take(_items.Count).Select(Key));
        _items = items;
        if (!isLonger)
        {
            _shown.Clear();
            Children.Clear();
        }
        InvalidateMeasure();
        Realize();
        static (string, double?, bool?) Key(JellyfinItem item) => (item.Id, item.UserData?.PlayedPercentage, item.UserData?.Played);
    }

    private double RowHeight => _width * 1.5 + ItemCard.CaptionHeight + Metrics.Spacing;

    protected override Size MeasureOverride(Size available)
    {
        var width = double.IsFinite(available.Width) ? available.Width : 1000;
        var smallest = Metrics.PosterWidth * 0.95;
        _columns = Math.Max((int)((width + Metrics.Spacing) / (smallest + Metrics.Spacing)), 2);
        _width = (width - (_columns - 1) * Metrics.Spacing) / _columns;
        foreach (var child in _shown.Values) child.Measure(new Size(_width, RowHeight));
        var rows = (_items.Count + _columns - 1) / _columns;
        return new Size(width, rows * RowHeight);
    }

    protected override Size ArrangeOverride(Size final)
    {
        foreach (var (index, child) in _shown)
            child.Arrange(new Rect(index % _columns * (_width + Metrics.Spacing), index / _columns * RowHeight, _width, RowHeight - Metrics.Spacing));
        return final;
    }

    private void Realize()
    {
        if (_width <= 0 || _viewport.Height <= 0) return;
        var first = Math.Max((int)(_viewport.Top / RowHeight) - 1, 0) * _columns;
        var last = Math.Min(((int)(_viewport.Bottom / RowHeight) + 2) * _columns, _items.Count) - 1;
        var isChanged = false;
        foreach (var index in _shown.Keys.Where(index => index < first || index > last).ToList())
        {
            Children.Remove(_shown[index]);
            _shown.Remove(index);
            isChanged = true;
        }
        for (var index = first; index <= last; index++)
        {
            if (_shown.ContainsKey(index)) continue;
            Children.Add(_shown[index] = new ItemCard(_client, _items[index]) { Order = index % _columns + (index - first) / _columns * 2 });
            isChanged = true;
        }
        if (isChanged) InvalidateMeasure();
        // Schon vor dem Ende nachladen, dann merkt man beim Scrollen nichts davon.
        if (_items.Count > 0 && last >= _items.Count - 1 - 2 * _columns) NearEnd?.Invoke();
    }
}

public sealed class FailureView : View
{
    private readonly (string Message, Action Retry) _failure;

    public FailureView(string message, Action retry) => _failure = (message, retry);

    protected override Control Build() => new MascotMessage(Theme.Spec.Words.Error, _failure.Message, new ThemedButton("Erneut versuchen", true, _failure.Retry));
}

/// <summary>Hinweis mit den Worten des Stils, wenn es nichts zu zeigen gibt.</summary>
public sealed class EmptyView(string? message = null, params Control[] actions) : View
{
    protected override Control Build() => new MascotMessage(Theme.Spec.Words.Empty, message, actions);
}
