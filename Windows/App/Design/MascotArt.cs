using SkiaSharp;

namespace PluuuPlayer.Design;

/// <summary>Haltung der Figur in einem Augenblick. Längen in Punkten der Zeichnung (1024 × 1024), Winkel in Grad.</summary>
internal record struct Pose()
{
    public float X, Y, Angle, Leaf, LookX, LookY, Sway;
    public float ScaleX = 1, ScaleY = 1;
    /// <summary>0: offen, 1: zu.</summary>
    public float Blink;
    /// <summary>Der Schnabel geht beim Reden auf und zu.</summary>
    public float Talk;
    public bool IsAsleep;
    /// <summary>Wechselt ein paar Mal in der Sekunde, damit Bleistiftstriche leben.</summary>
    public uint Boil;
}

/// <summary>
/// Zeichnet Pluuu aus einzelnen Teilen, damit sich Augen, Blatt und Kleidung bewegen können. Die Formen sind dieselben wie im
/// App-Symbol (Scripts/appletv-icon.py), die Kostüme wie in Art.xcassets.
/// </summary>
internal sealed class MascotArt : IDisposable
{
    public const float Side = 1024;
    private static readonly SKColor Ink = new(0xFF1A0B2E);
    /// <summary>Unterkante des Körpers. Dort steht die Figur, um diesen Punkt kippt und staucht sie sich.</summary>
    private static readonly SKPoint Foot = new(512, 903);

    private static SKPath Svg(string data) => SKPath.ParseSvgPathData(data);

    private static readonly SKPath Body = Svg("M512 250 C 590 228 690 238 762 300 C 832 360 870 450 870 545 C 870 750 720 903 512 903 C 304 903 154 750 154 545 C 154 450 192 360 262 300 C 334 238 434 228 512 250 Z");
    private static readonly SKPath BodyShade = Svg("M190 684 C 300 800 420 814 512 814 C 690 812 812 720 838 560 C 850 760 700 886 512 886 C 340 886 230 800 190 684 Z");
    private static readonly SKPath BodyLight = Svg("M452 270 C 300 258 186 390 186 530 C 186 580 204 606 236 601 C 240 430 300 310 452 270 Z");
    private static readonly SKPath Leaf = Svg("M556 187 C 622 86 730 88 800 138 C 752 244 640 240 556 187 Z");
    private static readonly SKPath LeafLine = Svg("M566 188 L762 146");
    private static readonly SKPath Stem = Svg("M513 250 C 508 190 526 146 566 112");
    private static readonly SKPath Beak = Svg("M448 620 C 448 602 458 598 474 607 L 626 696 C 644 707 644 724 626 734 L 474 822 C 458 831 448 828 448 810 Z");
    private static readonly SKPath Heart = Svg("M0 38 C -62 -4 -44 -46 -18 -40 C -6 -38 0 -26 0 -22 C 0 -26 6 -38 18 -40 C 44 -46 62 -4 0 38 Z");
    private static readonly SKPath Star = MakeStar();
    private static readonly SKPath Note = Svg("M-14 26 A 15 12 0 1 1 -14 25 L -14 -36 L 28 -46 L 28 14 A 15 12 0 1 1 28 13 L 28 -26 L -4 -18 L -4 26 Z");

    private readonly SKPaint _paint = new() { IsAntialias = true, StrokeJoin = SKStrokeJoin.Round, StrokeCap = SKStrokeCap.Round };
    private readonly SKPath _path = new();
    private SKPathEffect? _wobble;
    private uint _wobbleSeed;

    public void Dispose()
    {
        _paint.Dispose();
        _path.Dispose();
        _wobble?.Dispose();
    }

    private static SKPath MakeStar()
    {
        var path = new SKPath();
        for (var index = 0; index < 10; index++)
        {
            var (angle, radius) = (index * Math.PI / 5 - Math.PI / 2, index % 2 == 0 ? 42 : 18);
            var point = new SKPoint((float)(Math.Cos(angle) * radius), (float)(Math.Sin(angle) * radius));
            if (index == 0) path.MoveTo(point); else path.LineTo(point);
        }
        path.Close();
        return path;
    }

    // Werkzeuge

    private void Fill(SKCanvas canvas, SKPath path, SKColor color)
    {
        (_paint.Style, _paint.Color) = (SKPaintStyle.Fill, color);
        canvas.DrawPath(path, _paint);
    }

    private void Line(SKCanvas canvas, SKPath path, SKColor color, float width)
    {
        (_paint.Style, _paint.Color, _paint.StrokeWidth) = (SKPaintStyle.Stroke, color, width);
        canvas.DrawPath(path, _paint);
    }

    private void Shape(SKCanvas canvas, SKPath path, SKColor fill, float width = 24)
    {
        Fill(canvas, path, fill);
        Line(canvas, path, Ink, width);
    }

    /// <summary>Gefüllte Form mit Kontur aus der Kurzschreibweise von SVG.</summary>
    private void Shape(SKCanvas canvas, string data, SKColor fill, float width = 24) => Shape(canvas, Known(data), fill, width);
    private void Line(SKCanvas canvas, string data, SKColor color, float width) => Line(canvas, Known(data), color, width);
    private void Fill(SKCanvas canvas, string data, SKColor color) => Fill(canvas, Known(data), color);

    private static readonly System.Collections.Concurrent.ConcurrentDictionary<string, SKPath> Parsed = new();
    private static SKPath Known(string data) => Parsed.GetOrAdd(data, Svg);

    private void Oval(SKCanvas canvas, float x, float y, float width, float height, SKColor fill, float line = 0)
    {
        _path.Reset();
        _path.AddOval(new SKRect(x - width, y - height, x + width, y + height));
        if (line > 0) Shape(canvas, _path, fill, line);
        else Fill(canvas, _path, fill);
    }

    private void Box(SKCanvas canvas, SKRect area, float radius, SKColor fill, float line = 0)
    {
        _path.Reset();
        _path.AddRoundRect(area, radius, radius);
        if (line > 0) Shape(canvas, _path, fill, line);
        else Fill(canvas, _path, fill);
    }

    private static void Turned(SKCanvas canvas, float x, float y, float angle, Action draw, float scale = 1)
    {
        canvas.Save();
        canvas.Translate(x, y);
        canvas.RotateDegrees(angle);
        if (scale != 1) canvas.Scale(scale);
        draw();
        canvas.Restore();
    }

    // Figur

    /// <summary>Zeichnet in ein Quadrat von <see cref="Side"/> Punkten. Beim Hüpfen ragt die Figur darüber hinaus.</summary>
    public void Draw(SKCanvas canvas, Outfit outfit, Pose pose, bool showsShadow = true)
    {
        canvas.Save();
        var room = outfit.Headroom;
        if (room > 0)
        {
            var scale = Side / (Side + room);
            canvas.Translate((Side - Side * scale) / 2, room * scale);
            canvas.Scale(scale);
        }
        if (showsShadow)
        {
            // Je höher die Figur springt, desto kleiner und heller wird ihr Schatten.
            var height = Math.Clamp(-pose.Y / 320, 0, 1);
            Oval(canvas, 512 + pose.X, 930, 250 * (1 - height * 0.45f), 26 * (1 - height * 0.4f), SKColors.Black.WithAlpha((byte)(58 * (1 - height * 0.6f))));
        }
        canvas.Translate(pose.X, pose.Y);
        canvas.Translate(Foot.X, Foot.Y);
        canvas.RotateDegrees(pose.Angle);
        canvas.Scale(pose.ScaleX, pose.ScaleY);
        canvas.Translate(-Foot.X, -Foot.Y);

        var isSketch = outfit.Skin == Skin.Sketch;
        if (isSketch)
        {
            if (_wobble is null || _wobbleSeed != pose.Boil)
            {
                _wobble?.Dispose();
                (_wobble, _wobbleSeed) = (SKPathEffect.CreateDiscrete(28, 6.5f, pose.Boil), pose.Boil);
            }
            _paint.PathEffect = _wobble;
        }

        if (outfit.Extra == Extra.Wings) DrawWings(canvas, pose);
        DrawLeaf(canvas, outfit, pose);
        DrawBody(canvas, outfit);
        if (outfit.Extra == Extra.Scarf) DrawScarf(canvas, pose);
        DrawFace(canvas, outfit, pose);
        DrawGlasses(canvas, outfit.Glasses);
        _paint.PathEffect = null;
        DrawHead(canvas, outfit.Head, pose);
        if (isSketch) _paint.PathEffect = _wobble;
        DrawExtra(canvas, outfit.Extra, pose);
        _paint.PathEffect = null;
        canvas.Restore();
    }

    private void DrawLeaf(SKCanvas canvas, Outfit outfit, Pose pose)
    {
        canvas.Save();
        canvas.RotateDegrees(pose.Leaf, 556, 187);
        Shape(canvas, Leaf, outfit.Leaf, 30);
        Line(canvas, LeafLine, Ink, 14);
        canvas.Restore();
        canvas.Save();
        canvas.RotateDegrees(pose.Leaf * 0.3f, 513, 250);
        Line(canvas, Stem, Ink, 58);
        Line(canvas, Stem, outfit.Skin == Skin.Ink ? new SKColor(0xFF4B4B4B) : new SKColor(0xFF8A5A2B), 26);
        canvas.Restore();
    }

    private void DrawBody(SKCanvas canvas, Outfit outfit)
    {
        Fill(canvas, Body, outfit.Body);
        canvas.Save();
        canvas.ClipPath(Body, antialias: true);
        var effect = _paint.PathEffect;
        _paint.PathEffect = null;
        if (outfit.Skin != Skin.Shine) Fill(canvas, BodyShade, outfit.Dark);
        switch (outfit.Skin)
        {
            case Skin.Sprinkles:
                (float X, float Y, float Angle, uint Color)[] sprinkles =
                [
                    (350, 300, 40, 0xFFFFF27A), (470, 310, 75, 0xFF5CE1E6), (610, 290, 110, 0xFFFFFFFF), (720, 330, 30, 0xFFFFF27A), (240, 420, 100, 0xFF5CE1E6),
                    (800, 450, 80, 0xFF5CE1E6), (215, 700, 130, 0xFFFFF27A), (300, 790, 20, 0xFFFFFFFF), (400, 850, 70, 0xFF5CE1E6), (560, 860, 10, 0xFFFFF27A),
                    (690, 800, 50, 0xFFFFFFFF), (800, 690, 120, 0xFFFFF27A), (210, 560, 60, 0xFFFFFFFF), (690, 620, 15, 0xFF5CE1E6),
                ];
                foreach (var (x, y, angle, color) in sprinkles) Turned(canvas, x, y, angle, () => Line(canvas, "M-20 0 L20 0", new SKColor(color), 22));
                break;
            case Skin.Dots:
                for (var row = 0; row < 7; row++)
                    for (var column = 0; column < 7; column++)
                        Oval(canvas, 170 + column * 120 + row % 2 * 60, 290 + row * 100, 24, 24, outfit.Light.WithAlpha(150));
                break;
            case Skin.Stripes:
                for (var x = -500; x < 1100; x += 150) Line(canvas, $"M{x} 940 L{x + 720} 220", outfit.Light.WithAlpha(110), 52);
                break;
        }
        if (outfit.Skin == Skin.Shine)
        {
            _paint.Shader = SKShader.CreateLinearGradient(new SKPoint(250, 250), new SKPoint(760, 900),
                [outfit.Light.WithAlpha(130), outfit.Body.WithAlpha(0), outfit.Dark], [0, 0.4f, 1], SKShaderTileMode.Clamp);
            Fill(canvas, Body, SKColors.White);
            _paint.Shader?.Dispose();
            _paint.Shader = null;
            Line(canvas, "M735 345 C 795 400 815 450 818 515", SKColors.White.WithAlpha(215), 22);
        }
        if (outfit.Skin != Skin.Sketch) Fill(canvas, BodyLight, outfit.Light);
        _paint.PathEffect = effect;
        canvas.Restore();
        if (outfit.Skin == Skin.Sketch)
            foreach (var data in new[] { "M180 670 L265 780", "M225 655 L330 785", "M275 650 L375 775", "M715 770 L800 670", "M665 790 L775 690" }) Line(canvas, data, Ink, 9);
        Line(canvas, Body, Ink, 30);
        if (outfit.Skin == Skin.Ink)
        {
            Shape(canvas, "M858 230 C 888 280 892 300 892 318 A 32 32 0 1 1 826 318 C 826 300 834 270 858 230 Z", SKColors.White, 16);
        }
    }

    private void DrawFace(SKCanvas canvas, Outfit outfit, Pose pose)
    {
        Oval(canvas, 270, 622, 50, 30, outfit.Cheek);
        Oval(canvas, 754, 622, 50, 30, outfit.Cheek);
        if (outfit.Skin == Skin.Ink)
            foreach (var data in new[] { "M250 592 L292 652", "M212 602 L250 658", "M770 592 L732 652", "M808 602 L770 658" }) Line(canvas, data, Ink, 16);
        DrawEye(canvas, outfit, pose, 372, 1);
        DrawEye(canvas, outfit, pose, 652, -1);
        if (outfit.Extra == Extra.Wings)
        {
            Shape(canvas, "M462 812 L512 800 L494 868 Z", SKColors.White, 14);
            Shape(canvas, "M556 780 L604 758 L592 822 Z", SKColors.White, 14);
        }
        canvas.Save();
        canvas.Translate(530, 714);
        canvas.Scale(1 + pose.Talk * 0.08f, 1 + pose.Talk * 0.2f);
        canvas.Translate(-530, -714);
        Shape(canvas, Beak, outfit.Beak, 28);
        Box(canvas, new SKRect(468, 644, 484, 724), 8, SKColors.White.WithAlpha(150));
        canvas.Restore();
    }

    /// <param name="side">1: linkes Auge, -1: rechtes. Die Pupillen schauen leicht zur Mitte.</param>
    private void DrawEye(SKCanvas canvas, Outfit outfit, Pose pose, float x, int side)
    {
        const float y = 470;
        if (pose.IsAsleep || outfit.Eyes == EyeKind.Happy)
        {
            // Schlafend hängt der Bogen nach unten, fröhlich zeigt er nach oben.
            var bend = pose.IsAsleep ? 58 : -70;
            _path.Reset();
            _path.MoveTo(x - 78, y + 14);
            _path.QuadTo(x, y + 14 + bend * 1.7f, x + 78, y + 14);
            Line(canvas, _path, Ink, 30);
            return;
        }
        var open = 1 - Math.Clamp(pose.Blink, 0, 1);
        if (open < 0.12f)
        {
            _path.Reset();
            _path.MoveTo(x - 88, y + 6);
            _path.QuadTo(x, y + 34, x + 88, y + 6);
            Line(canvas, _path, Ink, 28);
            return;
        }
        canvas.Save();
        canvas.Translate(x, y);
        canvas.Scale(1, open);
        canvas.Translate(-x, -y);
        Oval(canvas, x, y, 96, 112, outfit.EyeWhite, 24);
        canvas.Save();
        _path.Reset();
        _path.AddOval(new SKRect(x - 84, y - 100, x + 84, y + 100));
        canvas.ClipPath(_path, antialias: true);
        float px = x + side * 22 + pose.LookX * 27, py = y + 16 + pose.LookY * 32;
        switch (outfit.Eyes)
        {
            case EyeKind.Hearts:
                Turned(canvas, px, py, 0, () => Fill(canvas, Heart, new SKColor(0xFFFF3D7F)), 1.5f);
                break;
            case EyeKind.Cat:
                Oval(canvas, px, py - 6, 66, 78, new SKColor(0xFF9BE15D));
                Oval(canvas, px, py - 6, 17, 64, Ink);
                Oval(canvas, px + 18, py - 34, 15, 15, SKColors.White);
                break;
            default:
                Oval(canvas, px, py, 48, 60, Ink);
                if (outfit.Eyes == EyeKind.Stars) Turned(canvas, px + 6, py - 6, 0, () => Fill(canvas, Star, SKColors.White), 0.92f);
                else Oval(canvas, px + 18, py - 26, 19, 19, SKColors.White);
                break;
        }
        if (outfit.Eyes == EyeKind.Sleepy)
        {
            // Das Lid hat die Farbe des Körpers.
            (_paint.Style, _paint.Color) = (SKPaintStyle.Fill, outfit.Body);
            canvas.DrawRect(x - 100, y - 120, 200, 112, _paint);
            Line(canvas, side > 0 ? "M276 462 L468 462" : "M556 462 L748 462", Ink, 20);
        }
        canvas.Restore();
        if (outfit.Eyes == EyeKind.Sleepy)
        {
            _path.Reset();
            _path.AddOval(new SKRect(x - 96, y - 112, x + 96, y + 112));
            Line(canvas, _path, Ink, 24);
        }
        canvas.Restore();
    }

    // Kleidung

    private void DrawWings(SKCanvas canvas, Pose pose)
    {
        var flap = pose.Sway * 14;
        var color = new SKColor(0xFF3F2560);
        canvas.Save();
        canvas.RotateDegrees(flap, 230, 480);
        Shape(canvas, "M230 380 C 150 420 80 380 44 306 C 20 420 30 520 78 640 C 96 590 118 590 140 620 C 160 580 190 580 230 620 Z", color, 22);
        canvas.Restore();
        canvas.Save();
        canvas.RotateDegrees(-flap, 794, 480);
        Shape(canvas, "M794 380 C 874 420 944 380 980 306 C 1004 420 994 520 946 640 C 928 590 906 590 884 620 C 864 580 834 580 794 620 Z", color, 22);
        canvas.Restore();
    }

    private void DrawScarf(SKCanvas canvas, Pose pose)
    {
        var red = new SKColor(0xFFE5383B);
        canvas.Save();
        canvas.RotateDegrees(pose.Sway * 9, 330, 850);
        Shape(canvas, "M280 830 L372 850 L352 1000 L252 976 Z", red);
        Line(canvas, "M268 920 L362 942", SKColors.White, 22);
        canvas.Restore();
        Shape(canvas, "M196 742 C 300 850 420 868 512 868 C 620 866 744 832 828 736 L 850 800 C 770 900 640 944 512 944 C 380 944 260 900 176 806 Z", red);
        foreach (var data in new[] { "M300 846 L282 898", "M420 880 L412 930", "M590 878 L600 930", "M730 832 L756 880" }) Line(canvas, data, SKColors.White, 22);
    }

    private void DrawGlasses(SKCanvas canvas, Eyewear glasses)
    {
        var cyan = new SKColor(0xFF2DE2FF);
        switch (glasses)
        {
            case Eyewear.Cinema:
                Shape(canvas, "M226 384 L822 384 L816 600 L600 600 C 570 600 552 520 516 510 C 480 520 462 600 432 600 L232 600 Z", SKColors.White);
                Box(canvas, new SKRect(262, 420, 440, 560), 6, new SKColor(0xFFFF4455), 18);
                Box(canvas, new SKRect(590, 420, 784, 560), 6, new SKColor(0xFF36B0FF), 18);
                break;
            case Eyewear.Visor:
                Shape(canvas, "M156 398 L868 372 L880 528 L610 548 L556 506 L470 506 L420 556 L172 538 Z", new SKColor(0xFFFCEE0A));
                Shape(canvas, "M214 440 L822 420 L828 484 L590 500 L560 470 L464 470 L418 510 L222 498 Z", new SKColor(0xFF171A2C), 12);
                Line(canvas, "M250 470 L456 466 L486 446 L540 446 L570 464 L796 456", cyan, 14);
                Line(canvas, "M640 330 L712 262 L786 262", cyan, 14);
                Line(canvas, "M196 860 L280 860 L330 806", cyan, 14);
                break;
            case Eyewear.Pixel:
                Shape(canvas, "M192 398 L836 398 L836 452 L812 452 L812 506 L786 506 L786 560 L760 560 L760 610 L600 610 L600 560 L574 560 L574 506 L548 506 L548 470 L480 470 L480 506 L454 506 L454 560 L428 560 L428 610 L268 610 L268 560 L242 560 L242 506 L216 506 L216 452 L192 452 Z",
                    new SKColor(0xFF0B0714), 40);
                Line(canvas, "M192 398 L836 398 L836 452 L812 452 L812 506 L786 506 L786 560 L760 560 L760 610 L600 610 L600 560 L574 560 L574 506 L548 506 L548 470 L480 470 L480 506 L454 506 L454 560 L428 560 L428 610 L268 610 L268 560 L242 560 L242 506 L216 506 L216 452 L192 452 Z", cyan, 14);
                foreach (var x in new[] { 270, 590 }) Fill(canvas, $"M{x} 440 h64 v64 h-32 v-32 h-32 Z", SKColors.White);
                break;
            case Eyewear.Hearts:
                Line(canvas, "M470 440 C 500 420 524 420 554 440", Ink, 26);
                foreach (var x in new[] { 366, 658 })
                    Turned(canvas, x, 478, 0, () =>
                    {
                        Fill(canvas, Heart, new SKColor(0xFFFF4F9A).WithAlpha(205));
                        Line(canvas, Heart, Ink, 9);
                        Line(canvas, "M-26 -22 C -34 -14 -34 -4 -28 6", SKColors.White.WithAlpha(210), 6);
                    }, 3.1f);
                break;
            case Eyewear.Round:
                Line(canvas, "M492 460 C 504 446 520 446 532 460", Ink, 26);
                foreach (var x in new[] { 372, 652 })
                {
                    Oval(canvas, x, 472, 128, 128, SKColors.White.WithAlpha(40));
                    _path.Reset();
                    _path.AddCircle(x, 472, 128);
                    Line(canvas, _path, Ink, 34);
                    Line(canvas, _path, new SKColor(0xFFFFC233), 14);
                }
                break;
        }
    }

    private void DrawHead(SKCanvas canvas, Headwear head, Pose pose)
    {
        var gold = new SKColor(0xFFFFC928);
        switch (head)
        {
            case Headwear.Headband:
                var red = new SKColor(0xFFE8202E);
                canvas.Save();
                canvas.RotateDegrees(pose.Sway * 8, 850, 380);
                Shape(canvas, "M846 372 L962 268 L934 356 Z", red, 20);
                Shape(canvas, "M846 384 L956 384 L900 438 Z", red, 20);
                canvas.Restore();
                Shape(canvas, "M190 344 C 300 268 420 262 512 268 C 620 262 750 280 838 356 L 862 420 C 760 352 640 336 512 338 C 390 336 268 352 168 424 Z", red, 22);
                Box(canvas, new SKRect(430, 268, 590, 352), 10, new SKColor(0xFFD5DEE8), 20);
                Line(canvas, "M510 286 L510 334 M478 310 L542 310", Ink, 14);
                break;
            case Headwear.Headphones:
                var blue = new SKColor(0xFF4C9BFF);
                Line(canvas, "M142 470 C 142 70 892 70 892 470", Ink, 58);
                Line(canvas, "M142 470 C 142 70 892 70 892 470", blue, 28);
                Box(canvas, new SKRect(88, 430, 198, 640), 46, blue, 24);
                Box(canvas, new SKRect(836, 430, 946, 640), 46, blue, 24);
                break;
            case Headwear.Crown:
                Turned(canvas, 400, 262, -14, () =>
                {
                    Shape(canvas, "M-150 40 L-172 -112 L-84 -44 L0 -150 L84 -44 L172 -112 L150 40 C 60 62 -60 62 -150 40 Z", gold);
                    Line(canvas, "M-134 12 C -50 32 50 32 134 12", new SKColor(0xFFE09A12), 14);
                    Oval(canvas, 0, -30, 24, 24, new SKColor(0xFFFF3D7F), 12);
                    foreach (var x in new[] { -172, 172 }) Oval(canvas, x, -118, 20, 20, new SKColor(0xFF36D6FF), 12);
                    Oval(canvas, 0, -158, 22, 22, new SKColor(0xFF36D6FF), 12);
                });
                break;
            case Headwear.PartyHat:
                Turned(canvas, 400, 272, -14, () =>
                {
                    Shape(canvas, "M-138 24 L0 -300 L138 24 C 60 52 -60 52 -138 24 Z", new SKColor(0xFFFF5FA2));
                    canvas.Save();
                    canvas.ClipPath(Known("M-126 20 L0 -276 L126 20 C 60 42 -60 42 -126 20 Z"), antialias: true);
                    foreach (var data in new[] { "M-160 -20 L80 -140", "M-150 70 L160 -80", "M-70 -140 L60 -220" }) Line(canvas, data, new SKColor(0xFF5CE1E6), 32);
                    canvas.Restore();
                    canvas.RotateDegrees(pose.Sway * 14, 0, -290);
                    foreach (var angle in new[] { 0, 60, 120, 180, 240, 300 })
                        Turned(canvas, 0, -308, angle, () => Line(canvas, "M0 0 L0 -44", gold, 22));
                    Oval(canvas, 0, -308, 24, 24, gold);
                });
                break;
            case Headwear.WizardHat:
                Turned(canvas, 410, 268, -10, () =>
                {
                    var cloth = new SKColor(0xFF3B2A8C);
                    canvas.Save();
                    canvas.RotateDegrees(pose.Sway * 4, 0, 0);
                    Shape(canvas, "M-150 10 C -90 -120 -70 -240 40 -330 C 70 -300 96 -290 130 -292 C 90 -250 96 -120 150 10 Z", cloth);
                    Turned(canvas, -20, -90, 12, () => Fill(canvas, Star, gold), 0.9f);
                    Turned(canvas, 48, -190, -10, () => Fill(canvas, Star, gold), 0.6f);
                    Turned(canvas, 78, -60, 30, () => Fill(canvas, Star, gold), 0.5f);
                    canvas.Restore();
                    Shape(canvas, "M-262 30 C -180 -30 180 -30 262 30 C 180 84 -180 84 -262 30 Z", cloth);
                    Line(canvas, "M-150 6 C -60 28 60 28 150 6", gold, 26);
                });
                break;
            case Headwear.SantaHat:
                Turned(canvas, 410, 276, -10, () =>
                {
                    canvas.Save();
                    canvas.RotateDegrees(pose.Sway * 7, 0, 0);
                    Shape(canvas, "M-170 6 C -150 -150 -20 -270 110 -236 C 210 -210 262 -130 268 -40 C 210 -110 176 -120 150 -110 C 170 -60 170 -30 168 6 Z", new SKColor(0xFFE5383B));
                    Oval(canvas, 268, -28, 48, 48, SKColors.White, 22);
                    canvas.Restore();
                    Box(canvas, new SKRect(-206, -26, 206, 56), 42, SKColors.White, 24);
                });
                break;
            case Headwear.Cap:
                Shape(canvas, "M214 344 C 236 190 380 170 512 176 C 650 170 786 200 810 344 C 700 300 330 300 214 344 Z", new SKColor(0xFF2F80ED));
                Shape(canvas, "M226 336 C 130 330 60 370 36 420 C 140 404 270 372 392 316 C 330 316 270 324 226 336 Z", new SKColor(0xFF1B5FC1));
                Line(canvas, "M512 180 L512 300 M360 196 C 330 230 320 270 318 306 M664 196 C 694 230 704 270 706 306", Ink.WithAlpha(120), 10);
                Oval(canvas, 512, 176, 24, 16, new SKColor(0xFF1B5FC1), 16);
                break;
            case Headwear.Flower:
                Turned(canvas, 330, 296, pose.Sway * 10, () =>
                {
                    for (var index = 0; index < 6; index++)
                        Turned(canvas, 0, 0, index * 60, () => Oval(canvas, 0, -62, 40, 46, new SKColor(0xFFFF8AC4), 20));
                    Oval(canvas, 0, 0, 42, 42, gold, 18);
                });
                break;
            case Headwear.Helmet:
                Oval(canvas, 512, 552, 450, 450, SKColors.White.WithAlpha(24));
                _path.Reset();
                _path.AddCircle(512, 552, 448);
                Line(canvas, _path, Ink, 46);
                Line(canvas, _path, new SKColor(0xFFEAF1FF), 28);
                Line(canvas, "M152 440 C 180 330 250 244 356 196", SKColors.White.WithAlpha(215), 30);
                Box(canvas, new SKRect(396, 944, 632, 1012), 20, new SKColor(0xFFFF7A1A), 22);
                break;
        }
    }

    private void DrawExtra(SKCanvas canvas, Extra extra, Pose pose)
    {
        switch (extra)
        {
            case Extra.BowTie:
                Turned(canvas, 512, 912, pose.Sway * 3, () =>
                {
                    var gold = new SKColor(0xFFE0B84C);
                    Shape(canvas, "M-14 0 L-134 -66 L-134 66 Z", gold, 22);
                    Shape(canvas, "M14 0 L134 -66 L134 66 Z", gold, 22);
                    Oval(canvas, 0, 0, 28, 28, new SKColor(0xFFF7E2A0), 20);
                });
                break;
            case Extra.Lollipop:
                Turned(canvas, 800, 742, pose.Sway * 6, () =>
                {
                    Line(canvas, "M16 100 L46 256", Ink, 40);
                    Line(canvas, "M16 100 L46 256", SKColors.White, 18);
                    Oval(canvas, 0, 0, 104, 104, new SKColor(0xFF5CE1E6), 26);
                    Line(canvas, "M0 0 C 26 -24 48 10 24 34 C -10 62 -62 32 -58 -16 C -52 -70 22 -88 62 -48", SKColors.White, 18);
                });
                break;
            case Extra.Pencil:
                Turned(canvas, 878, 830, 32 + pose.Sway * 7, () =>
                {
                    Shape(canvas, "M-32 -110 L32 -110 L32 90 L0 160 L-32 90 Z", new SKColor(0xFFFFC23D), 20);
                    Shape(canvas, "M-32 -156 L32 -156 L32 -110 L-32 -110 Z", new SKColor(0xFFFF7AB6), 20);
                    Fill(canvas, "M-12 134 L12 134 L0 160 Z", Ink);
                });
                break;
            case Extra.Popcorn:
                Turned(canvas, 806, 800, pose.Sway * 5, () =>
                {
                    var corn = new SKColor(0xFFFFF1C4);
                    foreach (var (x, y) in new[] { (-64, -92), (0, -124), (62, -92), (-30, -78), (32, -76) }) Oval(canvas, x, y, 42, 38, corn, 18);
                    Shape(canvas, "M-104 -64 L104 -64 L78 150 L-78 150 Z", SKColors.White, 24);
                    Fill(canvas, "M-92 -52 L-50 -52 L-40 138 L-68 138 Z M-14 -52 L22 -52 L16 138 L-10 138 Z M58 -52 L92 -52 L68 138 L42 138 Z", new SKColor(0xFFE5383B));
                });
                break;
        }
    }

    // Kleine Teile, die beim Anklicken wegfliegen

    public enum Bit { Heart, Star, Note, Dot, Sleep }

    public void DrawBit(SKCanvas canvas, Bit bit, float x, float y, float angle, float scale, SKColor color)
    {
        if (bit == Bit.Sleep)
        {
            Turned(canvas, x, y, angle, () =>
            {
                Line(canvas, "M-24 -28 L24 -28 L-24 28 L24 28", Ink.WithAlpha(color.Alpha), 26);
                Line(canvas, "M-24 -28 L24 -28 L-24 28 L24 28", color, 12);
            }, scale);
            return;
        }
        Turned(canvas, x, y, angle, () =>
        {
            if (bit == Bit.Dot) { Oval(canvas, 0, 0, 24, 24, color); return; }
            var shape = bit switch { Bit.Heart => Heart, Bit.Star => Star, _ => Note };
            Line(canvas, shape, Ink.WithAlpha(color.Alpha), 14);
            Fill(canvas, shape, color);
        }, scale);
    }
}
