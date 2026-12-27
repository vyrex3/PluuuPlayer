using Avalonia;
using Avalonia.Media;
using SkiaSharp;

namespace PluuuPlayer.Design;

/// <summary>Linienzug, der sich für die Oberfläche (Avalonia) und für den Hintergrund (Skia) verwenden lässt.</summary>
public sealed class Outline
{
    private enum Step { Move, Line, Quad, Cubic, Close }

    private readonly List<(Step Step, Point A, Point B, Point C)> _steps = [];

    public Outline Move(double x, double y) => Add(Step.Move, new(x, y));
    public Outline Line(double x, double y) => Add(Step.Line, new(x, y));
    public Outline Quad(Point control, Point end) => Add(Step.Quad, control, end);
    public Outline Cubic(Point first, Point second, Point end) => Add(Step.Cubic, first, second, end);
    public Outline Close() => Add(Step.Close, default);

    private Outline Add(Step step, Point a, Point b = default, Point c = default)
    {
        _steps.Add((step, a, b, c));
        return this;
    }

    public static Outline Polygon(params Point[] points)
    {
        var outline = new Outline().Move(points[0].X, points[0].Y);
        foreach (var point in points.AsSpan(1)) outline.Line(point.X, point.Y);
        return outline.Close();
    }

    public Geometry ToGeometry()
    {
        var geometry = new StreamGeometry();
        using var context = geometry.Open();
        var isOpen = false;
        foreach (var (step, a, b, c) in _steps)
        {
            switch (step)
            {
                case Step.Move:
                    if (isOpen) context.EndFigure(false);
                    context.BeginFigure(a, isFilled: true);
                    isOpen = true;
                    break;
                case Step.Line: context.LineTo(a); break;
                case Step.Quad: context.QuadraticBezierTo(a, b); break;
                case Step.Cubic: context.CubicBezierTo(a, b, c); break;
                case Step.Close:
                    context.EndFigure(true);
                    isOpen = false;
                    break;
            }
        }
        if (isOpen) context.EndFigure(false);
        return geometry;
    }

    public SKPath ToSkia()
    {
        var path = new SKPath();
        foreach (var (step, a, b, c) in _steps)
        {
            switch (step)
            {
                case Step.Move: path.MoveTo(P(a)); break;
                case Step.Line: path.LineTo(P(a)); break;
                case Step.Quad: path.QuadTo(P(a), P(b)); break;
                case Step.Cubic: path.CubicTo(P(a), P(b), P(c)); break;
                case Step.Close: path.Close(); break;
            }
        }
        return path;
        static SKPoint P(Point point) => new((float)point.X, (float)point.Y);
    }
}

/// <summary>Die Formen der Stile, übernommen aus Shapes.swift.</summary>
public static class Shapes
{
    /// <summary>Immer dieselben „zufälligen" Zahlen zwischen 0 und 1, damit nichts flackert.</summary>
    public static double Noise(int index)
    {
        var value = Math.Sin(index * 12.9898) * 43758.5453;
        return value - Math.Floor(value);
    }

    /// <summary>Parallelogramm, wie bei Einblendungen in Anime.</summary>
    public static Outline Slanted(Rect rect)
    {
        var slant = Math.Min(rect.Height * 0.32, rect.Width / 4);
        return Outline.Polygon(new(rect.X + slant, rect.Y), rect.TopRight, new(rect.Right - slant, rect.Bottom), rect.BottomLeft);
    }

    /// <summary>Rechteck mit zwei abgeschnittenen Ecken.</summary>
    public static Outline CutCorner(Rect rect, double cut)
    {
        cut = Math.Min(cut, Math.Min(rect.Width, rect.Height) / 3);
        return Outline.Polygon(
            new(rect.X + cut, rect.Y), rect.TopRight, new(rect.Right, rect.Bottom - cut), new(rect.Right - cut, rect.Bottom),
            rect.BottomLeft, new(rect.X, rect.Y + cut));
    }

    /// <summary>Von Hand gezeichnetes Rechteck mit leicht krummen Linien.</summary>
    public static Outline Wobbly(Rect rect)
    {
        var wobble = Math.Min(rect.Width, rect.Height) * 0.03 + 1.5;
        Point At(double x, double y, int seed) => new(
            Math.Clamp(x + (Noise(seed) - 0.5) * wobble * 2, rect.X, rect.Right),
            Math.Clamp(y + (Noise(seed + 50) - 0.5) * wobble * 2, rect.Y, rect.Bottom));
        Point[] corners =
        [
            At(rect.X + wobble, rect.Y + wobble, 1), At(rect.Right - wobble, rect.Y + wobble, 2),
            At(rect.Right - wobble, rect.Bottom - wobble, 3), At(rect.X + wobble, rect.Bottom - wobble, 4),
        ];
        var outline = new Outline().Move(corners[0].X, corners[0].Y);
        for (var index = 0; index < 4; index++)
        {
            Point start = corners[index], end = corners[(index + 1) % 4];
            outline.Quad(At((start.X + end.X) / 2, (start.Y + end.Y) / 2, index + 9), end);
        }
        return outline.Close();
    }

    /// <summary>Abgerundetes Rechteck, dessen Unterkante wie Schleim herunterläuft.</summary>
    public static Outline Drip(Rect rect)
    {
        var radius = Math.Min(12, Math.Min(rect.Width, rect.Height) / 4);
        var depth = Math.Min(12, rect.Height * 0.12);
        var count = Math.Max((int)(rect.Width / 26), 2);
        var step = rect.Width / count;
        var floor = rect.Bottom - depth;
        var outline = new Outline().Move(rect.X, floor)
            .Line(rect.X, rect.Y + radius).Quad(rect.TopLeft, new(rect.X + radius, rect.Y))
            .Line(rect.Right - radius, rect.Y).Quad(rect.TopRight, new(rect.Right, rect.Y + radius))
            .Line(rect.Right, floor);
        for (var index = 0; index < count; index++)
        {
            var start = rect.Right - index * step;
            var drop = floor + depth * (0.65 + 0.65 * Noise(index + 3));
            outline.Cubic(new(start - step * 0.2, drop), new(start - step * 0.8, drop), new(start - step, floor));
        }
        return outline.Close();
    }

    /// <summary>Stern mit vielen Zacken. <paramref name="depth"/> nah 1: flache Wellen, klein: spitze Zacken.</summary>
    public static Outline Burst(Rect rect, int points, double depth, bool isRound = false)
    {
        var outer = Math.Min(rect.Width, rect.Height) / 2;
        Point At(int index, double scale)
        {
            var angle = index / (points * 2d) * Math.PI * 2 - Math.PI / 2;
            return new(rect.Center.X + Math.Cos(angle) * outer * scale, rect.Center.Y + Math.Sin(angle) * outer * scale);
        }
        if (!isRound) return Outline.Polygon([.. Enumerable.Range(0, points * 2).Select(index => At(index, index % 2 == 0 ? 1 : depth))]);
        var start = At(-1, depth);
        var outline = new Outline().Move(start.X, start.Y);
        for (var index = 0; index < points; index++) outline.Quad(At(index * 2, 1.12), At(index * 2 + 1, depth));
        return outline.Close();
    }

    public static Outline Hexagon(Rect rect)
    {
        var side = rect.Width / 4;
        return Outline.Polygon(
            new(rect.X, rect.Center.Y), new(rect.X + side, rect.Y), new(rect.Right - side, rect.Y),
            new(rect.Right, rect.Center.Y), new(rect.Right - side, rect.Bottom), new(rect.X + side, rect.Bottom));
    }

    public static Geometry Rounded(Rect rect, double radius)
    {
        radius = Math.Min(radius, Math.Min(rect.Width, rect.Height) / 2);
        return new RectangleGeometry(rect, radius, radius);
    }

    public static Geometry Capsule(Rect rect) => Rounded(rect, double.MaxValue);

    /// <summary>Form eines Knopfs.</summary>
    public static Geometry Of(ButtonShape shape, Rect rect) => shape switch
    {
        ButtonShape.Bubble => Capsule(rect),
        ButtonShape.Rounded => Rounded(rect, 14),
        ButtonShape.Angular => Rounded(rect, 3),
        ButtonShape.Slanted => Slanted(rect).ToGeometry(),
        ButtonShape.Cut => CutCorner(rect, 12).ToGeometry(),
        _ => Wobbly(rect).ToGeometry(),
    };

    /// <summary>Form eines Rahmens um Bilder und Kästen.</summary>
    public static Geometry Of(FrameKind frame, Rect rect, double radius) => frame switch
    {
        FrameKind.Comic or FrameKind.Soft => Rounded(rect, radius),
        FrameKind.Cut or FrameKind.Circuit => CutCorner(rect, radius).ToGeometry(),
        FrameKind.Glass or FrameKind.Orbit => Rounded(rect, radius + 8),
        FrameKind.Bubble => Rounded(rect, radius + 12),
        FrameKind.Gold => Rounded(rect, 4),
        FrameKind.Drip => Drip(rect).ToGeometry(),
        FrameKind.Sketch => Wobbly(rect).ToGeometry(),
        _ => new RectangleGeometry(rect),
    };
}
