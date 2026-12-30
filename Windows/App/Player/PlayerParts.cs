using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Player;

/// <summary>Hintergrund des großen Play-Knopfs, passend zum Stil. Übernommen aus PlayerParts.swift.</summary>
internal sealed class PlayDisc : Control
{
    static PlayDisc() => AffectsRender<PlayDisc>(Look.ThemeProperty);

    public PlayDisc() => IsHitTestVisible = false;

    /// <summary>Farbe des Symbols auf der Scheibe.</summary>
    public static IBrush SymbolBrush(AppTheme theme) => theme.Spec.Disc switch
    {
        DiscKind.Square or DiscKind.Ring => theme.Colors.Accent.Brush,
        DiscKind.Burst => Brushes.Black,
        DiscKind.Sketch => theme.Colors.Surface.Text.Brush(),
        _ => theme.Colors.Accent.Text.Brush(),
    };

    public override void Render(DrawingContext context)
    {
        var theme = Look.GetTheme(this);
        IBrush accent = theme.Colors.Accent.Brush, highlight = theme.Colors.Highlight.Brush, outline = theme.Outline.Brush();
        var color = theme.Colors.Accent.Color;
        var area = new Rect(Bounds.Size);
        var center = area.Center;
        var radius = area.Width / 2;

        void Around(double degrees, Action draw, double scaleX = 1, double scaleY = 1)
        {
            using (context.PushTransform(Matrix.CreateTranslation(-center.X, -center.Y) * Matrix.CreateScale(scaleX, scaleY)
                * Matrix.CreateRotation(degrees * Math.PI / 180) * Matrix.CreateTranslation(center.X, center.Y))) draw();
        }
        void Circle(IBrush? fill, Pen? pen, double size = 1) => context.DrawEllipse(fill, pen, center, radius * size, radius * size);
        BoxShadows Glow(double blur, byte opacity = 255) => new(new BoxShadow { Color = Color.FromArgb(opacity, color.R, color.G, color.B), Blur = blur });

        switch (theme.Spec.Disc)
        {
            case DiscKind.Comic:
                context.DrawEllipse(outline, null, center + new Vector(0, theme.Depth), radius, radius);
                Circle(accent, new Pen(outline, theme.OutlineWidth));
                break;
            case DiscKind.Diamond:
                Around(45, () => context.DrawRectangle(accent, new Pen(Brushes.White, 2), new RoundedRect(area.Deflate(area.Width * 0.11), 10), Glow(28)));
                break;
            case DiscKind.Frosted:
                Circle(Colors.White.Brush(0.25), null);
                Circle(color.Brush(0.75), new Pen(Colors.White.Brush(0.5), 1));
                break;
            case DiscKind.Square:
                context.DrawRectangle(Colors.Black.Brush(0.5), new Pen(accent, 3), new RoundedRect(area), Glow(20));
                break;
            case DiscKind.Ring:
                Circle(Colors.Black.Brush(0.45), new Pen(accent, 2));
                context.DrawEllipse(null, new Pen(color.Brush(0.5), 1), center, radius - 6, radius - 6);
                break;
            case DiscKind.Burst:
                var burst = Shapes.Burst(area.Inflate(area.Width * 0.075), 14, 0.76).ToGeometry();
                context.DrawGeometry(Brushes.White, new Pen(Brushes.Black, 3), burst);
                break;
            case DiscKind.Planet:
                context.DrawRectangle(new LinearGradientBrush
                {
                    StartPoint = new RelativePoint(0, 0, RelativeUnit.Relative), EndPoint = new RelativePoint(1, 1, RelativeUnit.Relative),
                    GradientStops = { new GradientStop(theme.Colors.Highlight.Color, 0), new GradientStop(color, 1) },
                }, null, new RoundedRect(area.Deflate(area.Width * 0.07), radius), Glow(28));
                Around(-18, () => context.DrawEllipse(null, new Pen(theme.Colors.Highlight.Color.Brush(0.9), 4), center, radius * 1.3, radius * 0.3));
                break;
            case DiscKind.Glow: context.DrawRectangle(accent, null, new RoundedRect(area, radius), Glow(36)); break;
            case DiscKind.Scalloped: context.DrawGeometry(accent, new Pen(Brushes.White, 5), Shapes.Burst(area, 12, 0.9, isRound: true).ToGeometry()); break;
            case DiscKind.Sketch:
                Circle(theme.Colors.Surface.Brush, new Pen(outline, 2.5));
                Around(12, () => Circle(null, new Pen(theme.Outline.Brush(0.5), 1.5)), 1.05, 0.97);
                break;
            case DiscKind.Hexagon:
                var hexagon = Shapes.Hexagon(area).ToGeometry();
                using (context.PushTransform(Matrix.CreateTranslation(4, 4))) context.DrawGeometry(highlight, null, hexagon);
                context.DrawGeometry(accent, null, hexagon);
                break;
        }
    }
}

/// <summary>Zurück, Play und Vor in der Mitte des Bildes.</summary>
internal sealed class TransportButtons : View
{
    private readonly PlayerLook _look;
    private readonly Action<double>? _skip;
    private readonly Action? _toggle;
    private bool _isPlaying;
    private bool _isBusy;

    public TransportButtons(PlayerLook look, bool isPlaying, Action<double>? skip = null, Action? toggle = null) =>
        (_look, _isPlaying, _skip, _toggle) = (look, isPlaying, skip, toggle);

    public void Set(bool isPlaying, bool isBusy)
    {
        if (_isPlaying == isPlaying && _isBusy == isBusy) return;
        (_isPlaying, _isBusy) = (isPlaying, isBusy);
        Refresh();
    }

    protected override Control Build()
    {
        var scale = _look.ButtonSize.Scale();
        Control Skip(int direction) => new SquishButton(
            Ui.Icon(Symbol(direction, _look.SkipSeconds), 44 * scale).Center().Margin(9 * scale, 9 * scale, 9 * scale, 9 * scale), () => _skip?.Invoke(direction * _look.SkipSeconds), 1.08)
        { Focusable = false, VerticalAlignment = VerticalAlignment.Center }.Named($"{_look.SkipSeconds} Sekunden {(direction < 0 ? "zurück" : "vor")}", showsTip: false);
        Control disc = _isBusy ? new BusyRing(60 * scale) { Brush = TextElement.GetForeground(this) }
            : Ui.Layers(new PlayDisc(), Ui.Icon(_isPlaying ? Symbols.Pause : Symbols.Play, 46 * scale, PlayDisc.SymbolBrush(Theme)).Center());
        var play = new SquishButton(disc.Sized(88 * scale, 88 * scale), _toggle, 1.06) { Focusable = false }.Named(_isPlaying ? "Pause" : "Abspielen", showsTip: false);
        return Ui.Row(44 * scale, Skip(-1), play, Skip(1));
    }

    private static string Symbol(int direction, int seconds) => (direction, seconds) switch
    {
        ( < 0, 5) => Symbols.Back5, ( < 0, 15) => Symbols.Back15, ( < 0, 30) => Symbols.Back30, ( < 0, _) => Symbols.Back10,
        (_, 5) => Symbols.Forward5, (_, 15) => Symbols.Forward15, (_, 30) => Symbols.Forward30, _ => Symbols.Forward10,
    };
}

/// <summary>Zeichnet die Zeitleiste im eingestellten Aussehen.</summary>
internal sealed class SeekTrack : Control
{
    public static readonly StyledProperty<double> FractionProperty = AvaloniaProperty.Register<SeekTrack, double>(nameof(Fraction));
    public static readonly StyledProperty<double> BufferedProperty = AvaloniaProperty.Register<SeekTrack, double>(nameof(Buffered));
    public static readonly StyledProperty<bool> IsActiveProperty = AvaloniaProperty.Register<SeekTrack, bool>(nameof(IsActive));

    /// <summary>Von 0 bis 1.</summary>
    public double Fraction { get => GetValue(FractionProperty); set => SetValue(FractionProperty, value); }
    /// <summary>Wie weit der Film schon geladen ist, von 0 bis 1.</summary>
    public double Buffered { get => GetValue(BufferedProperty); set => SetValue(BufferedProperty, value); }
    public bool IsActive { get => GetValue(IsActiveProperty); set => SetValue(IsActiveProperty, value); }

    /// <summary>Anfänge der Kapitel, von 0 bis 1.</summary>
    public IReadOnlyList<double> Marks
    {
        get;
        set
        {
            if (field.SequenceEqual(value)) return;
            field = value;
            InvalidateVisual();
        }
    } = [];

    private readonly BarStyle _bar;

    static SeekTrack() => AffectsRender<SeekTrack>(FractionProperty, BufferedProperty, IsActiveProperty, Look.ThemeProperty);

    public SeekTrack(BarStyle bar) => _bar = bar;

    public override void Render(DrawingContext context)
    {
        var theme = Look.GetTheme(this);
        var accent = theme.Colors.Accent;
        IBrush outline = theme.Outline.Brush();
        // Auch neben dem dünnen Balken soll ein Klick ankommen.
        context.DrawRectangle(Brushes.Transparent, null, new Rect(Bounds.Size));
        var height = _bar switch { BarStyle.Line => 5d, BarStyle.Energy => 8, BarStyle.Segments => 12, _ => 14 };
        if (IsActive && _bar == BarStyle.Line) height = 8;
        var middle = Bounds.Height / 2;
        var track = new Rect(0, middle - height / 2, Bounds.Width, height);
        var position = Bounds.Width * Math.Clamp(Fraction, 0, 1);
        var done = new Rect(0, track.Y, position, height);
        var shape = new RoundedRect(track, _bar == BarStyle.Segments ? 0 : height / 2);
        var ready = new Rect(0, track.Y, Bounds.Width * Math.Clamp(Buffered, 0, 1), height);
        // Auf einer weißen Leiste zeigt sich das Geladene als Tönung, auf einer durchsichtigen als helleres Stück.
        var loaded = _bar is BarStyle.Tube or BarStyle.Candy ? accent.Color.Brush(0.35) : Colors.White.Brush(0.35);

        if (_bar == BarStyle.Segments)
        {
            for (double x = 0; x < Bounds.Width; x += 9)
            {
                var width = Math.Min(6.5, Bounds.Width - x);
                context.DrawRectangle(x + width / 2 <= position ? accent.Brush : Colors.White.Brush(x + width / 2 <= ready.Width ? 0.6 : 0.3), null, new Rect(x, track.Y, width, height));
            }
        }
        else
        {
            if (_bar == BarStyle.Energy)
                context.DrawRectangle(null, null, new RoundedRect(done, height / 2), new BoxShadows(new BoxShadow { Color = accent.Color, Blur = 14 }));
            using (context.PushClip(shape))
            {
                context.DrawRectangle(Colors.White.Brush(_bar is BarStyle.Tube or BarStyle.Candy ? 1 : 0.3), null, track);
                if (ready.Width > position) context.DrawRectangle(loaded, null, ready);
                context.DrawRectangle(_bar != BarStyle.Energy ? accent.Brush : new LinearGradientBrush
                {
                    StartPoint = new RelativePoint(0, 0, RelativeUnit.Relative), EndPoint = new RelativePoint(1, 0, RelativeUnit.Relative),
                    GradientStops = { new GradientStop(accent.Color, 0), new GradientStop(theme.Colors.Highlight.Color, 1) },
                }, null, done);
                if (_bar == BarStyle.Candy)
                    using (context.PushClip(done))
                        for (var x = -height; x <= position; x += 18)
                            context.DrawGeometry(Colors.White.Brush(0.6), null, Outline.Polygon(
                                new(x, track.Bottom), new(x + height, track.Y), new(x + height + 8, track.Y), new(x + 8, track.Bottom)).ToGeometry());
            }
            if (_bar == BarStyle.Tube) context.DrawRectangle(null, new Pen(outline, 2.5), shape);
        }

        // Kleine Lücken zeigen, wo ein Kapitel beginnt.
        foreach (var mark in Marks.Where(mark => mark is > 0.002 and < 0.998))
            context.DrawRectangle(Colors.Black.Brush(0.6), null, new Rect(Bounds.Width * mark - 1.25, track.Y, 2.5, height));

        var knob = new Point(position, middle);
        var size = IsActive ? 1.3 : 1;
        switch (_bar)
        {
            case BarStyle.Line: context.DrawEllipse(Brushes.White, null, knob, 7.5 * size, 7.5 * size); break;
            case BarStyle.Tube: context.DrawEllipse(accent.Brush, new Pen(outline, 2.5), knob, 12 * size, 12 * size); break;
            case BarStyle.Candy: context.DrawEllipse(accent.Brush, new Pen(Brushes.White, 4), knob, 11 * size, 11 * size); break;
            case BarStyle.Segments: context.DrawRectangle(accent.Brush, new Pen(Brushes.White, 1.5), new Rect(knob.X - 4 * size, knob.Y - 12 * size, 8 * size, 24 * size)); break;
            case BarStyle.Energy:
                using (context.PushTransform(Matrix.CreateRotation(Math.PI / 4) * Matrix.CreateTranslation(knob.X, knob.Y)))
                    context.DrawRectangle(Brushes.White, null, new RoundedRect(new Rect(-7.2 * size, -7.2 * size, 14.4 * size, 14.4 * size)),
                        new BoxShadows(new BoxShadow { Color = accent.Color, Blur = 14 }));
                break;
        }
    }
}

/// <summary>Zeitleiste zum Klicken und Ziehen. Beim Darüberfahren zeigt sie die Zeit an dieser Stelle.</summary>
/// <summary>Holt die Vorschaubilder des Servers. Die letzten großen Bilder bleiben da, solange der Player offen ist.</summary>
internal sealed class PreviewSheets
{
    private readonly Dictionary<string, Avalonia.Media.Imaging.Bitmap?> _known = [];
    private readonly List<string> _order = [];
    private Action? _waiting;

    /// <summary>null: Zu diesem Titel gibt es keine.</summary>
    public (double Width, double Height)? Size { get; private set; }

    public IImage? Picture(PlaybackController playback, double seconds, Action? loaded)
    {
        var source = playback.Plan?.Source.Id;
        var info = playback.IsLive ? null : TrickplayInfo.Best(playback.Details?.Trickplay, source);
        Size = info is null ? null : (info.Width, info.Height);
        if (info?.At(seconds) is not { } place || playback.Item is not { } item || AppModel.Shared.Client is not { } client) return null;
        var key = $"{item.Id} {info.Width} {place.Sheet}";
        if (loaded is not null) _waiting = loaded;
        if (!_known.TryGetValue(key, out var sheet))
        {
            _known[key] = null;
            _order.Add(key);
            // Ein großes Bild braucht entpackt einige Megabyte, deshalb bleiben nur wenige.
            while (_order.Count > 6)
            {
                _known.Remove(_order[0]);
                _order.RemoveAt(0);
            }
            Load(client, item.Id, info.Width, place.Sheet, source, key);
        }
        if (sheet is null) return null;
        var area = new PixelRect(place.Column * info.Width, place.Row * info.Height, info.Width, info.Height);
        return area.Right <= sheet.PixelSize.Width && area.Bottom <= sheet.PixelSize.Height ? new Avalonia.Media.Imaging.CroppedBitmap(sheet, area) : null;
    }

    private async void Load(JellyfinClient client, string itemId, int width, int number, string? source, string key)
    {
        try
        {
            var data = await client.TrickplaySheet(itemId, width, number, source);
            var sheet = await Task.Run(() => new Avalonia.Media.Imaging.Bitmap(new MemoryStream(data)));
            if (_known.ContainsKey(key)) _known[key] = sheet;
            _waiting?.Invoke();
        }
        // Fehlt ein Bild, steht dort nur die Zeit.
        catch (Exception error) when (error is JellyfinException or ArgumentException or InvalidOperationException or OperationCanceledException or IOException) { }
    }
}

internal sealed class Scrubber : Panel
{
    private readonly PlaybackController _playback;
    private readonly SeekTrack _track;
    private readonly TextBlock _time = Time();
    private readonly TextBlock _rest = Time();
    private readonly Border _bubble;
    private readonly Action _touched;
    private double? _target;
    private bool _isDragging;
    private DateTime _lastSeek;
    private readonly Image _preview = new() { IsVisible = false, HorizontalAlignment = HorizontalAlignment.Center };
    private readonly TextBlock _label = new() { FontSize = 15, FontWeight = FontWeight.Bold, Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center };
    private readonly PreviewSheets _sheets = new();

    public Scrubber(PlaybackController playback, PlayerLook look, Action touched)
    {
        (_playback, _touched) = (playback, touched);
        _track = new SeekTrack(look.Bar) { Height = 40, Cursor = new Cursor(StandardCursorType.Hand) };
        _bubble = new Border
        {
            Background = Colors.Black.Brush(0.75), CornerRadius = new CornerRadius(8), Padding = new Thickness(10, 4), IsVisible = false, IsHitTestVisible = false,
            HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top, Child = new TextBlock { FontSize = 15, FontWeight = FontWeight.Bold, Foreground = Brushes.White },
        };
        Children.Add(Ui.Columns("Auto,*,Auto", 14, _time, _track, _rest));
        Children.Add(_bubble);
        _track.PointerPressed += (_, e) =>
        {
            if (!e.GetCurrentPoint(_track).Properties.IsLeftButtonPressed) return;
            _isDragging = true;
            e.Pointer.Capture(_track);
            Drag(e);
            e.Handled = true;
        };
        _track.PointerMoved += (_, e) =>
        {
            if (_isDragging) Drag(e);
            ShowBubble(e);
        };
        _track.PointerReleased += (_, e) =>
        {
            if (!_isDragging) return;
            _isDragging = false;
            e.Pointer.Capture(null);
            e.Handled = true;
            if (_target is { } target) _playback.SeekTo(target);
            _target = null;
            Update();
        };
        _bubble.Child = Ui.Column(4, _preview, _label);
        _track.PointerExited += (_, _) => { if (!_isDragging) _bubble.IsVisible = _track.IsActive = false; };
        Update();
    }

    private static TextBlock Time() => new()
    {
        FontSize = 14, FontWeight = FontWeight.Bold, VerticalAlignment = VerticalAlignment.Center, MinWidth = 48, FontFeatures = FontFeatureCollection.Parse("tnum"),
    };

    private double At(PointerEventArgs e) => Math.Clamp(e.GetPosition(_track).X / Math.Max(_track.Bounds.Width, 1), 0, 1) * _playback.Duration;

    private void Drag(PointerEventArgs e)
    {
        _target = At(e);
        _touched();
        Update();
        // Das Bild folgt beim Ziehen, aber nicht öfter, als der Player hinterherkommt.
        if (_playback.IsSeeking || DateTime.UtcNow - _lastSeek < TimeSpan.FromMilliseconds(180)) return;
        _lastSeek = DateTime.UtcNow;
        _playback.SeekTo(_target.Value, isExact: false);
    }

    private void ShowBubble(PointerEventArgs e)
    {
        _bubble.IsVisible = _track.IsActive = true;
        var (time, chapters) = (At(e), _playback.Chapters);
        var number = _playback.HasChapters ? JellyfinKit.Chapters.Current(chapters, time) : -1;
        _label.Text = number < 0 ? Formats.PlaybackTime(time) : $"{Formats.PlaybackTime(time)} · {chapters[number].Title}";
        _preview.Source = _sheets.Picture(_playback, time, () => _preview.Source = _sheets.Picture(_playback, time, null));
        _preview.IsVisible = _sheets.Size is not null;
        if (_sheets.Size is { } size) (_preview.Width, _preview.Height) = (240, 240 * size.Height / size.Width);
        _bubble.Measure(Size.Infinity);
        var width = _bubble.DesiredSize.Width - _bubble.Margin.Left - _bubble.Margin.Right;
        var x = _track.Bounds.X + e.GetPosition(_track).X - width / 2;
        _bubble.Margin = new Thickness(Math.Clamp(x, 0, Math.Max(Bounds.Width - width, 0)), -(_bubble.DesiredSize.Height - _bubble.Margin.Top - _bubble.Margin.Bottom) + 6, 0, 0);
        _touched();
    }

    public void ShowChapters()
    {
        var duration = _playback.Duration;
        _track.Marks = _playback.HasChapters && duration > 0 ? _playback.Chapters.Select(chapter => chapter.Start / duration).ToList() : [];
    }

    public void Update()
    {
        var duration = Math.Max(_playback.Duration, 1);
        var time = Math.Clamp(_target ?? _playback.Position, 0, duration);
        _time.Text = Formats.PlaybackTime(time);
        _rest.Text = "-" + Formats.PlaybackTime(duration - time);
        _track.Fraction = time / duration;
        // Ganz genau muss es nicht sein. So zeichnet sich die Leiste nicht bei jeder Meldung neu.
        _track.Buffered = Math.Round(_playback.Buffered / duration, 3);
    }
}
