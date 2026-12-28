using System.Numerics;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Rendering.Composition;
using Avalonia.Skia;
using SkiaSharp;
using static PluuuPlayer.Design.Shapes;

namespace PluuuPlayer.Design;

/// <summary>
/// Hintergrund ganzer Seiten: Farbe, Muster und Bewegung. Gezeichnet wird abseits der Oberfläche auf dem
/// Zeichenthread von Avalonia, damit Scrollen und Tippen nie auf den Hintergrund warten.
/// </summary>
public sealed class Backdrop : Control
{
    /// <summary>Steht still, wenn das Fenster nicht zu sehen ist oder Windows Strom oder Bewegung sparen soll.</summary>
    public static readonly StyledProperty<bool> IsStillProperty = AvaloniaProperty.Register<Backdrop, bool>(nameof(IsStill));

    public bool IsStill { get => GetValue(IsStillProperty); set => SetValue(IsStillProperty, value); }

    private CompositionCustomVisual? _visual;
    private TopLevel? _window;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        IsHitTestVisible = false;
        if (ElementComposition.GetElementVisual(this)?.Compositor is not { } compositor) return;
        _visual = compositor.CreateCustomVisual(new Painter());
        ElementComposition.SetElementChildVisual(this, _visual);
        // Zieht man das Fenster auf einen Bildschirm mit anderer Vergrößerung, wird neu und wieder scharf gezeichnet.
        _window = TopLevel.GetTopLevel(this);
        if (_window is not null) _window.ScalingChanged += ScalingChanged;
        Send();
    }

    private void ScalingChanged(object? sender, EventArgs e) => Send();

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        if (_window is not null) _window.ScalingChanged -= ScalingChanged;
        _window = null;
        _visual?.SendHandlerMessage(Painter.Stop);
        ElementComposition.SetElementChildVisual(this, null);
        _visual = null;
    }

    protected override void OnPropertyChanged(AvaloniaPropertyChangedEventArgs change)
    {
        base.OnPropertyChanged(change);
        if (change.Property == BoundsProperty || change.Property == Look.ThemeProperty || change.Property == IsStillProperty) Send();
    }

    private void Send()
    {
        if (_visual is null || Bounds.Width <= 0 || Bounds.Height <= 0) return;
        _visual.Size = new Avalonia.Vector(Bounds.Width, Bounds.Height);
        _visual.SendHandlerMessage(new Setup(Look.GetTheme(this), Bounds.Size, TopLevel.GetTopLevel(this)?.RenderScaling ?? 1, IsStill));
    }

    private sealed record Setup(AppTheme Theme, Size Size, double Scale, bool IsStill);

    private sealed class Painter : CompositionCustomVisualHandler
    {
        public static readonly object Stop = new();
        /// <summary>30 Bilder pro Sekunde wirken bei langsamen Bewegungen flüssig und brauchen halb so viel Strom wie 60.</summary>
        private static readonly TimeSpan FrameTime = TimeSpan.FromMilliseconds(1000d / 30 - 4);

        private Setup? _setup;
        private SKImage? _still;
        private MotionArt? _motion;
        private TimeSpan _drawn;
        private bool _isRunning;

        public override void OnMessage(object message)
        {
            if (message is Setup setup)
            {
                if (_setup is { } old && old.Theme == setup.Theme && old.Size == setup.Size && old.Scale == setup.Scale)
                {
                    _setup = setup;
                }
                else
                {
                    _setup = setup;
                    Release();
                    _still = DrawStill(setup);
                    var motion = setup.Theme.ActiveMotion;
                    _motion = motion == Motion.Off ? null : new MotionArt(setup.Theme, motion, setup.Size, setup.Scale);
                }
                var runs = _motion is not null && !setup.IsStill;
                if (runs && !_isRunning) RegisterForNextAnimationFrameUpdate();
                _isRunning = runs;
                Invalidate();
            }
            else if (ReferenceEquals(message, Stop))
            {
                _isRunning = false;
                _setup = null;
                Release();
            }
        }

        private void Release()
        {
            _still?.Dispose();
            _still = null;
            _motion?.Dispose();
            _motion = null;
        }

        public override void OnAnimationFrameUpdate()
        {
            if (!_isRunning) return;
            if (CompositionNow - _drawn >= FrameTime)
            {
                _drawn = CompositionNow;
                Invalidate();
            }
            RegisterForNextAnimationFrameUpdate();
        }

        public override void OnRender(ImmediateDrawingContext context)
        {
            if (_setup is not { } setup || context.TryGetFeature<ISkiaSharpApiLeaseFeature>() is not { } feature) return;
            using var lease = feature.Lease();
            var canvas = lease.SkCanvas;
            var area = new SKRect(0, 0, (float)setup.Size.Width, (float)setup.Size.Height);
            canvas.Save();
            canvas.ClipRect(area);
            if (_still is not null) canvas.DrawImage(_still, area);
            _motion?.Draw(canvas, _drawn.TotalSeconds);
            canvas.Restore();
        }

        /// <summary>Farbe und Muster einmal als Bild. Tausende Punkte bei jedem Bild neu zu zeichnen wäre zu teuer.</summary>
        private static SKImage DrawStill(Setup setup)
        {
            var (size, scale) = (setup.Size, setup.Scale);
            using var surface = SKSurface.Create(new SKImageInfo((int)Math.Ceiling(size.Width * scale), (int)Math.Ceiling(size.Height * scale)));
            var canvas = surface.Canvas;
            canvas.Clear(setup.Theme.Colors.Background.Color.ToSkia());
            canvas.Scale((float)scale);
            if (!setup.Theme.ActiveMotion.Replaces(setup.Theme.Pattern)) PatternArt.Draw(canvas, size, setup.Theme);
            return surface.Snapshot();
        }
    }
}

/// <summary>Bewegte Hintergründe, übernommen aus BackdropMotion.swift. Jedes Teil ergibt sich allein aus der Zeit.</summary>
internal sealed class MotionArt : IDisposable
{
    private enum Move { Fall, Rise, Fly, Twinkle }

    private sealed record Part(
        SKImage Image, float Width, float Height, double X, double Y, double Opacity, Move Move, double Seconds, double Phase, double Margin,
        double Sway, double SwayPhase, double Turns, bool Wobbles, bool Flaps, bool IsRight);

    private readonly Size _size;
    private readonly double _speed;
    private readonly double _amount;
    private readonly float _scale;
    private readonly List<Part> _parts = [];
    private readonly List<IDisposable> _resources = [];
    private readonly List<Action<SKCanvas, double>> _layers = [];
    private readonly SKPaint _paint = new() { IsAntialias = true };
    private static readonly SKSamplingOptions Smooth = new(SKFilterMode.Linear, SKMipmapMode.None);

    public MotionArt(AppTheme theme, Motion motion, Size size, double scale)
    {
        (_size, _scale) = (size, (float)scale);
        (_speed, _amount) = (theme.MotionSpeed.Factor(), theme.MotionAmount.Factor());
        var colors = theme.Colors;
        SKColor accent = colors.Accent.Color.ToSkia(), highlight = colors.Highlight.Color.ToSkia(), ink = colors.Background.Text.ToSkia();
        var yellow = new SKColor(0xFFFFD23F);

        switch (motion)
        {
            case Motion.Stars:
                Scatter([Star(SKColors.White), Star(highlight)], 34, 0.35, 1, 0.9, 3, 7, Move.Twinkle);
                for (var index = 0; index < Math.Ceiling(2 * _amount); index++) ShootingStar(index);
                break;
            case Motion.Petals:
                Scatter([PetalImage(highlight), PetalImage(accent)], 22, 0.45, 1, 0.4, 11, 20, Move.Fall, sway: 46, spins: true);
                break;
            case Motion.Confetti:
                Scatter([Sprinkle(accent), Sprinkle(highlight), Sprinkle(yellow)], 28, 0.6, 1, 0.5, 9, 17, Move.Fall, sway: 18, spins: true);
                break;
            case Motion.Bubbles: Scatter([Bubble(ink)], 18, 0.25, 1, 0.24, 12, 24, Move.Rise, sway: 22); break;
            case Motion.Snow: Scatter([Glow(SKColors.White)], 46, 0.12, 0.4, 0.8, 9, 20, Move.Fall, sway: 26); break;
            case Motion.Embers: Scatter([Glow(accent), Glow(highlight)], 34, 0.12, 0.42, 0.8, 6, 13, Move.Rise, sway: 30); break;
            case Motion.Bats:
                Scatter([Glow(accent)], 12, 0.1, 0.25, 0.6, 9, 16, Move.Rise, sway: 24);
                Scatter([Bat(ink)], 6, 0.35, 0.8, 0.4, 10, 18, Move.Fly, flaps: true);
                break;
            case Motion.Doodles:
                Scatter(Doodles([accent, new SKColor(0xFFE5383B), ink]), 14, 0.5, 1, 0.38, 6, 11, Move.Twinkle, wobbles: true);
                break;
            case Motion.Data: DataStream(accent, highlight); break;
            case Motion.Grid:
                NeonGrid(accent);
                Scatter([Star(SKColors.White)], 18, 0.3, 0.7, 0.5, 3, 7, Move.Twinkle, height: 0.5);
                break;
            case Motion.Clouds:
                // Bei Stilen ohne Muster bleibt auch die Bewegung zurückhaltend.
                Clouds([accent, highlight, colors.Surface.Color.ToSkia(), accent], theme.Pattern == Pattern.None ? 0.24 : 0.5);
                break;
            case Motion.Stripes: StripesMove(ink); break;
            case Motion.SpeedLines: SpeedLines(ink); break;
            case Motion.Spotlight:
                Spotlights(accent);
                Scatter([Glow(accent)], 20, 0.08, 0.2, 0.55, 7, 13, Move.Twinkle);
                break;
        }
    }

    public void Draw(SKCanvas canvas, double time)
    {
        foreach (var layer in _layers) layer(canvas, time);
        foreach (var part in _parts) Draw(canvas, part, time);
    }

    public void Dispose()
    {
        foreach (var resource in _resources) resource.Dispose();
        _paint.Dispose();
    }

    // Zeit

    private static double Loop(double time, double seconds, double phase)
    {
        var value = time / seconds + phase;
        return value - Math.Floor(value);
    }

    /// <summary>Pendelt zwischen -1 und 1. Ein Schwung hin und zurück dauert zweimal <paramref name="seconds"/>.</summary>
    private static double Swing(double time, double seconds, double phase) => Math.Sin(Math.PI * 2 * (time / (seconds * 2) + phase));

    /// <summary>Wert zwischen Stützpunkten, die gleichmäßig oder nach <paramref name="times"/> verteilt sind.</summary>
    private static double Keyframes(double phase, double[] values, double[] times)
    {
        for (var index = 1; index < times.Length; index++)
            if (phase <= times[index])
                return values[index - 1] + (values[index] - values[index - 1]) * (phase - times[index - 1]) / Math.Max(times[index] - times[index - 1], 1e-6);
        return values[^1];
    }

    // Viele kleine Teile

    private void Scatter(
        SKImage[] images, int count, double smallest, double largest, double opacity, double shortest, double longest, Move move,
        double sway = 0, bool spins = false, bool flaps = false, bool wobbles = false, double height = 1)
    {
        // Ein großes Fenster bekommt mehr Teile als ein kleines, aber nie so viele, dass es ruckelt.
        var area = Math.Clamp(_size.Width * _size.Height / (390 * 844), 0.4, 2.6);
        var total = Math.Min((int)(count * _amount * area), 110);
        for (var index = 0; index < total; index++)
        {
            double Random(int slot) => Noise(index * 11 + slot + 40);
            var image = images[index % images.Length];
            var factor = smallest + (largest - smallest) * Random(1);
            float width = (float)(image.Width / _scale * factor), tall = (float)(image.Height / _scale * factor);
            _parts.Add(new Part(
                image, width, tall, _size.Width * Random(2), _size.Height * Random(3) * height, opacity * (0.5 + 0.5 * Random(4)), move,
                (shortest + (longest - shortest) * Random(5)) / _speed, Random(6), tall + 20,
                sway * (0.5 + Random(7)), Random(8), spins ? (index % 2 == 0 ? 360 : -360) : 0, wobbles, flaps, index % 2 == 0));
        }
    }

    private void Draw(SKCanvas canvas, Part part, double time)
    {
        double x = part.X, y = part.Y, opacity = part.Opacity, angle = 0, stretch = 1;
        var phase = Loop(time, part.Seconds, part.Phase);
        switch (part.Move)
        {
            case Move.Fall: y = -part.Margin + (_size.Height + 2 * part.Margin) * phase; break;
            case Move.Rise: y = _size.Height + part.Margin - (_size.Height + 2 * part.Margin) * phase; break;
            case Move.Fly:
                var edge = part.Width + 20;
                x = part.IsRight ? -edge + (_size.Width + 2 * edge) * phase : _size.Width + edge - (_size.Width + 2 * edge) * phase;
                y += 30 * Swing(time, part.Seconds / 4, part.Phase);
                break;
            case Move.Twinkle: opacity *= Keyframes(phase, [0, 1, 0.65, 1, 0], [0, 0.25, 0.5, 0.75, 1]); break;
        }
        if (part.Sway > 0) x += part.Sway * Swing(time, part.Seconds / 3, part.SwayPhase);
        if (part.Turns != 0) angle = part.Turns * Loop(time, part.Seconds * 0.6, part.Phase);
        if (part.Wobbles) angle += 0.25 * 180 / Math.PI * Swing(time, part.Seconds / 5, part.Phase);
        if (part.Flaps) stretch = 0.65 + 0.4 * Swing(time, 0.22, part.Phase);

        canvas.Save();
        canvas.Translate((float)x, (float)y);
        if (angle != 0) canvas.RotateDegrees((float)angle);
        if (stretch != 1) canvas.Scale(1, (float)stretch);
        _paint.Color = SKColors.White.WithAlpha((byte)(Math.Clamp(opacity, 0, 1) * 255));
        canvas.DrawImage(part.Image, new SKRect(-part.Width / 2, -part.Height / 2, part.Width / 2, part.Height / 2), Smooth, _paint);
        canvas.Restore();
    }

    private void ShootingStar(int index)
    {
        const double angle = Math.PI * 0.2;
        double startX = _size.Width * Noise(index * 5 + 900) * 0.6, startY = _size.Height * Noise(index * 5 + 901) * 0.45;
        var reach = Math.Max(_size.Width, 500) * 0.8;
        double seconds = (9 + 6 * Noise(index + 910)) / _speed, phase = Noise(index + 920);
        var trail = Keep(new SKPaint
        {
            Shader = Keep(SKShader.CreateLinearGradient(new(-65, 0), new(65, 0), [SKColors.White.WithAlpha(0), SKColors.White], SKShaderTileMode.Clamp)),
            IsAntialias = true,
        });
        _layers.Add((canvas, time) =>
        {
            // Fliegt kurz und wartet dann, bis sie wieder an der Reihe ist.
            var now = Loop(time, seconds, phase);
            var opacity = Keyframes(now, [0, 0.9, 0, 0], [0, 0.04, 0.1, 1]);
            if (opacity <= 0) return;
            canvas.Save();
            canvas.Translate((float)(startX + Math.Cos(angle) * reach * now * 10), (float)(startY + Math.Sin(angle) * reach * now * 10));
            canvas.RotateDegrees(36);
            trail.Color = SKColors.White.WithAlpha((byte)(opacity * 255));
            canvas.DrawRoundRect(-65, -1, 130, 2, 1, 1, trail);
            canvas.Restore();
        });
    }

    // Große Formen

    /// <summary>Lichtpunkte, die an den Leiterbahnen entlanglaufen.</summary>
    private void DataStream(SKColor first, SKColor second)
    {
        var traces = PatternArt.CircuitTraces(_size);
        SKImage[] images = [Glow(first), Glow(second)];
        for (var number = 0; number < Math.Min((int)(28 * _amount), traces.Length * 2); number++)
        {
            var index = number;
            var trace = traces[index * 7 % traces.Length];
            var lengths = trace.Zip(trace.Skip(1), (a, b) => (double)SKPoint.Distance(a, b)).ToArray();
            var total = lengths.Sum();
            double seconds = (2.6 + 3 * Noise(index + 50)) / _speed, phase = Noise(index + 80);
            _layers.Add((canvas, time) =>
            {
                var now = Loop(time, seconds, phase);
                var rest = now * total;
                var leg = 0;
                while (leg < lengths.Length - 1 && rest > lengths[leg]) rest -= lengths[leg++];
                var part = (float)(rest / lengths[leg]);
                var point = new SKPoint(trace[leg].X + (trace[leg + 1].X - trace[leg].X) * part, trace[leg].Y + (trace[leg + 1].Y - trace[leg].Y) * part);
                _paint.Color = SKColors.White.WithAlpha((byte)(Keyframes(now, [0, 1, 1, 0], [0, 0.15, 0.8, 1]) * 255));
                canvas.DrawImage(images[index % 2], new SKRect(point.X - 9, point.Y - 9, point.X + 9, point.Y + 9), Smooth, _paint);
            });
        }
    }

    private void NeonGrid(SKColor color)
    {
        var columns = Keep(PatternArt.GridColumns(_size));
        var line = Keep(new SKPaint { Color = color.WithAlpha(102), IsStroke = true, StrokeWidth = 1.2f, IsAntialias = true });
        _layers.Add((canvas, time) =>
        {
            canvas.DrawPath(columns, line);
            using var rows = PatternArt.GridRows(_size, Loop(time, 1.4 / _speed, 0));
            canvas.DrawPath(rows, line);
        });
    }

    private void Clouds(SKColor[] colors, double opacity)
    {
        var radius = (float)(Math.Max(_size.Width, _size.Height) * 0.95 / 2);
        for (var number = 0; number < (_amount < 1 ? 2 : _amount > 1 ? 4 : 3); number++)
        {
            var index = number;
            var cloud = Keep(new SKPaint
            {
                Shader = Keep(SKShader.CreateRadialGradient(default, radius, [colors[index], colors[index].WithAlpha(0)], SKShaderTileMode.Clamp)),
                Color = SKColors.White.WithAlpha((byte)(opacity * 255)),
                IsDither = true,
            });
            Vector2 Stop(int step) => new(
                (float)(_size.Width * Noise(index * 9 + step % 3 * 2 + 300)), (float)(_size.Height * Noise(index * 9 + step % 3 * 2 + 301)));
            _layers.Add((canvas, time) =>
            {
                var way = Loop(time, (26 + 8 * index) / _speed, Noise(index + 330)) * 3;
                var leg = (int)way;
                var center = CatmullRom(Stop(leg + 2), Stop(leg), Stop(leg + 1), Stop(leg + 2), (float)(way - leg));
                canvas.Save();
                canvas.Translate(center.X, center.Y);
                canvas.Scale((float)(1 + 0.18 * Swing(time, 7 / _speed, Noise(index + 340))));
                canvas.DrawCircle(0, 0, radius, cloud);
                canvas.Restore();
            });
        }

        static Vector2 CatmullRom(Vector2 a, Vector2 b, Vector2 c, Vector2 d, float t) =>
            0.5f * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (3 * b - a - 3 * c + d) * t * t * t);
    }

    private void StripesMove(SKColor color)
    {
        // Breiter als das Fenster und um genau einen Streifen verschoben, so sieht man keinen Übergang.
        const double period = 52;
        var path = Keep(PatternArt.Stripes(new Size(_size.Width + period * 2, _size.Height)));
        var fill = Keep(new SKPaint { Color = color.WithAlpha(23), IsAntialias = true });
        _layers.Add((canvas, time) =>
        {
            canvas.Save();
            canvas.Translate((float)(period * (Loop(time, 5 / _speed, 0) - 1)), 0);
            canvas.DrawPath(path, fill);
            canvas.Restore();
        });
    }

    /// <summary>Striche, die wie im Manga aus der Mitte herausschießen.</summary>
    private void SpeedLines(SKColor color)
    {
        double x = _size.Width * 0.72, y = _size.Height * 0.2, reach = _size.Width + _size.Height;
        var line = Keep(new SKPaint { Color = color.WithAlpha(51), IsStroke = true, StrokeCap = SKStrokeCap.Round, IsAntialias = true });
        for (var number = 0; number < (int)(26 * _amount); number++)
        {
            var index = number;
            var angle = Math.PI * 2 * Noise(index * 3 + 500);
            var width = (float)(1.5 + 3 * Noise(index * 3 + 501));
            double seconds = (1.6 + 2.2 * Noise(index * 3 + 502)) / _speed, phase = Noise(index + 560);
            SKPoint At(double part) => new((float)(x + Math.Cos(angle) * (90 + (reach - 90) * part)), (float)(y + Math.Sin(angle) * (90 + (reach - 90) * part)));
            _layers.Add((canvas, time) =>
            {
                var now = Loop(time, seconds, phase);
                double head = Keyframes(now, [0, 1, 1], [0, 0.45, 1]), tail = Keyframes(now, [0, 0, 1, 1], [0, 0.12, 0.55, 1]);
                if (tail >= head) return;
                line.StrokeWidth = width;
                canvas.DrawLine(At(tail), At(head), line);
            });
        }
    }

    private void Spotlights(SKColor color)
    {
        float reach = (float)(_size.Height * 1.25), half = (float)(_size.Width * 0.75 / 2);
        var count = _amount > 1 ? 3 : 2;
        var beam = Keep(new SKPaint
        {
            Shader = Keep(SKShader.CreateLinearGradient(default, new(0, reach), [color.WithAlpha(66), color.WithAlpha(0)], SKShaderTileMode.Clamp)),
            IsAntialias = true, IsDither = true,
        });
        var cone = Keep(new SKPath());
        cone.AddPoly([new(-14, 0), new(14, 0), new(half, reach), new(-half, reach)], close: true);
        for (var number = 0; number < count; number++)
        {
            var index = number;
            _layers.Add((canvas, time) =>
            {
                canvas.Save();
                // Dreht sich um die Lampe oben.
                canvas.Translate((float)(_size.Width * (0.2 + 0.6 * index / (count - 1))), -40);
                canvas.RotateRadians((float)(0.32 * Swing(time, (7 + 2 * index) / _speed, index * 0.45)));
                canvas.DrawPath(cone, beam);
                canvas.Restore();
            });
        }
    }

    // Bilder der Teile

    private T Keep<T>(T resource) where T : IDisposable
    {
        _resources.Add(resource);
        return resource;
    }

    private SKImage Image(int width, int height, Action<SKCanvas, SKPaint> draw)
    {
        using var surface = SKSurface.Create(new SKImageInfo((int)Math.Ceiling(width * _scale), (int)Math.Ceiling(height * _scale)));
        surface.Canvas.Clear(SKColors.Transparent);
        surface.Canvas.Scale(_scale);
        using var paint = new SKPaint { IsAntialias = true };
        draw(surface.Canvas, paint);
        return Keep(surface.Snapshot());
    }

    private SKImage Fill(int width, int height, SKColor color, SKPath path) => Image(width, height, (canvas, paint) =>
    {
        paint.Color = color;
        canvas.DrawPath(path, paint);
        path.Dispose();
    });

    private SKImage Glow(SKColor color) => Image(40, 40, (canvas, paint) =>
    {
        paint.Shader = SKShader.CreateRadialGradient(new(20, 20), 20, [SKColors.White, color, color.WithAlpha(0)], [0, 0.35f, 1], SKShaderTileMode.Clamp);
        canvas.DrawCircle(20, 20, 20, paint);
    });

    private SKImage Star(SKColor color) => Fill(26, 26, color, Burst(new Rect(1, 1, 24, 24), 4, 0.22).ToSkia());

    private SKImage PetalImage(SKColor color)
    {
        var path = PatternArt.Petal(26);
        path.Transform(SKMatrix.CreateTranslation(14, 28));
        return Fill(34, 56, color, path);
    }

    private SKImage Sprinkle(SKColor color)
    {
        var path = new SKPath();
        path.AddRoundRect(new SKRect(1, 1, 7, 23), 3, 3);
        return Fill(8, 24, color, path);
    }

    private SKImage Bubble(SKColor color) => Image(84, 84, (canvas, paint) =>
    {
        paint.Color = color.WithAlpha(64);
        canvas.DrawCircle(42, 42, 38, paint);
        paint.Color = color;
        paint.IsStroke = true;
        paint.StrokeWidth = 4;
        canvas.DrawCircle(42, 42, 38, paint);
        paint.StrokeWidth = 6;
        paint.StrokeCap = SKStrokeCap.Round;
        canvas.DrawArc(new SKRect(16, 16, 68, 68), 189, 63, false, paint);
    });

    private SKImage Bat(SKColor color) => Fill(100, 48, color, SKPath.ParseSvgPathData(
        "M50 14L55 6L58 16Q76 2 98 8Q84 16 82 32Q74 24 66 34Q56 32 50 46Q44 32 34 34Q26 24 18 32Q16 16 2 8Q24 2 42 16L45 6Z"));

    /// <summary>Stern, Herz, Spirale und Zickzack wie mit dem Stift gezeichnet.</summary>
    private SKImage[] Doodles(SKColor[] colors)
    {
        var spiral = new SKPath();
        spiral.AddPoly([.. Enumerable.Range(0, 61).Select(step =>
        {
            double angle = step / 60d * Math.PI * 5, radius = 2 + step / 60d * 20;
            return new SKPoint((float)(28 + Math.Cos(angle) * radius), (float)(28 + Math.Sin(angle) * radius));
        })], close: false);
        var zigzag = new SKPath();
        zigzag.AddPoly([.. Enumerable.Range(0, 7).Select(step => new SKPoint(4 + step * 8, step % 2 == 0 ? 20 : 36))], close: false);
        SKPath[] shapes =
        [
            Burst(new Rect(6, 6, 44, 44), 5, 0.45).ToSkia(), SKPath.ParseSvgPathData("M28 48C-6 26 14 0 28 18C42 0 62 26 28 48"), spiral, zigzag,
        ];
        return [.. shapes.Select((path, index) => Image(56, 56, (canvas, paint) =>
        {
            paint.Color = colors[index % colors.Length];
            paint.IsStroke = true;
            paint.StrokeWidth = 2.6f;
            paint.StrokeCap = SKStrokeCap.Round;
            paint.StrokeJoin = SKStrokeJoin.Round;
            canvas.DrawPath(path, paint);
            path.Dispose();
        }))];
    }
}
