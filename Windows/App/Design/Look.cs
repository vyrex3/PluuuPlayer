using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform;
using Avalonia.VisualTree;

namespace PluuuPlayer.Design;

/// <summary>Reicht das Design an alle Ansichten darunter weiter, wie die Umgebung in SwiftUI.</summary>
public static class Look
{
    public static readonly AttachedProperty<AppTheme> ThemeProperty =
        AvaloniaProperty.RegisterAttached<Control, AppTheme>("Theme", typeof(Look), new AppTheme(), inherits: true);

    /// <summary>Die Figur, wie der Benutzer sie gestaltet hat.</summary>
    public static readonly AttachedProperty<MascotLook> MascotProperty =
        AvaloniaProperty.RegisterAttached<Control, MascotLook>("Mascot", typeof(Look), new MascotLook(), inherits: true);

    /// <summary>Solange gesetzt, bewegt sich darunter nichts von selbst, etwa in einem Fenster im Hintergrund.</summary>
    public static readonly AttachedProperty<bool> IsStillProperty =
        AvaloniaProperty.RegisterAttached<Control, bool>("IsStill", typeof(Look), inherits: true);

    public static AppTheme GetTheme(AvaloniaObject target) => target.GetValue(ThemeProperty);
    public static MascotLook GetMascot(AvaloniaObject target) => target.GetValue(MascotProperty);
    public static bool GetIsStill(AvaloniaObject target) => target.GetValue(IsStillProperty);

    /// <summary>Setzt Design, Schrift und Schriftfarbe für alles darunter.</summary>
    public static T Themed<T>(this T control, AppTheme theme, Color? text = null) where T : Control
    {
        control.SetValue(ThemeProperty, theme);
        TextElement.SetFontFamily(control, theme.Spec.FontFamily);
        TextElement.SetForeground(control, new SolidColorBrush(text ?? theme.Colors.Background.Text).ToImmutable());
        return control;
    }

    public static Color WithAlpha(this Color color, double opacity) => Color.FromArgb((byte)(opacity * 255), color.R, color.G, color.B);

    public static IBrush Brush(this Color color, double opacity = 1) =>
        new SolidColorBrush(Color.FromArgb((byte)(color.A * opacity), color.R, color.G, color.B)).ToImmutable();

    private static readonly Dictionary<AppStyle, Bitmap> Figures = [];

    /// <summary>Pluuu im Kostüm eines Stils.</summary>
    public static Bitmap Figure(AppStyle style)
    {
        // Die dunklen Stile haben kein eigenes Kostüm.
        if (style is AppStyle.Dark or AppStyle.UltraDark) style = AppStyle.Modern;
        if (Figures.TryGetValue(style, out var known)) return known;
        using var stream = AssetLoader.Open(new Uri($"avares://PluuuPlayer/Assets/Figuren/P-{style.ToString().ToLowerInvariant()}.imageset/p.png"));
        return Figures[style] = new Bitmap(stream);
    }
}

/// <summary>
/// Ansicht, die ihren Inhalt aus ihrem Zustand baut, wie ein View in SwiftUI. Ändert sich das Design, baut sie sich neu.
/// </summary>
public abstract class View : Decorator
{
    /// <summary>Solange gesetzt, baut sich hier nichts neu. Sonst schlösse sich ein offener Farbwähler bei jeder Änderung.</summary>
    public static readonly AttachedProperty<bool> IsHeldProperty = AvaloniaProperty.RegisterAttached<View, Control, bool>("IsHeld", inherits: true);

    private AppTheme? _built;

    protected View() => Core.Leaks.Watch(this);

    protected new AppTheme Theme => Look.GetTheme(this);
    protected ThemeColors Colors => Theme.Colors;
    protected bool IsShown => this.IsAttachedToVisualTree();

    protected abstract Control Build();

    /// <summary>Nach jeder Änderung des Zustands aufrufen.</summary>
    protected void Refresh()
    {
        if (!IsShown) { _built = null; return; }
        _built = Theme;
        Child = Build();
    }

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        if (_built != Theme) Refresh();
    }

    protected override void OnPropertyChanged(AvaloniaPropertyChangedEventArgs change)
    {
        base.OnPropertyChanged(change);
        if ((change.Property == Look.ThemeProperty || change.Property == IsHeldProperty) && IsShown && !GetValue(IsHeldProperty) && _built != Theme) Refresh();
    }
}

/// <summary>Kurze Schreibweisen für den Aufbau von Ansichten.</summary>
public static class Ui
{
    /// <summary>
    /// Tasten gehen ab jetzt an diese Ansicht. Avalonia merkt sich sonst, was zuletzt ausgewählt war, auch wenn es längst verdeckt ist, und Escape oder die Pfeile
    /// laufen ins Leere.
    /// </summary>
    public static void TakeKeys(Control control)
    {
        (control.Focusable, control.IsTabStop, control.FocusAdorner) = (true, false, null);
        control.Focus();
    }

    public static TextBlock Text(string? text, double size = 15, FontWeight weight = FontWeight.Normal, double opacity = 1, int lines = 0) => new()
    {
        Text = text, FontSize = size, FontWeight = weight, Opacity = opacity, TextWrapping = lines == 1 ? TextWrapping.NoWrap : TextWrapping.Wrap,
        MaxLines = lines, TextTrimming = lines > 0 ? TextTrimming.CharacterEllipsis : TextTrimming.None, VerticalAlignment = VerticalAlignment.Center,
    };

    public static StackPanel Column(double spacing, params IEnumerable<Control?> children) => Stack(Orientation.Vertical, spacing, children);
    public static StackPanel Row(double spacing, params IEnumerable<Control?> children) => Stack(Orientation.Horizontal, spacing, children);

    private static StackPanel Stack(Orientation orientation, double spacing, IEnumerable<Control?> children)
    {
        var panel = new StackPanel { Orientation = orientation, Spacing = spacing };
        panel.Children.AddRange(children.OfType<Control>());
        return panel;
    }

    /// <summary>Setzt Elemente nebeneinander und bricht um, wenn die Zeile voll ist.</summary>
    public static WrapPanel Flow(double spacing, params IEnumerable<Control?> children)
    {
        var panel = new WrapPanel { ItemSpacing = spacing, LineSpacing = spacing };
        panel.Children.AddRange(children.OfType<Control>());
        return panel;
    }

    /// <summary>Legt Elemente übereinander.</summary>
    public static Panel Layers(params IEnumerable<Control?> children)
    {
        var panel = new Panel();
        panel.Children.AddRange(children.OfType<Control>());
        return panel;
    }

    /// <summary>Spalten nebeneinander, zum Beispiel "Auto,*,Auto".</summary>
    public static Grid Columns(string widths, double spacing, params Control?[] children)
    {
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions(widths), ColumnSpacing = spacing };
        for (var index = 0; index < children.Length; index++)
        {
            if (children[index] is not { } child) continue;
            Grid.SetColumn(child, index);
            grid.Children.Add(child);
        }
        return grid;
    }

    public static Icon Icon(string symbol, double size = 20, IBrush? brush = null) => new(symbol, size) { Brush = brush };

    public static Control Label(string symbol, string text, double size = 15, FontWeight weight = FontWeight.Bold) =>
        Row(8, Icon(symbol, size * 1.25), Text(text, size, weight, lines: 1));

    public static T Margin<T>(this T control, double left, double top, double right, double bottom) where T : Control
    {
        control.Margin = new Thickness(left, top, right, bottom);
        return control;
    }

    public static T Align<T>(this T control, HorizontalAlignment? horizontal = null, VerticalAlignment? vertical = null) where T : Control
    {
        if (horizontal is { } x) control.HorizontalAlignment = x;
        if (vertical is { } y) control.VerticalAlignment = y;
        return control;
    }

    public static T Center<T>(this T control) where T : Control => control.Align(HorizontalAlignment.Center, VerticalAlignment.Center);

    public static T Sized<T>(this T control, double width = double.NaN, double height = double.NaN) where T : Control
    {
        (control.Width, control.Height) = (width, height);
        return control;
    }

    /// <summary>Hinweis, der beim Darüberfahren erscheint, und Name für Screenreader.</summary>
    public static T Named<T>(this T control, string name, bool showsTip = true) where T : Control
    {
        Avalonia.Automation.AutomationProperties.SetName(control, name);
        if (showsTip) ToolTip.SetTip(control, name);
        return control;
    }

    /// <summary>
    /// Setzt den Fokus, sobald das Element fertig im Fenster steht. Früher gesetzt, geraten Vorleseprogramme durcheinander
    /// und finden im ganzen Fenster nichts mehr.
    /// </summary>
    public static T FocusWhenShown<T>(this T control) where T : Control
    {
        control.AttachedToVisualTree += (_, _) => Avalonia.Threading.Dispatcher.UIThread.Post(() => control.Focus(), Avalonia.Threading.DispatcherPriority.Loaded);
        return control;
    }

    public static ScrollViewer Scroll(Control content) => new()
    {
        Content = content, HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled,
    };
}

internal static class Limits
{
    /// <summary>Nutzt die ganze Breite, aber höchstens so viel, und bleibt links stehen.</summary>
    public static Control Within(this Control control, double width)
    {
        var grid = new Grid { ColumnDefinitions = { new ColumnDefinition(1, GridUnitType.Star) { MaxWidth = width } } };
        grid.Children.Add(control);
        return grid;
    }

    /// <summary>Lange Zeilen liest niemand gern.</summary>
    public static T Limited<T>(this T control, double width = 900) where T : Control
    {
        control.MaxWidth = width;
        control.HorizontalAlignment = HorizontalAlignment.Left;
        return control;
    }
}

/// <summary>Einfarbiges Symbol in der Farbe der Schrift.</summary>
public sealed class Icon : Control
{
    private readonly Geometry _shape;

    public IBrush? Brush { get; init; }

    static Icon() => AffectsRender<Icon>(TextElement.ForegroundProperty);

    public Icon(string symbol, double size)
    {
        _shape = Geometry.Parse(symbol);
        (Width, Height) = (size, size);
        VerticalAlignment = VerticalAlignment.Center;
    }

    public override void Render(DrawingContext context)
    {
        using (context.PushTransform(Matrix.CreateScale(Bounds.Width / 24, Bounds.Height / 24)))
            context.DrawGeometry(Brush ?? TextElement.GetForeground(this), null, _shape);
    }
}

/// <summary>Drehender Kreis, solange etwas lädt.</summary>
public sealed class BusyRing : Control
{
    private TimeSpan _start;
    private double _angle;
    private bool _isAttached;
    private bool _isTurning;

    public BusyRing(double size = 36)
    {
        (Width, Height) = (size, size);
        this.Center();
    }

    public IBrush? Brush { get; init; }

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        _start = default;
        _isAttached = true;
        Next();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        _isAttached = false;
    }

    protected override void OnPropertyChanged(AvaloniaPropertyChangedEventArgs change)
    {
        base.OnPropertyChanged(change);
        if (change.Property == IsVisibleProperty) Next();
    }

    /// <summary>Dreht sich nur, solange er zu sehen ist. Sonst liefe er im Player den ganzen Film über unsichtbar mit.</summary>
    private void Next()
    {
        if (_isTurning || !_isAttached || !IsVisible || TopLevel.GetTopLevel(this) is not { } window) return;
        _isTurning = true;
        window.RequestAnimationFrame(now =>
        {
            _isTurning = false;
            if (_start == default) _start = now;
            _angle = (now - _start).TotalSeconds * 300 % 360;
            InvalidateVisual();
            Next();
        });
    }

    public override void Render(DrawingContext context)
    {
        var thickness = Bounds.Width / 9;
        var brush = Brush ?? Look.GetTheme(this).Colors.Accent.Brush;
        var area = new Rect(Bounds.Size).Deflate(thickness);
        context.DrawEllipse(null, new Pen(TextElement.GetForeground(this)) { Thickness = thickness, Brush = Avalonia.Media.Colors.Gray.Brush(0.35) }, area);
        var geometry = new StreamGeometry();
        using (var path = geometry.Open())
        {
            Point At(double degrees) => new(
                area.Center.X + Math.Cos(degrees * Math.PI / 180) * area.Width / 2, area.Center.Y + Math.Sin(degrees * Math.PI / 180) * area.Height / 2);
            path.BeginFigure(At(_angle), false);
            path.ArcTo(At(_angle + 100), area.Size / 2, 0, false, SweepDirection.Clockwise);
            path.EndFigure(false);
        }
        context.DrawGeometry(null, new Pen(brush, thickness, lineCap: PenLineCap.Round), geometry);
    }
}
