using Avalonia;
using Avalonia.Animation;
using Avalonia.Animation.Easings;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Media.Transformation;
using Avalonia.Rendering.Composition;
using Avalonia.Rendering.Composition.Animations;

namespace PluuuPlayer.Design;

/// <summary>Wie viel sich in Seiten, Kacheln und Knöpfen bewegt.</summary>
public enum Liveliness { Full, Calm, Off }

/// <summary>
/// Kurze Auftritte für Seiten und Kacheln. Sie laufen auf dem Zeichenthread und verändern das Layout nicht. Am Ende steht alles genau dort,
/// wo es ohne Animation auch stünde.
/// </summary>
public static class Animate
{
    /// <summary>Windows spart Strom oder der Benutzer hat dort „Animationseffekte" ausgeschaltet.</summary>
    public static bool IsReduced { get; set; }

    private static Liveliness Level(Control control) => IsReduced ? Liveliness.Off : Look.GetTheme(control).Liveliness;
    public static bool IsFull(Control control) => Level(control) == Liveliness.Full;

    private static void Start(CompositionVisual visual, string property, KeyFrameAnimation animation, int milliseconds, int delay)
    {
        animation.Duration = TimeSpan.FromMilliseconds(milliseconds);
        animation.DelayTime = TimeSpan.FromMilliseconds(delay);
        animation.DelayBehavior = AnimationDelayBehavior.SetInitialValueBeforeDelay;
        visual.StartAnimation(property, animation);
    }

    /// <summary>Blendet ein und gleitet dabei an den richtigen Platz.</summary>
    /// <param name="order">Der wievielte in einer Gruppe. Spätere kommen etwas später.</param>
    public static void Enter(Control control, int order = 0, double x = 0, double y = 26, int milliseconds = 420)
    {
        var level = Level(control);
        if (level == Liveliness.Off || ElementComposition.GetElementVisual(control) is not { } visual) return;
        var delay = level == Liveliness.Full ? Math.Min(order, 14) * 38 : 0;
        var fade = visual.Compositor.CreateScalarKeyFrameAnimation();
        fade.InsertKeyFrame(0, 0);
        fade.InsertKeyFrame(1, 1, new CubicEaseOut());
        Start(visual, "Opacity", fade, milliseconds * 2 / 3, delay);
        if (level == Liveliness.Full) Slide(control, x, y, milliseconds, delay);
    }

    /// <summary>Gleitet von einer verschobenen Stelle an den eigenen Platz und schwingt leicht darüber hinaus.</summary>
    public static void Slide(Control control, double x, double y, int milliseconds = 420, int delay = 0)
    {
        if (!IsFull(control) || ElementComposition.GetElementVisual(control) is not { } visual) return;
        var slide = visual.Compositor.CreateVector3DKeyFrameAnimation();
        slide.InsertKeyFrame(0, new Vector3D(x, y, 0));
        slide.InsertKeyFrame(1, default, new BackEaseOut());
        Start(visual, "Translation", slide, milliseconds, delay);
    }

    /// <summary>Wächst oder schrumpft auf die richtige Größe.</summary>
    /// <param name="size">Größe des Elements, denn vor dem ersten Layout ist sie noch nicht bekannt.</param>
    public static void Grow(Control control, Size size, double from, int milliseconds, bool springs = true)
    {
        if (!IsFull(control) || ElementComposition.GetElementVisual(control) is not { } visual) return;
        visual.CenterPoint = new Vector3D(size.Width / 2, size.Height / 2, 0);
        var grow = visual.Compositor.CreateVector3DKeyFrameAnimation();
        grow.InsertKeyFrame(0, new Vector3D(from, from, 1));
        grow.InsertKeyFrame(1, new Vector3D(1, 1, 1), springs ? new BackEaseOut() : new CubicEaseOut());
        Start(visual, "Scale", grow, milliseconds, 0);
    }

    /// <summary>Tritt auf, sobald das Element zum ersten Mal zu sehen ist, und danach nie wieder.</summary>
    public static T Entering<T>(this T control, int order = 0, double x = 0, double y = 26) where T : Control
    {
        void Attached(object? sender, VisualTreeAttachmentEventArgs e)
        {
            control.AttachedToVisualTree -= Attached;
            Enter(control, order, x, y);
        }
        control.AttachedToVisualTree += Attached;
        return control;
    }

    /// <summary>Springt aus der Mitte auf, für Auswahlfenster und Sprechblasen.</summary>
    public static T Popping<T>(this T control, RelativePoint? origin = null) where T : Control
    {
        control.AttachedToVisualTree += (_, _) =>
        {
            Enter(control, y: 0, milliseconds: 260);
            if (!IsFull(control)) return;
            control.RenderTransformOrigin = origin ?? RelativePoint.Center;
            control.RenderTransform = TransformOperations.Parse("scale(0.8)");
            control.Transitions = [new TransformOperationsTransition { Property = Visual.RenderTransformProperty, Duration = TimeSpan.FromMilliseconds(320), Easing = new BackEaseOut() }];
            Avalonia.Threading.Dispatcher.UIThread.Post(() => control.RenderTransform = TransformOperations.Parse("scale(1)"), Avalonia.Threading.DispatcherPriority.Loaded);
        };
        return control;
    }
}
