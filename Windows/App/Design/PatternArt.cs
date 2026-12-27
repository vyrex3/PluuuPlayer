using Avalonia;
using SkiaSharp;
using static PluuuPlayer.Design.Shapes;

namespace PluuuPlayer.Design;

/// <summary>Zeichnungen für die Muster im Hintergrund, übernommen aus PatternArt.swift.</summary>
public static class PatternArt
{
    private static SKPoint P(double x, double y) => new((float)x, (float)y);

    public static void Draw(SKCanvas canvas, Size size, AppTheme theme)
    {
        var colors = theme.Colors;
        using var paint = new SKPaint { IsAntialias = true };
        void Fill(SKPath path, SKColor color, double opacity) => Paint(path, color, opacity, 0);
        void Stroke(SKPath path, SKColor color, double opacity, double width) => Paint(path, color, opacity, width);
        void Paint(SKPath path, SKColor color, double opacity, double width)
        {
            paint.IsStroke = width > 0;
            paint.StrokeWidth = (float)width;
            paint.Color = color.WithAlpha((byte)(opacity * 255));
            canvas.DrawPath(path, paint);
            path.Dispose();
        }
        SKColor text = colors.Background.Text.ToSkia(), accent = colors.Accent.Color.ToSkia(), highlight = colors.Highlight.Color.ToSkia();

        switch (theme.Pattern)
        {
            case Pattern.Dots: Fill(Dots(size), text, 0.09); break;
            case Pattern.Stripes: Fill(Stripes(size), text, 0.09); break;
            case Pattern.SpeedLines: Fill(SpeedLines(size), text, 0.09); break;
            case Pattern.Petals: Fill(Petals(size), highlight, 0.16); break;
            case Pattern.Grid:
                Stroke(GridRows(size, 0), accent, 0.35, 1);
                Stroke(GridColumns(size), accent, 0.35, 1);
                break;
            case Pattern.Webs: Stroke(Webs(size), text, 0.13, 1.2); break;
            case Pattern.Paper:
                Stroke(RuledLines(size), accent, 0.16, 1);
                paint.IsStroke = false;
                paint.Color = SKColors.Red.WithAlpha(76);
                canvas.DrawRect(30, 0, 1.5f, (float)size.Height, paint);
                break;
            case Pattern.Circuit: Stroke(Circuit(size), highlight, 0.22, 1.5); break;
            case Pattern.Stars:
                for (var layer = 0; layer < 3; layer++) Fill(Stars(size, layer), SKColors.White, 0.25 + 0.3 * layer);
                break;
            case Pattern.Sprinkles:
                paint.StrokeCap = SKStrokeCap.Round;
                SKColor[] sprinkles = [accent, highlight, new SKColor(0xFFFFD23F)];
                for (var layer = 0; layer < 3; layer++) Stroke(Sprinkles(size, layer), sprinkles[layer], 0.35, 6);
                break;
            case Pattern.Glow: Glow(canvas, size, P(size.Width / 2, 0), Math.Max(620, size.Width * 0.45), accent, 0.28); break;
            case Pattern.Blobs:
                Glow(canvas, size, P(0, 0), Math.Max(420, size.Width * 0.4), accent, 0.5);
                Glow(canvas, size, P(size.Width, size.Height / 2), Math.Max(380, size.Width * 0.36), highlight, 0.45);
                Glow(canvas, size, P(0, size.Height), Math.Max(460, size.Width * 0.42), colors.Surface.Color.ToSkia(), 1);
                break;
        }
    }

    private static void Glow(SKCanvas canvas, Size size, SKPoint center, double radius, SKColor color, double opacity)
    {
        using var shader = SKShader.CreateRadialGradient(
            center, (float)radius, [color.WithAlpha((byte)(opacity * 255)), color.WithAlpha(0)], SKShaderTileMode.Clamp);
        using var paint = new SKPaint { Shader = shader, IsDither = true };
        canvas.DrawRect(0, 0, (float)size.Width, (float)size.Height, paint);
    }

    private static SKPath Stars(Size size, int layer)
    {
        var path = new SKPath();
        // Ein Fenster ist größer als ein iPhone und braucht mehr Sterne.
        for (var index = 0; index < 160 / (layer + 1); index++)
        {
            var seed = index * 3 + layer * 500;
            path.AddCircle((float)(size.Width * Noise(seed)), (float)(size.Height * Noise(seed + 1)), (float)(0.8 + layer * 0.8 * (0.5 + Noise(seed + 2))));
        }
        return path;
    }

    private static SKPath Sprinkles(Size size, int layer)
    {
        var path = new SKPath();
        for (var index = 0; index < 44; index++)
        {
            var seed = index * 3 + layer * 300;
            double x = size.Width * Noise(seed), y = size.Height * Noise(seed + 1), angle = Math.PI * 2 * Noise(seed + 2);
            path.MoveTo(P(x, y));
            path.LineTo(P(x + Math.Cos(angle) * 14, y + Math.Sin(angle) * 14));
        }
        return path;
    }

    private static SKPath RuledLines(Size size)
    {
        var path = new SKPath();
        for (double y = 60; y <= size.Height; y += 30)
        {
            path.MoveTo(P(0, y));
            path.LineTo(P(size.Width, y));
        }
        return path;
    }

    /// <summary>Spinnennetze in zwei gegenüberliegenden Ecken.</summary>
    private static SKPath Webs(Size size)
    {
        var path = new SKPath();
        foreach (var (corner, start) in new[] { (new Point(size.Width, 0), Math.PI / 2), (new Point(0, size.Height), -Math.PI / 2) })
        {
            var reach = Math.Min(size.Width, size.Height) * 0.75;
            SKPoint At(double spoke, double distance)
            {
                var angle = start + spoke / 5 * Math.PI / 2;
                return P(corner.X + Math.Cos(angle) * distance, corner.Y + Math.Sin(angle) * distance);
            }
            for (var spoke = 0; spoke <= 5; spoke++)
            {
                path.MoveTo(P(corner.X, corner.Y));
                path.LineTo(At(spoke, reach));
            }
            for (var ring = 1; ring <= 6; ring++)
            {
                var distance = reach * ring / 6.5;
                path.MoveTo(At(0, distance));
                for (var spoke = 1; spoke <= 5; spoke++) path.QuadTo(At(spoke - 0.5, distance * 0.88), At(spoke, distance));
            }
        }
        return path;
    }

    private static SKPath Circuit(Size size)
    {
        var path = new SKPath();
        foreach (var trace in CircuitTraces(size))
        {
            path.AddPoly(trace, close: false);
            path.AddCircle(trace[0].X, trace[0].Y, 3);
        }
        return path;
    }

    /// <summary>Die einzelnen Leiterbahnen. An ihnen laufen im animierten Hintergrund Lichtpunkte entlang.</summary>
    public static SKPoint[][] CircuitTraces(Size size) => [.. Enumerable.Range(0, 48).Select(index =>
    {
        var seed = index * 4;
        double x = size.Width * Noise(seed), y = size.Height * Noise(seed + 1), direction = index % 2 == 0 ? 1 : -1;
        var second = x + direction * (30 + 50 * Noise(seed + 2));
        var third = second + direction * 18;
        return new[] { P(x, y), P(second, y), P(third, y + 18), P(third + direction * (30 + 60 * Noise(seed + 3)), y + 18) };
    })];

    public static SKPath Petal(double length)
    {
        var petal = new SKPath();
        petal.MoveTo(P(0, -length));
        petal.QuadTo(P(length, 0), P(0, length));
        petal.QuadTo(P(-length * 0.7, 0), P(0, -length));
        return petal;
    }

    private static SKPath Petals(Size size)
    {
        var path = new SKPath();
        for (var index = 0; index < 70; index++)
        {
            using var petal = Petal(10 + 16 * Noise(index * 4));
            var position = SKMatrix.CreateRotationDegrees((float)(360 * Noise(index * 4 + 3)))
                .PostConcat(SKMatrix.CreateTranslation((float)(size.Width * Noise(index * 4 + 1)), (float)(size.Height * Noise(index * 4 + 2))));
            path.AddPath(petal, in position);
        }
        return path;
    }

    /// <summary>Bewegungslinien, die auf einen Punkt zulaufen.</summary>
    private static SKPath SpeedLines(Size size)
    {
        double x = size.Width * 0.72, y = size.Height * 0.2, reach = size.Width + size.Height;
        var path = new SKPath();
        for (var index = 0; index < 70; index++)
        {
            var angle = index / 70d * Math.PI * 2 + 0.05 * Noise(index);
            var width = 0.006 + 0.022 * Noise(index + 100);
            var start = 90 + 150 * Noise(index + 200);
            path.AddPoly(
            [
                P(x + Math.Cos(angle) * start, y + Math.Sin(angle) * start),
                P(x + Math.Cos(angle - width) * reach, y + Math.Sin(angle - width) * reach),
                P(x + Math.Cos(angle + width) * reach, y + Math.Sin(angle + width) * reach),
            ], close: true);
        }
        return path;
    }

    /// <summary>
    /// Querlinien eines Gitters in Fluchtperspektive wie in alten Videospielen. Wächst <paramref name="phase"/> von 0 auf 1,
    /// rückt jede Linie genau auf den Platz der nächsten.
    /// </summary>
    public static SKPath GridRows(Size size, double phase)
    {
        var horizon = size.Height * 0.55;
        var path = new SKPath();
        for (var index = 0; index <= 14; index++)
        {
            var y = horizon + (size.Height - horizon) * Math.Pow((index + phase) / 14, 2);
            path.MoveTo(P(0, y));
            path.LineTo(P(size.Width, y));
        }
        return path;
    }

    public static SKPath GridColumns(Size size)
    {
        var horizon = size.Height * 0.55;
        var path = new SKPath();
        for (var index = -14; index <= 14; index++)
        {
            path.MoveTo(P(size.Width / 2 + index * size.Width * 0.05, horizon));
            path.LineTo(P(size.Width / 2 + index * size.Width * 0.3, size.Height));
        }
        return path;
    }

    /// <summary>Rasterpunkte wie im gedruckten Comic, nach unten hin größer.</summary>
    private static SKPath Dots(Size size)
    {
        const double step = 28;
        var path = new SKPath();
        for (var row = 0; row <= size.Height / (step / 2); row++)
        {
            var y = row * step / 2;
            var radius = 1.5 + 5 * y / Math.Max(size.Height, 1);
            for (var x = row % 2 == 0 ? 0 : step / 2; x <= size.Width + step; x += step) path.AddCircle((float)x, (float)y, (float)radius);
        }
        return path;
    }

    public static SKPath Stripes(Size size)
    {
        const double width = 26;
        var path = new SKPath();
        for (var x = -size.Height; x <= size.Width; x += width * 2)
            path.AddPoly([P(x, size.Height), P(x + size.Height, 0), P(x + size.Height + width, 0), P(x + width, size.Height)], close: true);
        return path;
    }

    public static SKColor ToSkia(this Avalonia.Media.Color color) => new(color.R, color.G, color.B, color.A);
}
