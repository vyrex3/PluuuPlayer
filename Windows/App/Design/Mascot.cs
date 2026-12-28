using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Media;
using Avalonia.Rendering.Composition;
using Avalonia.Skia;
using SkiaSharp;

namespace PluuuPlayer.Design;

/// <summary>Kurze Bewegungen, mit denen die Figur auf etwas antwortet.</summary>
public enum Reaction { Nod, Hop, Spin, Love, Party, Wiggle, Wave }

/// <summary>
/// Die lebendige Figur. Sie blinzelt, atmet, schaut der Maus nach und schläft ein, wenn lange nichts passiert. Gezeichnet wird wie der
/// Hintergrund auf dem Zeichenthread von Avalonia.
/// </summary>
public sealed class Mascot : Control
{
    /// <summary>Platz ringsum für Sprünge und wegfliegende Herzen, als Anteil der Größe.</summary>
    private const double Pad = 0.6;

    private readonly MascotLook? _own;
    private readonly bool _isAlive;
    private readonly Temper? _temper;
    private CompositionCustomVisual? _visual;
    private TopLevel? _window;
    private long _looked;

    /// <param name="look">Fest vorgegebenes Aussehen, etwa für Kacheln. Sonst gilt die gestaltete Figur der App.</param>
    /// <param name="isAlive">false: ein Standbild.</param>
    /// <param name="temper">Bewegt sich so, egal was eingestellt ist.</param>
    public Mascot(MascotLook? look = null, bool isAlive = true, Temper? temper = null)
    {
        (_own, _isAlive, _temper, ClipToBounds) = (look, isAlive, temper, false);
        IsHitTestVisible = false;
    }

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        if (ElementComposition.GetElementVisual(this)?.Compositor is not { } compositor) return;
        _visual = compositor.CreateCustomVisual(new Painter());
        ElementComposition.SetElementChildVisual(this, _visual);
        _window = TopLevel.GetTopLevel(this);
        if (_window is not null)
        {
            _window.ScalingChanged += ScalingChanged;
            if (_isAlive)
            {
                _window.AddHandler(PointerMovedEvent, PointerMovedAnywhere, RoutingStrategies.Tunnel, handledEventsToo: true);
                _window.AddHandler(KeyDownEvent, KeyPressedAnywhere, RoutingStrategies.Tunnel, handledEventsToo: true);
            }
        }
        Send();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        if (_window is not null)
        {
            _window.ScalingChanged -= ScalingChanged;
            _window.RemoveHandler(PointerMovedEvent, PointerMovedAnywhere);
            _window.RemoveHandler(KeyDownEvent, KeyPressedAnywhere);
        }
        _window = null;
        _visual?.SendHandlerMessage(Painter.Stop);
        ElementComposition.SetElementChildVisual(this, null);
        _visual = null;
    }

    protected override void OnPropertyChanged(AvaloniaPropertyChangedEventArgs change)
    {
        base.OnPropertyChanged(change);
        if (change.Property == BoundsProperty || change.Property == Look.ThemeProperty || change.Property == Look.MascotProperty || change.Property == Look.IsStillProperty) Send();
    }

    private void ScalingChanged(object? sender, EventArgs e) => Send();
    private void KeyPressedAnywhere(object? sender, KeyEventArgs e) => _visual?.SendHandlerMessage(Painter.Awake);

    private MascotLook Current => _own ?? Look.GetMascot(this);

    private void PointerMovedAnywhere(object? sender, PointerEventArgs e)
    {
        if (_visual is null || Environment.TickCount64 - _looked < 40) return;
        _looked = Environment.TickCount64;
        var way = e.GetPosition(this) - new Rect(Bounds.Size).Center;
        // Ab 250 Punkten Entfernung schaut die Figur ganz zur Seite.
        var length = Math.Sqrt(way.X * way.X + way.Y * way.Y);
        var strength = Current.FollowsMouse && length > 1 ? Math.Min(length / 250, 1) / length : 0;
        _visual.SendHandlerMessage(new Glance((float)(way.X * strength), (float)(way.Y * strength)));
    }

    private void Send()
    {
        if (_visual is null || Bounds.Width <= 0 || Bounds.Height <= 0) return;
        var side = Math.Min(Bounds.Width, Bounds.Height);
        var pad = side * Pad;
        _visual.Offset = new Vector3D((Bounds.Width - side) / 2 - pad, (Bounds.Height - side) / 2 - pad, 0);
        _visual.Size = new Avalonia.Vector(side + 2 * pad, side + 2 * pad);
        var (theme, look) = (Look.GetTheme(this), Current);
        _visual.SendHandlerMessage(new Setup(look.Dress(theme.Style), _temper ?? look.Temper, look.Speed.Factor(), side,
            !_isAlive || Look.GetIsStill(this), theme.Colors.Accent.Color.ToSkia(), theme.Colors.Highlight.Color.ToSkia()));
    }

    public void React(Reaction reaction) => _visual?.SendHandlerMessage(reaction);
    public void Talk(TimeSpan time) => _visual?.SendHandlerMessage(time);

    private sealed record Setup(Outfit Outfit, Temper Temper, double Speed, double Side, bool IsStill, SKColor Accent, SKColor Highlight);
    private sealed record Glance(float X, float Y);

    private sealed class Painter : CompositionCustomVisualHandler
    {
        public static readonly object Stop = new(), Awake = new();
        private static readonly TimeSpan CalmFrame = TimeSpan.FromMilliseconds(1000d / 30 - 4);
        private const double SleepAfter = 100, ReactionTime = 0.95;

        private readonly record struct Flying(MascotArt.Bit Bit, double Start, double Life, float X, float Y, float SpeedX, float SpeedY, float Spin, float Scale, SKColor Color);

        private readonly Random _random = new();
        private readonly List<Flying> _flying = [];
        private MascotArt? _art;
        private Setup? _setup;
        private TimeSpan _drawn;
        private double _now, _start = -1, _lastActive, _talksUntil, _nextBit;
        private (Reaction Kind, double Start)? _reaction;
        private float _lookX, _lookY, _targetX, _targetY;
        private bool _isRunning, _wasAsleep;

        public override void OnMessage(object message)
        {
            _now = CompositionNow.TotalSeconds;
            if (_start < 0) (_start, _lastActive) = (_now, _now);
            switch (message)
            {
                case Setup setup:
                    _setup = setup;
                    _art ??= new MascotArt();
                    if (!setup.IsStill && !_isRunning) RegisterForNextAnimationFrameUpdate();
                    _isRunning = !setup.IsStill;
                    Invalidate();
                    break;
                case Glance glance:
                    (_targetX, _targetY, _lastActive) = (glance.X, glance.Y, _now);
                    break;
                case Reaction reaction:
                    _lastActive = _now;
                    // Ein Nicken unterbricht nichts Größeres.
                    if (reaction == Reaction.Nod && _reaction is not null) break;
                    _reaction = (reaction, _now);
                    Burst(reaction);
                    break;
                case TimeSpan time:
                    _talksUntil = _now + time.TotalSeconds;
                    break;
                default:
                    if (ReferenceEquals(message, Awake)) _lastActive = _now;
                    else if (ReferenceEquals(message, Stop))
                    {
                        (_isRunning, _setup) = (false, null);
                        _art?.Dispose();
                        _art = null;
                    }
                    break;
            }
        }

        public override void OnAnimationFrameUpdate()
        {
            if (!_isRunning) return;
            // Schnelle Bewegungen brauchen alle Bilder, das ruhige Atmen nur jedes zweite.
            if (_reaction is not null || _flying.Count > 0 || CompositionNow - _drawn >= CalmFrame)
            {
                _drawn = CompositionNow;
                Invalidate();
            }
            RegisterForNextAnimationFrameUpdate();
        }

        public override void OnRender(ImmediateDrawingContext context)
        {
            if (_setup is not { } setup || _art is not { } art || context.TryGetFeature<ISkiaSharpApiLeaseFeature>() is not { } feature) return;
            var before = _now;
            _now = Math.Max(CompositionNow.TotalSeconds, _now);
            var pose = setup.IsStill ? new Pose() : Move(setup, Math.Min(_now - before, 0.1));
            using var lease = feature.Lease();
            var canvas = lease.SkCanvas;
            canvas.Save();
            canvas.Translate((float)(setup.Side * Pad), (float)(setup.Side * Pad));
            canvas.Scale((float)(setup.Side / MascotArt.Side));
            art.Draw(canvas, setup.Outfit, pose);
            if (!setup.IsStill) DrawFlying(canvas, art);
            canvas.Restore();
        }

        // Bewegung

        private static float Sin(double turns) => (float)Math.Sin(turns * Math.PI * 2);

        private Pose Move(Setup setup, double passed)
        {
            var time = (_now - _start) * setup.Speed;
            var pose = new Pose { Boil = (uint)(_now * 5) };
            var isAsleep = _now - _lastActive > SleepAfter && setup.Temper != Temper.Dancing;
            if (_wasAsleep && !isAsleep && _reaction is null) _reaction = (Reaction.Hop, _now);
            _wasAsleep = isAsleep;

            // Der Blick folgt weich.
            var pull = (float)Math.Min(passed * 9, 1);
            _lookX += (_targetX - _lookX) * pull;
            _lookY += (_targetY - _lookY) * pull;
            (pose.LookX, pose.LookY) = (_lookX, _lookY);
            pose.Angle = _lookX * 3;
            pose.Leaf = Sin(time / 3.1) * 4;
            pose.Sway = Sin(time / 2.3);

            if (isAsleep)
            {
                pose.IsAsleep = true;
                pose.Angle = 5 + Sin(time / 6) * 1.5f;
                pose.ScaleY = 1 + Sin(time / 4.4) * 0.028f;
                pose.ScaleX = 1 - Sin(time / 4.4) * 0.012f;
                if (_now > _nextBit)
                {
                    _nextBit = _now + 1.7;
                    _flying.Add(new Flying(MascotArt.Bit.Sleep, _now, 2.6, 760, 250, 60, -95, 10, 1.5f, SKColors.White));
                }
                return pose;
            }

            Blink(ref pose, time);
            switch (setup.Temper)
            {
                case Temper.Cheerful:
                    Breathe(ref pose, time, 0.02f);
                    Fidget(ref pose, time);
                    break;
                case Temper.Calm:
                    Breathe(ref pose, time, 0.014f);
                    pose.Angle += Sin(time / 7) * 1.5f;
                    break;
                case Temper.Dancing:
                    var beat = time / 0.62;
                    var up = Math.Abs(Sin(beat / 2));
                    pose.X = Sin(beat / 4) * 44;
                    pose.Y = -up * 58;
                    pose.Angle += Sin(beat / 4) * 13;
                    pose.ScaleY = 1 - (1 - up) * 0.1f;
                    pose.ScaleX = 1 + (1 - up) * 0.07f;
                    pose.Leaf = Sin(beat / 2) * 16;
                    pose.Sway = Sin(beat / 2);
                    if (_now > _nextBit)
                    {
                        _nextBit = _now + 0.95;
                        var isLeft = _random.Next(2) == 0;
                        _flying.Add(new Flying(MascotArt.Bit.Note, _now, 1.7, isLeft ? 130 : 890, 330, isLeft ? -70 : 70, -190, isLeft ? -18 : 18, 1.5f, _random.Next(2) == 0 ? setup.Accent : setup.Highlight));
                    }
                    break;
                case Temper.Floating:
                    pose.Y = -56 + Sin(time / 3.6) * 34;
                    pose.Angle += Sin(time / 5.3) * 5;
                    pose.Leaf = Sin(time / 1.9) * 7;
                    break;
            }
            React(ref pose);
            if (_now < _talksUntil) pose.Talk = Math.Abs(Sin(_now * 2.6));
            return pose;
        }

        private static void Breathe(ref Pose pose, double time, float depth)
        {
            pose.ScaleY = 1 + Sin(time / 3.2) * depth;
            pose.ScaleX = 1 - Sin(time / 3.2) * depth * 0.6f;
        }

        private static void Blink(ref Pose pose, double time)
        {
            const double Every = 3.7, Length = 0.17;
            var (round, phase) = ((long)(time / Every), time % Every);
            pose.Blink = phase < Length ? Sin(phase / Length / 2) : 0;
            // Ab und zu zweimal kurz hintereinander.
            if (round % 3 == 1 && phase is > 0.28 and < 0.28 + Length) pose.Blink = Sin((phase - 0.28) / Length / 2);
        }

        /// <summary>Kleine Einfälle zwischendurch. Welcher drankommt, ergibt sich aus der Zeit.</summary>
        private static void Fidget(ref Pose pose, double time)
        {
            const double Every = 4.6;
            var (round, phase) = ((uint)(time / Every), time % Every);
            switch ((round * 2654435761u >> 16) % 6)
            {
                case 0: Hop(ref pose, phase / 0.75, 90); break;
                case 1:
                    Hop(ref pose, phase / 0.55, 60);
                    Hop(ref pose, (phase - 0.55) / 0.6, 85);
                    break;
                case 2 when phase < 1: pose.Angle += Sin(phase * 3) * 7 * (float)(1 - phase); break;
                case 3 when phase < 1.2: pose.Leaf += Sin(phase * 4) * 22 * (float)(1 - phase / 1.2); break;
                case 4 when phase < 2: pose.Angle += Sin(phase / 4) * 9; break;
            }
        }

        /// <summary>Ausholen, springen, federnd landen.</summary>
        private static void Hop(ref Pose pose, double part, float height)
        {
            if (part is < 0 or > 1) return;
            if (part < 0.2) Squash(ref pose, Sin(part / 0.2 / 2) * 0.13f);
            else if (part < 0.72)
            {
                var air = (float)((part - 0.2) / 0.52);
                pose.Y -= height * 4 * air * (1 - air);
                Squash(ref pose, -0.09f * Sin(air / 2));
                pose.Leaf += (air - 0.5f) * 34;
            }
            else Squash(ref pose, Sin((part - 0.72) / 0.28) * 0.09f * (float)(1 - (part - 0.72) / 0.28) + Sin((part - 0.72) / 0.28 / 2) * 0.06f);
        }

        private static void Squash(ref Pose pose, float amount)
        {
            pose.ScaleY *= 1 - amount;
            pose.ScaleX *= 1 + amount * 0.75f;
        }

        private void React(ref Pose pose)
        {
            if (_reaction is not var (kind, start)) return;
            var part = (_now - start) / (kind == Reaction.Nod ? 0.45 : ReactionTime);
            if (part >= 1)
            {
                _reaction = null;
                return;
            }
            var fade = (float)(1 - part);
            switch (kind)
            {
                case Reaction.Nod: Hop(ref pose, part, 46); break;
                case Reaction.Hop: Hop(ref pose, part, 190); break;
                case Reaction.Love:
                    Hop(ref pose, part, 130);
                    pose.Angle += Sin(part * 2) * 9;
                    break;
                case Reaction.Party:
                    Hop(ref pose, part, 230);
                    pose.Angle += Sin(part * 3) * 12 * fade;
                    break;
                case Reaction.Wiggle: pose.Angle += Sin(part * 5) * 15 * fade; break;
                case Reaction.Wave:
                    Hop(ref pose, part * 1.6, 80);
                    pose.Angle += Sin(part * 3) * 14 * fade;
                    break;
                case Reaction.Spin:
                    Hop(ref pose, part, 170);
                    if (part is > 0.2 and < 0.72)
                    {
                        // Um die eigene Mitte drehen, nicht um die Füße.
                        var turn = (part - 0.2) / 0.52;
                        turn = turn * turn * (3 - 2 * turn);
                        pose.Angle += (float)turn * 360;
                        pose.X -= 340 * Sin(turn);
                        pose.Y -= 340 - 340 * (float)Math.Cos(turn * Math.PI * 2);
                    }
                    break;
            }
        }

        // Herzen, Sterne, Noten

        private void Burst(Reaction reaction)
        {
            if (_setup is not { IsStill: false } setup) return;
            (MascotArt.Bit Bit, int Count)? burst = reaction switch
            {
                Reaction.Love => (MascotArt.Bit.Heart, 9), Reaction.Party => (MascotArt.Bit.Dot, 16), Reaction.Spin => (MascotArt.Bit.Star, 9), _ => null,
            };
            if (burst is not var (bit, count)) return;
            SKColor[] colors = bit == MascotArt.Bit.Heart ? [new(0xFFFF4F8F), setup.Highlight] : [setup.Accent, setup.Highlight, new(0xFF5CE1E6), new(0xFFFFD23F)];
            for (var index = 0; index < count; index++)
            {
                // Nach oben und zu den Seiten, nicht in den Boden.
                var angle = Math.PI * (1.08 + 0.84 * (index + _random.NextDouble()) / count);
                var speed = 420 + _random.NextDouble() * 420;
                _flying.Add(new Flying(bit, _now + 0.12 + _random.NextDouble() * 0.1, 0.9 + _random.NextDouble() * 0.5, 512, 520,
                    (float)(Math.Cos(angle) * speed), (float)(Math.Sin(angle) * speed), (float)(_random.NextDouble() * 400 - 200),
                    (float)(1 + _random.NextDouble() * 0.9), colors[index % colors.Length]));
            }
        }

        private void DrawFlying(SKCanvas canvas, MascotArt art)
        {
            _flying.RemoveAll(bit => _now > bit.Start + bit.Life);
            foreach (var bit in _flying)
            {
                var age = (float)(_now - bit.Start);
                if (age < 0) continue;
                var part = age / (float)bit.Life;
                // Herzen und Sterne fallen wieder, Noten und Schlafzeichen steigen einfach auf.
                var gravity = bit.Bit is MascotArt.Bit.Note or MascotArt.Bit.Sleep ? 0 : 640;
                art.DrawBit(canvas, bit.Bit, bit.X + bit.SpeedX * age, bit.Y + bit.SpeedY * age + gravity * age * age / 2, bit.Spin * age,
                    bit.Scale * Math.Min(part * 6, 1), bit.Color.WithAlpha((byte)(255 * (1 - part * part * part))));
            }
        }
    }
}

/// <summary>Was die Figur beim Anklicken sagt.</summary>
public static class MascotWords
{
    private static readonly string[] Always =
    [
        "Was schauen wir heute?", "Popcorn bereit?", "Hihi, das kitzelt!", "Noch eine Folge?", "Drück mich noch mal!", "Heute mal ein Klassiker?",
        "Ich halte dir den Platz frei.", "Film ab!", "Licht aus, Ton an!", "Psst, gleich geht's los.", "Ich mag dich!", "Bereit, wenn du es bist.",
    ];

    public static string Greeting(string name, DateTime now) => now.Hour switch
    {
        < 5 => "So spät noch wach?", < 11 => "Guten Morgen!", < 17 => $"Hallo, ich bin {name}!", < 22 => "Guten Abend!", _ => "Noch ein Film vor dem Schlafen?",
    };

    public static string Next(string name, string? last, Random random)
    {
        string[] choices = [.. Always, $"Ich bin {name}!"];
        choices = [.. choices.Where(text => text != last)];
        return choices[random.Next(choices.Length)];
    }
}
