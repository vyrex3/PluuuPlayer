using Avalonia;
using Avalonia.Animation;
using Avalonia.Animation.Easings;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Controls.Presenters;
using Avalonia.Controls.Templates;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Transformation;
using Avalonia.Styling;

namespace PluuuPlayer.Design;

/// <summary>Rahmen des gewählten Stils um ein Bild oder einen Kasten: Form, Rand und Schatten.</summary>
public sealed class ThemedFrame : Panel
{
    private readonly Border _host;
    private readonly Shadow _shadow;
    private readonly Edge _edge = new();
    private readonly double _radius;
    private Geometry? _shape;

    public ThemedFrame(Control child, double radius = 14)
    {
        _radius = radius;
        _host = new Border { Child = child };
        _shadow = new Shadow(DrawShadow);
        Children.Add(_shadow);
        Children.Add(_host);
        Children.Add(_edge);
    }

    private new AppTheme Theme => Look.GetTheme(this);

    protected override void OnPropertyChanged(AvaloniaPropertyChangedEventArgs change)
    {
        base.OnPropertyChanged(change);
        if (change.Property == Look.ThemeProperty || change.Property == BoundsProperty) Shape();
    }

    private void Shape()
    {
        if (Bounds.Width <= 0 || Bounds.Height <= 0) return;
        var frame = Theme.Spec.Frame;
        _shape = Shapes.Of(frame, new Rect(Bounds.Size), _radius);
        // Abgerundete Ecken schneidet Avalonia viel schneller zu als freie Formen.
        var corner = Corner(frame);
        _host.CornerRadius = new CornerRadius(corner ?? 0);
        _host.ClipToBounds = corner is not null;
        _host.Clip = corner is null ? _shape : null;
        var (color, width) = Line(Theme);
        _edge.Set(_shape, color, width);
        _shadow.InvalidateVisual();
    }

    private double? Corner(FrameKind frame) => frame switch
    {
        FrameKind.Comic or FrameKind.Soft => _radius,
        FrameKind.Glass or FrameKind.Orbit => _radius + 8,
        FrameKind.Bubble => _radius + 12,
        FrameKind.Gold => 4,
        FrameKind.Pixel or FrameKind.Manga => 0,
        _ => null,
    };

    private static (Color Color, double Width) Line(AppTheme theme)
    {
        var colors = theme.Colors;
        var isThick = theme.HasThickOutlines;
        static Color Faint(Color color, double opacity) => Color.FromArgb((byte)(opacity * 255), color.R, color.G, color.B);
        return theme.Spec.Frame switch
        {
            FrameKind.Comic => (theme.Outline, theme.OutlineWidth),
            FrameKind.Cut => (colors.Highlight.Color, isThick ? 3 : 1.5),
            FrameKind.Soft => (Faint(colors.Background.Text, 0.12), isThick ? 2 : 1),
            FrameKind.Pixel => (colors.Highlight.Color, isThick ? 2.5 : 1),
            FrameKind.Gold => (Faint(colors.Accent.Color, 0.7), isThick ? 2 : 1),
            FrameKind.Manga => (theme.Outline, isThick ? 5 : 2),
            FrameKind.Orbit => (Faint(colors.Highlight.Color, 0.8), isThick ? 3 : 1.5),
            FrameKind.Drip => (colors.Accent.Color, isThick ? 3 : 1.5),
            FrameKind.Bubble => (Colors.White, isThick ? 6 : 4),
            FrameKind.Glass => (Faint(Colors.White, 0.5), isThick ? 2.5 : 1),
            FrameKind.Sketch => (theme.Outline, isThick ? 3 : 1.8),
            _ => (colors.Accent.Color, isThick ? 3 : 1.5),
        };
    }

    private void DrawShadow(DrawingContext context)
    {
        if (_shape is null) return;
        var theme = Theme;
        var (accent, highlight) = (theme.Colors.Accent.Color, theme.Colors.Highlight.Color);
        var frame = theme.Spec.Frame;
        var area = new Rect(Bounds.Size);

        void Hard(IBrush brush, double x, double y)
        {
            using (context.PushTransform(Matrix.CreateTranslation(x, y))) context.DrawGeometry(brush, null, _shape);
        }
        void Soft(Color color, double opacity, double blur, double y = 0) => context.DrawRectangle(
            theme.Colors.Surface.Brush, null, new RoundedRect(area.Deflate(0.5), Corner(frame) ?? 10),
            new BoxShadows(new BoxShadow { Color = Color.FromArgb((byte)(opacity * 255), color.R, color.G, color.B), Blur = blur * 2, OffsetY = y }));

        switch (frame)
        {
            case FrameKind.Comic: Hard(theme.Outline.Brush(), theme.Depth, theme.Depth); break;
            case FrameKind.Cut: Hard(accent.Brush(), -3, 4); break;
            case FrameKind.Pixel: Hard(accent.Brush(), 4, 4); break;
            case FrameKind.Circuit: Hard(highlight.Brush(), 3, 3); break;
            case FrameKind.Soft or FrameKind.Gold: Soft(Colors.Black, 0.4, 9, 5); break;
            case FrameKind.Glass:
                context.DrawRectangle(Colors.Black.Brush(0.2), null, new RoundedRect(area, _radius + 8),
                    new BoxShadows(new BoxShadow { Color = Color.FromArgb(110, 0, 0, 0), Blur = 26, OffsetY = 8 }));
                break;
            case FrameKind.Orbit: Soft(highlight, 0.6, 12); break;
            case FrameKind.Drip:
                context.DrawRectangle(null, null, new RoundedRect(area.Deflate(new Thickness(2, 2, 2, 12)), 10),
                    new BoxShadows(new BoxShadow { Color = Color.FromArgb(115, accent.R, accent.G, accent.B), Blur = 20 }));
                break;
            case FrameKind.Bubble: Soft(accent, 0.4, 5, 6); break;
            case FrameKind.Manga: context.DrawRectangle(Brushes.White, null, area.Inflate(7)); break;
            case FrameKind.Sketch:
                using (context.PushTransform(Matrix.CreateTranslation(2.5, 2)))
                    context.DrawGeometry(null, new Pen(theme.Outline.Brush(0.35), 1.5), _shape);
                break;
        }
    }

    private sealed class Shadow : Control
    {
        private readonly Action<DrawingContext> _draw;

        public Shadow(Action<DrawingContext> draw) => (_draw, IsHitTestVisible) = (draw, false);

        public override void Render(DrawingContext context) => _draw(context);
    }

    /// <summary>Der Rand liegt über dem Inhalt.</summary>
    private sealed class Edge : Control
    {
        private Geometry? _shape;
        private Pen? _pen;

        public Edge() => IsHitTestVisible = false;

        public void Set(Geometry shape, Color color, double width)
        {
            (_shape, _pen) = (shape, new Pen(color.Brush(), width));
            InvalidateVisual();
        }

        public override void Render(DrawingContext context)
        {
            if (_shape is not null) context.DrawGeometry(null, _pen, _shape);
        }
    }
}

/// <summary>Kasten für Texte und Listen in der Flächenfarbe des Designs.</summary>
public sealed class ThemedPanel : View
{
    private readonly Control _content;
    private readonly double _padding;

    public ThemedPanel(Control content, double padding = 16) => (_content, _padding) = (content, padding);

    protected override Control Build()
    {
        (_content.Parent as Border)?.Child = null;
        var isGlass = Theme.Spec.Frame == FrameKind.Glass;
        var box = new Border
        {
            Child = _content,
            // Unten braucht der tropfende Rand etwas mehr Platz.
            Padding = new Thickness(_padding, _padding, _padding, _padding + (Theme.Spec.Frame == FrameKind.Drip ? 12 : 0)),
            Background = isGlass ? GlassBrush(Theme) : Colors.Surface.Brush,
        };
        TextElement.SetForeground(box, Colors.Surface.Text.Brush());
        return new ThemedFrame(box, 18);
    }

    /// <summary>Milchglas ohne Weichzeichner: ein heller Schleier über dem Hintergrund.</summary>
    public static IBrush GlassBrush(AppTheme theme, double opacity = 0.62)
    {
        var surface = theme.Colors.Surface.Color;
        byte Mix(byte value) => (byte)(value + (255 - value) * 0.14);
        return Color.FromRgb(Mix(surface.R), Mix(surface.G), Mix(surface.B)).Brush(opacity);
    }
}

/// <summary>Grundlage aller Knöpfe: Tastatur, Fokus und Screenreader übernimmt Avalonia, das Aussehen die App.</summary>
public abstract class PlainButton : Button
{
    protected override Type StyleKeyOverride => typeof(Button);

    /// <summary>Ersetzt das fertige Aussehen von Avalonia. Schriftfarbe und Größe kommen dann aus der Umgebung.</summary>
    private static readonly ControlTheme Bare = new(typeof(Button))
    {
        Setters =
        {
            new Setter(TemplateProperty, new FuncControlTemplate<Button>((button, _) => new ContentPresenter
            {
                [!ContentPresenter.ContentProperty] = button[!ContentProperty],
                [!ContentPresenter.PaddingProperty] = button[!PaddingProperty],
                [!ContentPresenter.HorizontalContentAlignmentProperty] = button[!HorizontalContentAlignmentProperty],
                [!ContentPresenter.VerticalContentAlignmentProperty] = button[!VerticalContentAlignmentProperty],
            })),
        },
    };

    protected PlainButton(Control content, Action? action)
    {
        Theme = Bare;
        ClipToBounds = false;
        Content = content;
        Padding = default;
        Background = Brushes.Transparent;
        FocusAdorner = null;
        Cursor = new Cursor(StandardCursorType.Hand);
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        VerticalContentAlignment = VerticalAlignment.Stretch;
        RenderTransform = TransformOperations.Identity;
        Transitions = [new TransformOperationsTransition { Property = RenderTransformProperty, Duration = TimeSpan.FromMilliseconds(190), Easing = new BackEaseOut() }];
        if (action is not null) Click += (_, e) =>
        {
            e.Handled = true;
            action();
        };
    }

    /// <summary>Rahmen um das, was mit der Tastatur gerade ausgewählt ist.</summary>
    protected bool ShowsFocus { get; private set; }

    protected override void OnGotFocus(FocusChangedEventArgs e)
    {
        base.OnGotFocus(e);
        ShowsFocus = e.NavigationMethod is NavigationMethod.Tab or NavigationMethod.Directional;
        InvalidateVisual();
    }

    protected override void OnLostFocus(FocusChangedEventArgs e)
    {
        base.OnLostFocus(e);
        ShowsFocus = false;
        InvalidateVisual();
    }

    protected override void OnPropertyChanged(AvaloniaPropertyChangedEventArgs change)
    {
        base.OnPropertyChanged(change);
        if (change.Property == IsPressedProperty || change.Property == IsPointerOverProperty || change.Property == Look.ThemeProperty
            || change.Property == IsEnabledProperty)
        {
            StateChanged();
            InvalidateVisual();
        }
    }

    protected virtual void StateChanged() { }

    protected void DrawFocus(DrawingContext context, Geometry shape)
    {
        if (!ShowsFocus) return;
        var width = Math.Max(Bounds.Width, 1);
        var height = Math.Max(Bounds.Height, 1);
        // Etwas größer als der Knopf, damit der Ring außen herum läuft.
        var scale = Matrix.CreateTranslation(-width / 2, -height / 2) * Matrix.CreateScale((width + 10) / width, (height + 10) / height)
            * Matrix.CreateTranslation(width / 2, height / 2);
        using (context.PushTransform(scale)) context.DrawGeometry(null, new Pen(Look.GetTheme(this).Colors.Highlight.Brush, 3), shape);
    }
}

/// <summary>Knopf im Aussehen des Designs.</summary>
public sealed class ThemedButton : PlainButton
{
    public static readonly StyledProperty<bool> IsProminentProperty = AvaloniaProperty.Register<ThemedButton, bool>(nameof(IsProminent));

    public bool IsProminent { get => GetValue(IsProminentProperty); set => SetValue(IsProminentProperty, value); }

    public ThemedButton(Control content, bool isProminent = false, Action? action = null) : base(content, action)
    {
        IsProminent = isProminent;
        MinHeight = 44;
        HorizontalContentAlignment = HorizontalAlignment.Center;
        VerticalContentAlignment = VerticalAlignment.Center;
        HorizontalAlignment = HorizontalAlignment.Left;
        StateChanged();
    }

    public ThemedButton(string text, bool isProminent = false, Action? action = null, string? symbol = null)
        : this(symbol is null ? Ui.Text(text, 15, FontWeight.ExtraBold, lines: 1) : Ui.Label(symbol, text, 15, FontWeight.ExtraBold), isProminent, action) { }

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        StateChanged();
    }

    protected override void OnPropertyChanged(AvaloniaPropertyChangedEventArgs change)
    {
        base.OnPropertyChanged(change);
        if (change.Property == IsProminentProperty) StateChanged();
    }

    protected override void StateChanged()
    {
        var theme = Look.GetTheme(this);
        Padding = new Thickness(theme.ButtonShape == ButtonShape.Slanted ? 26 : 18, 0);
        FontStyle = theme.Spec.IsItalic ? FontStyle.Italic : FontStyle.Normal;
        Foreground = (theme.ButtonLook == ButtonLook.Outline ? theme.Colors.Background.Text : Fill(theme).Text).Brush();
        Opacity = IsEnabled ? 1 : 0.5;
        var depth = theme.ButtonLook == ButtonLook.Comic ? theme.Depth : 0;
        // Immer dieselben Schritte in derselben Reihenfolge, nur dann gehen die Zustände weich ineinander über.
        var (y, scale) = IsPressed ? (depth, depth > 0 ? 1 : 0.95) : IsPointerOver ? (depth > 0 ? -1 : 0, 1.05) : (0d, 1d);
        RenderTransform = TransformOperations.Parse(FormattableString.Invariant($"translateY({y}px) scale({scale})"));
        InvalidateVisual();
    }

    private Rgb Fill(AppTheme theme) => IsProminent ? theme.Colors.Accent : theme.Colors.Surface;

    public override void Render(DrawingContext context)
    {
        var theme = Look.GetTheme(this);
        var look = theme.ButtonLook;
        var color = Fill(theme);
        var area = new Rect(Bounds.Size);
        if (area.Width <= 0 || area.Height <= 0) return;
        var shape = Shapes.Of(theme.ButtonShape, area);

        if (look == ButtonLook.Comic && !IsPressed)
            using (context.PushTransform(Matrix.CreateTranslation(0, theme.Depth))) context.DrawGeometry(theme.Outline.Brush(), null, shape);
        if (look == ButtonLook.Glow && IsProminent)
            context.DrawRectangle(null, null, new RoundedRect(area.Deflate(4), area.Height / 2.5), new BoxShadows(new BoxShadow
            {
                Color = Color.FromArgb(204, color.Color.R, color.Color.G, color.Color.B), Blur = 22,
            }));

        var fill = look switch
        {
            ButtonLook.Outline => color.Color.Brush(0.18),
            ButtonLook.Glass => IsProminent ? color.Color.Brush(0.82) : ThemedPanel.GlassBrush(theme, 0.55),
            _ => color.Brush,
        };
        var pen = look switch
        {
            ButtonLook.Comic => new Pen(theme.Outline.Brush(), theme.OutlineWidth),
            ButtonLook.Outline => new Pen(IsProminent ? theme.Colors.Accent.Brush : theme.Colors.Background.Text.Brush(0.6), theme.HasThickOutlines ? 2.5 : 1.5),
            ButtonLook.Glow or ButtonLook.Glass => new Pen(Colors.White.Brush(0.7), 1.5),
            _ => null,
        };
        context.DrawGeometry(fill, pen, shape);
        if (IsPointerOver) context.DrawGeometry(Colors.White.Brush(0.12), null, shape);
        DrawFocus(context, shape);
    }
}

/// <summary>Drückt sich beim Klicken leicht ein. Für Kacheln, die ihren Rahmen selbst mitbringen.</summary>
public sealed class SquishButton : PlainButton
{
    private readonly double _hoverScale;
    private readonly bool _lifts;

    /// <param name="lifts">Hebt sich beim Darüberfahren und kippt dabei leicht, wie eine Karte in der Hand.</param>
    public SquishButton(Control content, Action? action = null, double hoverScale = 1.03, bool lifts = false) : base(content, action) =>
        (_hoverScale, _lifts) = (hoverScale, lifts);

    protected override void StateChanged()
    {
        var isLifted = _lifts && IsPointerOver && !IsPressed && Animate.IsFull(this);
        var scale = IsPressed ? 0.95 : IsPointerOver ? isLifted ? 1.05 : _hoverScale : 1;
        RenderTransform = TransformOperations.Parse(FormattableString.Invariant($"translateY({(isLifted ? -5 : 0)}px) scale({scale}) rotate({(isLifted ? -0.8 : 0)}deg)"));
    }

    public override void Render(DrawingContext context)
    {
        // Ohne Fläche käme ein Klick neben Text und Symbol nicht an.
        context.DrawRectangle(Brushes.Transparent, null, new Rect(Bounds.Size));
        DrawFocus(context, Shapes.Rounded(new Rect(Bounds.Size), 14));
    }
}

/// <summary>Zeichnet eine Form hinter ihren Inhalt.</summary>
public sealed class ShapeBox : Decorator
{
    private readonly Action<DrawingContext, Rect> _draw;

    public ShapeBox(Control? child, Thickness padding, Action<DrawingContext, Rect> draw)
    {
        (_draw, Child, Padding) = (draw, child, padding);
        HorizontalAlignment = HorizontalAlignment.Left;
        VerticalAlignment = VerticalAlignment.Center;
    }

    public override void Render(DrawingContext context) => _draw(context, new Rect(Bounds.Size));
}

/// <summary>Überschrift eines Abschnitts, je Stil anders gestaltet.</summary>
public sealed class SectionTitle : View
{
    private readonly string _text;

    public SectionTitle(string text)
    {
        _text = text;
        HorizontalAlignment = HorizontalAlignment.Left;
        Avalonia.Automation.AutomationProperties.SetHeadingLevel(this, 2);
    }

    protected override Control Build()
    {
        var (accent, highlight, surface) = (Colors.Accent, Colors.Highlight, Colors.Surface);
        TextBlock Title(string text, double size, FontWeight weight, IBrush brush) => new()
        {
            Text = text, FontSize = size, FontWeight = weight, Foreground = brush, TextTrimming = TextTrimming.CharacterEllipsis,
        };
        static Control Tilted(Control control, double degrees)
        {
            control.RenderTransform = new RotateTransform(degrees);
            return control;
        }
        static Control Narrow(Control control, double width) => new LayoutTransformControl { Child = control, LayoutTransform = new ScaleTransform(width, 1) };
        static T Glowing<T>(T control, Color color, double blur) where T : Control
        {
            control.Effect = new DropShadowEffect { Color = color, BlurRadius = blur, OffsetX = 0, OffsetY = 0, Opacity = 0.9 };
            return control;
        }

        var onPage = Colors.Background.Text.Brush();
        switch (Theme.Spec.Heading)
        {
            case HeadingKind.Sticker:
                return Tilted(new ThemedFrame(new Border
                {
                    Background = highlight.Brush, Padding = new Thickness(14, 5), Child = Title(_text, 20, FontWeight.Black, highlight.Text.Brush()),
                }, 10), -1.5);
            case HeadingKind.Ribbon:
                var ribbon = Title(_text, 22, FontWeight.Black, accent.Text.Brush());
                ribbon.FontStyle = FontStyle.Italic;
                return new ShapeBox(Narrow(ribbon, 0.86), new Thickness(20, 4, 30, 5), (context, area) =>
                {
                    context.DrawGeometry(highlight.Brush, null, Shapes.Slanted(area.Translate(new Vector(7, 4))).ToGeometry());
                    context.DrawGeometry(accent.Brush, null, Shapes.Slanted(area).ToGeometry());
                });
            case HeadingKind.Caption:
                return new ShapeBox(Narrow(Title(_text.ToUpper(), 21, FontWeight.Black, surface.Brush), 0.74), new Thickness(14, 5, 26, 6), (context, area) =>
                {
                    context.DrawRectangle(accent.Brush, null, area);
                    context.DrawRectangle(highlight.Brush, null, new Rect(area.Right - 12, area.Bottom - 12, 12, 12));
                });
            case HeadingKind.Terminal:
                return Glowing(Title("▶ " + _text.ToUpper(), 19, FontWeight.Bold, highlight.Brush), highlight.Color, 12);
            case HeadingKind.Rule:
                return Ui.Row(12,
                    new Border { Background = accent.Brush, Width = 3, Height = 24 }, Title(_text, 22, FontWeight.SemiBold, onPage),
                    new Border { Background = accent.Color.Brush(0.5), Height = 1, Width = 240, VerticalAlignment = VerticalAlignment.Center });
            case HeadingKind.Orbit:
                var orbit = Title(_text, 20, FontWeight.Bold, onPage);
                orbit.LetterSpacing = 1.5;
                return Ui.Row(10, new ShapeBox(null, default, (context, area) =>
                {
                    context.DrawEllipse(accent.Brush, null, area.Center, 8, 8);
                    using (context.PushTransform(Matrix.CreateRotation(-20 * Math.PI / 180) * Matrix.CreateTranslation(area.Center)))
                        context.DrawEllipse(null, new Pen(highlight.Brush, 2), default, 15, 4.5);
                }).Sized(30, 26), orbit);
            case HeadingKind.Glow:
                var glow = Title(_text, 23, FontWeight.Black, accent.Brush);
                glow.FontStyle = FontStyle.Italic;
                return Tilted(Glowing(glow, accent.Color, 14), -1);
            case HeadingKind.Candy:
                return new ShapeBox(Title(_text, 19, FontWeight.Black, Brushes.White), new Thickness(18, 6, 18, 7), (context, area) =>
                    context.DrawRectangle(accent.Brush, new Pen(Brushes.White, 4), new RoundedRect(area, area.Height / 2), new BoxShadows(new BoxShadow
                    {
                        Color = Color.FromArgb(102, accent.Color.R, accent.Color.G, accent.Color.B), Blur = 8, OffsetY = 5,
                    })));
            case HeadingKind.Glass:
                return new ShapeBox(Title(_text, 19, FontWeight.SemiBold, onPage), new Thickness(16, 6, 16, 7), (context, area) =>
                    context.DrawRectangle(ThemedPanel.GlassBrush(Theme, 0.5), new Pen(Avalonia.Media.Colors.White.Brush(0.45), 1), new RoundedRect(area, area.Height / 2)));
            case HeadingKind.Marker:
                return new ShapeBox(Title(_text, 23, FontWeight.Bold, onPage), new Thickness(6, 0), (context, area) =>
                    context.DrawGeometry(highlight.Brush, null, Shapes.Wobbly(new Rect(area.X, area.Bottom - 15, area.Width, 14)).ToGeometry()));
            case HeadingKind.Hazard:
                var hazard = Ui.Row(0,
                    new Border { Background = surface.Brush, Padding = new Thickness(8, 5), Child = Title("//", 16, FontWeight.Black, accent.Brush) },
                    new Border { Background = accent.Brush, Padding = new Thickness(10, 5), Child = Title(_text.ToUpper(), 16, FontWeight.Black, accent.Text.Brush()) });
                hazard.SizeChanged += (_, e) => hazard.Clip = Shapes.CutCorner(new Rect(e.NewSize), 9).ToGeometry();
                return hazard;
            default:
                return Title(_text, 22, FontWeight.Bold, onPage);
        }
    }
}

/// <summary>Kleine Angabe wie „4K" oder „2025".</summary>
public sealed class Sticker : View
{
    private readonly string _text;

    public Sticker(string text) => _text = text;

    protected override Control Build()
    {
        var kind = Theme.Spec.Sticker;
        var (accent, highlight, surface) = (Colors.Accent, Colors.Highlight, Colors.Surface);
        var color = kind switch
        {
            StickerKind.Soft => surface.Text, StickerKind.Boxed => accent.Color, StickerKind.Inverted => accent.Text,
            StickerKind.Glass => Avalonia.Media.Colors.White, _ => highlight.Text,
        };
        var label = new TextBlock { Text = _text, FontSize = 12, FontWeight = FontWeight.ExtraBold, Foreground = color.Brush() };
        if (kind == StickerKind.Slanted) label.FontStyle = FontStyle.Italic;
        return new ShapeBox(label, new Thickness(kind == StickerKind.Slanted ? 14 : 10, 4, kind == StickerKind.Slanted ? 14 : 10, 5), (context, area) =>
        {
            switch (kind)
            {
                case StickerKind.Pill:
                    context.DrawGeometry(highlight.Brush, Theme.HasThickOutlines ? new Pen(Theme.Outline.Brush(), 2) : null, Shapes.Capsule(area));
                    break;
                case StickerKind.Slanted: context.DrawGeometry(highlight.Brush, null, Shapes.Slanted(area).ToGeometry()); break;
                case StickerKind.Soft: context.DrawRectangle(surface.Brush, null, new RoundedRect(area, 8)); break;
                case StickerKind.Boxed: context.DrawRectangle(Colors.Background.Color.Brush(0.6), new Pen(accent.Brush, 1.5), area); break;
                case StickerKind.Inverted: context.DrawRectangle(accent.Brush, null, area); break;
                case StickerKind.Glass:
                    context.DrawRectangle(Avalonia.Media.Colors.White.Brush(0.18), new Pen(Avalonia.Media.Colors.White.Brush(0.5), 1), new RoundedRect(area, area.Height / 2));
                    break;
                case StickerKind.Marker: context.DrawGeometry(highlight.Brush, null, Shapes.Wobbly(area).ToGeometry()); break;
            }
        });
    }
}

/// <summary>Pluuu im Kostüm des gewählten Stils.</summary>
public sealed class ThemedFigure : View
{
    protected override Control Build() => new Image { Source = Look.Figure(Theme.Style), Stretch = Stretch.Uniform };
}

/// <summary>Weiße Sprechblase, deren Spitze nach links unten zur Figur zeigt.</summary>
public sealed class SpeechBubble : Decorator
{
    public const double Tall = 42;
    private const double Tip = 11;

    public SpeechBubble(string text)
    {
        Height = Tall;
        var label = Ui.Text(text, 14.5, FontWeight.ExtraBold, lines: 1);
        label.Foreground = Rgb.Ink.Brush();
        Child = new ShapeBox(label, new Thickness(16 + Tip, 0, 16, 1), Draw).Sized(height: Tall);
        Avalonia.Automation.AutomationProperties.SetLiveSetting(this, Avalonia.Automation.AutomationLiveSetting.Polite);
        this.Popping(new RelativePoint(0, 0.5, RelativeUnit.Relative));
    }

    private static void Draw(DrawingContext context, Rect area)
    {
        const double Round = 16;
        var (left, middle) = (area.X + Tip, area.Center.Y);
        var shape = new StreamGeometry();
        using (var path = shape.Open())
        {
            void Corner(double x, double y) => path.ArcTo(new Point(x, y), new Size(Round, Round), 0, false, SweepDirection.Clockwise);
            path.BeginFigure(new Point(left + Round, area.Y), true);
            path.LineTo(new Point(area.Right - Round, area.Y));
            Corner(area.Right, area.Y + Round);
            path.LineTo(new Point(area.Right, area.Bottom - Round));
            Corner(area.Right - Round, area.Bottom);
            path.LineTo(new Point(left + Round, area.Bottom));
            Corner(left, area.Bottom - Round);
            path.LineTo(new Point(left, middle + 5));
            path.LineTo(new Point(area.X, middle + 13));
            path.LineTo(new Point(left, middle - 6));
            path.LineTo(new Point(left, area.Y + Round));
            Corner(left + Round, area.Y);
            path.EndFigure(true);
        }
        context.DrawGeometry(Brushes.White, new Pen(Rgb.Ink.Brush(), 2.5, lineJoin: PenLineJoin.Round), shape);
    }
}

/// <summary>Die Figur tanzt, solange eine Seite lädt.</summary>
public sealed class BusyMascot : Decorator
{
    public BusyMascot()
    {
        Child = Ui.Column(14, new Mascot(temper: Temper.Dancing).Sized(96, 96), new BusyRing(26));
        this.Center();
    }
}

/// <summary>Weiße Schrift, die auf jedem Bild lesbar bleibt.</summary>
public sealed class Lettering : View
{
    private readonly Func<TextBlock> _text;

    public Lettering(Func<TextBlock> text) => _text = text;

    protected override Control Build()
    {
        TextBlock Copy(IBrush brush, double x = 0, double y = 0)
        {
            var text = _text();
            text.Foreground = brush;
            if (x != 0 || y != 0) text.RenderTransform = new TranslateTransform(x, y);
            return text;
        }
        static Control Shadowed(Control control, Color color, double blur)
        {
            control.Effect = new DropShadowEffect { Color = color, BlurRadius = blur, OffsetX = 0, OffsetY = 0, Opacity = 1 };
            return control;
        }
        var black = Avalonia.Media.Colors.Black;
        switch (Theme.Spec.Lettering)
        {
            case LetteringKind.Outlined:
                var ink = Rgb.Ink.Brush();
                (double X, double Y)[] around = [(2, 2), (-2, -2), (2, -2), (-2, 2), (0, 3), (3, 0), (-3, 0), (0, -3)];
                return Ui.Layers([.. around.Select(way => Copy(ink, way.X, way.Y)), Copy(Brushes.White)]);
            case LetteringKind.Accent:
                return Ui.Layers(Shadowed(Copy(black.Brush()), black, 8), Copy(Colors.Accent.Brush, 3, 3), Copy(Brushes.White));
            case LetteringKind.Glow:
                return Ui.Layers(Shadowed(Copy(black.Brush()), black, 10), Shadowed(Copy(Brushes.White), Colors.Accent.Color, 14));
            default:
                return Ui.Layers(Shadowed(Copy(black.Brush()), black, 16), Shadowed(Copy(Brushes.White), black, 5));
        }
    }
}

/// <summary>Das Maskottchen mit einem Hinweis, für leere Seiten und Fehler.</summary>
public sealed class MascotMessage : Decorator
{
    public MascotMessage(string title, string? message = null, params Control[] actions)
    {
        var titleText = Ui.Text(title, 22, FontWeight.Black);
        var messageText = message is null ? null : Ui.Text(message, 16);
        foreach (var text in new[] { titleText, messageText }) if (text is not null) text.TextAlignment = TextAlignment.Center;
        foreach (var action in actions) action.HorizontalAlignment = HorizontalAlignment.Center;
        Child = Ui.Column(14, [new Mascot().Sized(140, 140), titleText, messageText, .. actions]);
        MaxWidth = 520;
        Padding = new Thickness(30);
        this.Center();
    }
}
