using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Views;

/// <summary>Live-TV. „Jetzt" zeigt zu jedem Sender, was läuft und was danach kommt, „Programm" alle Sender auf einer Zeitachse.</summary>
public sealed class LiveTvPage : Page
{
    /// <summary>Platz für Logo und Name links neben der Zeitachse.</summary>
    internal const double NameWidth = 210;
    /// <summary>So viel Platz bekommt eine halbe Stunde mindestens.</summary>
    internal const double HalfHourWidth = 190;

    private readonly LiveModel _model;
    private readonly DispatcherTimer _clock;
    private readonly Decorator _tools = new();
    private readonly Decorator _state = new();
    private readonly TextBox _field = new() { MinWidth = 220, MinHeight = 44, FontSize = 15, VerticalContentAlignment = VerticalAlignment.Center, CornerRadius = new CornerRadius(14), Padding = new Thickness(14, 6), PlaceholderText = "Sender suchen" };
    private ChannelGrid? _grid;
    private ScrollViewer? _scroll;
    private DateTimeOffset _from = Guide.HalfHour(DateTimeOffset.Now);
    private bool _followsClock = true;
    private int _halfHours = 6;
    private string _shownTools = "";

    public LiveTvPage(JellyfinClient client) : base(client)
    {
        _model = App.Live(client);
        _field.Named("Sender suchen", showsTip: false);
        _field.TextChanged += (_, _) => Fill();
        // Einmal pro Minute rücken die Balken weiter, und zur vollen Stunde die Übersicht.
        _clock = new DispatcherTimer(TimeSpan.FromMinutes(1), DispatcherPriority.Background, (_, _) =>
        {
            if (!IsEffectivelyVisible) return;
            if (_followsClock) _from = Guide.HalfHour(DateTimeOffset.Now);
            _ = _model.Open();
            _grid?.Update();
            ShowTools();
        });
    }

    public override string Title => "Live-TV";

    private static LiveChoice Chosen
    {
        get;
        set
        {
            field = value;
            Preferences.Save("livetv", value);
        }
    } = Preferences.Load<LiveChoice>("livetv");

    private TimeSpan Span => TimeSpan.FromMinutes(30 * _halfHours);

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        _model.Changed += Fill;
        _model.ProgramsChanged += ProgramsChanged;
        _clock.Start();
        _ = _model.Open();
        App.Recordings(Client).Changed += ProgramsChanged;
        _ = App.Recordings(Client).Open();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        _model.Changed -= Fill;
        _model.ProgramsChanged -= ProgramsChanged;
        App.Recordings(Client).Changed -= ProgramsChanged;
        _clock.Stop();
    }

    protected override void OnSizeChanged(SizeChangedEventArgs e)
    {
        base.OnSizeChanged(e);
        // Eine halbe Stunde bekommt etwa 190 Punkte, damit in jedes Feld ein Titel passt.
        var halfHours = Math.Clamp((int)((e.NewSize.Width - 2 * Metrics.Edge - NameWidth) / HalfHourWidth), 2, 10);
        if (halfHours == _halfHours) return;
        _halfHours = halfHours;
        if (Chosen.ShowsGuide) Move(_from, _followsClock);
    }

    private void ProgramsChanged()
    {
        _grid?.Update();
        ShowState();
    }

    protected override Control Build()
    {
        var offset = _scroll?.Offset ?? default;
        (_tools.Parent as Panel)?.Children.Remove(_tools);
        (_state.Parent as Panel)?.Children.Remove(_state);
        _grid = new ChannelGrid(_model, Chosen.ShowsGuide, channel => new ChannelRow(Client, _model, channel, () => Open(channel)), channel => new GuideRow(Client, _model, channel, () => (_from, Span), () => Open(channel)))
        {
            Margin = new Thickness(Metrics.Edge, 4, Metrics.Edge, 40),
        };
        _grid.RangeChanged += Need;
        _scroll = Ui.Scroll(Ui.Layers(_grid));
        _shownTools = "";
        var layout = new Grid { RowDefinitions = new RowDefinitions("Auto,*") };
        var body = Ui.Layers(_scroll, _state);
        Grid.SetRow(body, 1);
        layout.Children.AddRange([_tools, body]);
        Fill();
        var scroll = _scroll;
        scroll.AttachedToVisualTree += (_, _) => Dispatcher.UIThread.Post(() => scroll.Offset = offset, DispatcherPriority.Loaded);
        return layout;
    }

    private void Need(IReadOnlyList<JellyfinItem> channels)
    {
        var now = DateTimeOffset.Now;
        // Etwas mehr als nötig, dann ist beim Weiterblättern schon alles da.
        if (Chosen.ShowsGuide) _model.Need(channels.Select(channel => channel.Id), _from < now ? _from : now, _from + Span + TimeSpan.FromHours(1));
        else _model.Need(channels.Select(channel => channel.Id), now, now.AddHours(4));
    }

    private void Fill()
    {
        if (_grid is null || !IsShown) return;
        var term = _field.Text ?? "";
        var channels = (_model.Channels ?? []).Where(channel => (!Chosen.OnlyFavorites || channel.UserData?.IsFavorite == true) && Guide.Matches(channel, _model.Current(channel.Id), term)).ToList();
        _grid.SetItems(channels);
        ShowTools();
        ShowState();
    }

    private void ShowState()
    {
        if (_model.Failure is { } failure) _state.Child = new FailureView(failure, () => _ = _model.Open(isForced: true));
        else if (_model.Channels is null) _state.Child = _state.Child as BusyMascot ?? new BusyMascot();
        else if (_model.Channels.Count == 0)
            _state.Child = _model.IsLoading ? new BusyMascot()
                : new MascotMessage("Keine Sender", "Auf deinem Server ist noch kein Live-TV eingerichtet. Das geht in Jellyfin im Dashboard unter „Live-TV“.");
        else if (_grid is { Count: 0 } && !_model.IsLoading)
            _state.Child = new MascotMessage("Nichts gefunden", Chosen.OnlyFavorites ? "Lieblingssender legst du in Jellyfin mit dem Herz fest." : "So heißt kein Sender und keine laufende Sendung.");
        else _state.Child = null;
    }

    private void Choose(LiveChoice choice)
    {
        var isOther = choice.ShowsGuide != Chosen.ShowsGuide;
        Chosen = choice;
        if (isOther) Refresh();
        else Fill();
    }

    private void Move(DateTimeOffset from, bool followsClock = false)
    {
        (_from, _followsClock) = (from.ToLocalTime(), followsClock);
        _grid?.Update();
        ShowTools();
    }

    private void ShowTools()
    {
        var now = DateTimeOffset.Now;
        var hasFavorites = _model.Channels?.Any(channel => channel.UserData?.IsFavorite == true) == true;
        var state = $"{Chosen}{_model.GuideEnd:d}{_from}{_halfHours}{hasFavorites}{_followsClock}{(Chosen.ShowsGuide ? now.Minute : 0)}{_model.ProgramFailure}";
        if (_shownTools == state) return;
        // Das Suchfeld behält beim Umbau der Leiste den Fokus und den Text.
        var isTyping = _field.IsKeyboardFocusWithin;
        _shownTools = state;
        (_field.Parent as Panel)?.Children.Remove(_field);
        Control Tool(string symbol, string name, Action action) => new ThemedButton(Ui.Icon(symbol, 22), false, action).Named(name);
        var bar = Ui.Flow(10,
            new ThemedButton("Jetzt", !Chosen.ShowsGuide, () => Choose(Chosen with { ShowsGuide = false }), Symbols.Broadcast),
            new ThemedButton("Programm", Chosen.ShowsGuide, () => Choose(Chosen with { ShowsGuide = true }), Symbols.Calendar),
            new ThemedButton("Aufnahmen", false, () => Open(new RecordingsPage(Client)), Symbols.Record),
            hasFavorites || Chosen.OnlyFavorites ? new ThemedButton("Lieblingssender", Chosen.OnlyFavorites, () => Choose(Chosen with { OnlyFavorites = !Chosen.OnlyFavorites }), Symbols.Star) : null,
            _field);
        var step = TimeSpan.FromMinutes(30 * Math.Max(_halfHours - 1, 1));
        var times = !Chosen.ShowsGuide ? null : Ui.Column(8,
            Ui.Flow(10,
                Tool(Symbols.ChevronLeft, "Früher", () => Move(_from - step < now.AddDays(-1) ? _from : _from - step)),
                new ThemedButton("Jetzt läuft", _followsClock, () => Move(Guide.HalfHour(DateTimeOffset.Now), true)),
                new ThemedButton("20:15", !_followsClock && _from == Guide.HalfHour(Guide.Evening(now, TimeZoneInfo.Local)), () => Move(Guide.HalfHour(Guide.Evening(DateTimeOffset.Now, TimeZoneInfo.Local)))),
                Tool(Symbols.ChevronRight, "Später", () => Move(_from + step > _model.GuideEnd ? _from : _from + step)),
                Ui.Text(Day(_from, now), 16, FontWeight.ExtraBold)),
            Days(now),
            new TimeRuler(_from, Span, now));
        _tools.Child = Ui.Column(12, bar, times, _model.ProgramFailure is { } failure ? Ui.Text("Das Programm lädt gerade nicht: " + failure, 13, FontWeight.SemiBold, 0.85) : null)
            .Margin(Metrics.Edge, 6, Metrics.Edge, 8);
        if (isTyping) Dispatcher.UIThread.Post(() => _field.Focus(), DispatcherPriority.Loaded);
    }

    /// <summary>Ein Knopf für jeden Tag, den der Server schon kennt. Die Uhrzeit bleibt beim Wechsel gleich.</summary>
    private ScrollRow Days(DateTimeOffset now)
    {
        var count = (_model.GuideEnd.ToLocalTime().Date - now.Date).Days + 1;
        return new ScrollRow(Enumerable.Range(0, Math.Clamp(count, 1, 15)).Select(day =>
        {
            var date = now.Date.AddDays(day);
            var isShown = _from.Date == date;
            return (Control)new ThemedButton(day switch { 0 => "Heute", 1 => "Morgen", _ => date.ToString("ddd d.M.") }, isShown, () =>
            {
                if (day == 0) Move(Guide.HalfHour(DateTimeOffset.Now), true);
                else Move(Guide.AtLocal(date.Add(_from.TimeOfDay), TimeZoneInfo.Local));
            });
        }), 8, 2, 20);
    }

    private static string Day(DateTimeOffset from, DateTimeOffset now) => (from.Date - now.Date).Days switch
    {
        0 => "Heute", 1 => "Morgen", -1 => "Gestern", _ => from.ToString("dddd, d. MMMM"),
    };
}

/// <summary>Alle Sender untereinander. Baut nur die Zeilen, die zu sehen sind.</summary>
internal sealed class ChannelGrid(LiveModel model, bool isGuide, Func<JellyfinItem, LiveRow> card, Func<JellyfinItem, LiveRow> row)
    : TileGrid<JellyfinItem>((channel, _) => isGuide ? row(channel) : card(channel), channel => (channel.Id, channel.ChannelNumber, channel.Title))
{
    protected override double Smallest => isGuide ? double.PositiveInfinity : 380;
    protected override int FewestColumns => 1;
    protected override double Gap => isGuide ? 8 : 16;
    protected override double HeightFor(double width) => isGuide ? 74 : 124;
    protected override double SlotFor(double width) => HeightFor(width);

    /// <summary>Nach einer Minute, neuem Programm oder einem Sprung auf der Zeitachse.</summary>
    public void Update()
    {
        foreach (var child in Children.OfType<LiveRow>()) child.Update();
        ReportRange();
    }

    internal LiveModel Model => model;
}

/// <summary>Zeile, die sich nur neu baut, wenn sie etwas anderes zeigen würde.</summary>
internal abstract class LiveRow : View
{
    private object? _shown;

    protected abstract object State { get; }
    protected abstract Control Content();

    public void Update()
    {
        if (!Equals(_shown, State)) Refresh();
    }

    protected override Control Build()
    {
        _shown = State;
        return Content();
    }
}

/// <summary>Ein Sender mit der laufenden und der nächsten Sendung. Ein Klick schaltet ein, das Info-Zeichen zeigt das ganze Programm.</summary>
internal sealed class ChannelRow(JellyfinClient client, LiveModel model, JellyfinItem channel, Action open) : LiveRow
{
    private readonly RecordingCenter _recordings = AppModel.Shared.Recordings(client);

    protected override object State => (model.Current(channel.Id), model.Next(channel.Id), model.Programs(channel.Id) is null, DateTime.Now.Minute, _recordings.Running(channel.Id)?.Id);

    protected override Control Content()
    {
        var (program, next) = (model.Current(channel.Id), model.Next(channel.Id));
        var progress = program?.Progress(DateTimeOffset.Now);
        var title = program?.Title ?? (model.Programs(channel.Id) is null ? "Programm lädt …" : "Keine Programmdaten");
        var cover = program is null ? null : client.ImageUrl(program, 200);
        var name = Ui.Text(string.Join(" · ", new[] { channel.ChannelNumber, channel.Title }.OfType<string>()), 12.5, FontWeight.Bold, 0.75, lines: 1);
        var play = new SquishButton(Ui.Columns("Auto,*,Auto", 14, new ChannelLogo(client, channel).Sized(84, 62), Ui.Column(3,
            _recordings.Running(channel.Id) is null ? name : Ui.Row(6, Ui.Icon(Symbols.Record, 14, Color.FromRgb(230, 40, 40).Brush()), name),
            Ui.Text(title, 15.5, FontWeight.ExtraBold, lines: 1),
            progress is not { } value ? null : Ui.Columns("*,Auto", 8, new ProgressLine(value, 5).Align(vertical: VerticalAlignment.Center),
                Ui.Text($"bis {Formats.Clock(program!.End)}", 11.5, FontWeight.SemiBold)),
            next is null ? null : Ui.Text($"{Formats.Clock(next.Start)}  {next.Title}", 12.5, FontWeight.SemiBold, 0.8, lines: 1)).Align(vertical: VerticalAlignment.Center),
            cover is null ? null : new Border { Width = 62, Height = 88, CornerRadius = new CornerRadius(8), ClipToBounds = true, Child = new RemoteImage(cover, 200) }),
            () => AppModel.Shared.Play(model.WithProgram(channel)), 1).Named($"{channel.Title} einschalten", showsTip: false);
        var info = new SquishButton(Ui.Icon(Symbols.Info, 24).Center().Margin(8, 8, 8, 8), open).Named($"Programm von {channel.Title}");
        var box = new Border
        {
            Background = Colors.Surface.Brush, Padding = new Thickness(10, 8, 6, Theme.Spec.Frame == FrameKind.Drip ? 18 : 8), Child = Ui.Columns("*,Auto", 4, play, info),
        };
        TextElement.SetForeground(box, Colors.Surface.Text.Brush());
        return new ThemedFrame(box);
    }
}

/// <summary>Ein Sender in der Programmübersicht: links Logo und Name, rechts die Sendungen so breit, wie sie dauern.</summary>
internal sealed class GuideRow(JellyfinClient client, LiveModel model, JellyfinItem channel, Func<(DateTimeOffset From, TimeSpan Span)> window, Action open) : LiveRow
{
    private readonly RecordingCenter _recordings = AppModel.Shared.Recordings(client);

    protected override object State => (model.Programs(channel.Id), window(), DateTime.Now.Minute, _recordings.Timers?.Count(timer => timer.ChannelId == channel.Id) ?? 0);

    protected override Control Content()
    {
        var (from, span) = window();
        var name = new SquishButton(Ui.Columns("Auto,*", 10, new ChannelLogo(client, channel).Sized(66, 50),
            Ui.Column(1, channel.ChannelNumber is null ? null : Ui.Text(channel.ChannelNumber, 11.5, FontWeight.Bold, 0.7, lines: 1), Ui.Text(channel.Title, 13, FontWeight.ExtraBold, lines: 2))
                .Align(vertical: VerticalAlignment.Center)), open, 1).Named($"Programm von {channel.Title}", showsTip: false).Sized(LiveTvPage.NameWidth - 10);
        name.HorizontalAlignment = HorizontalAlignment.Left;
        var now = DateTimeOffset.Now;
        var row = new TimeRow();
        // Der Strich für „jetzt“ liegt hinter den Feldern, sonst ginge er mitten durch die Titel.
        if (now > from && now < from + span) row.Add(new Border { Width = 3, HorizontalAlignment = HorizontalAlignment.Left, Background = Colors.Accent.Brush, IsHitTestVisible = false }, (now - from) / span, 0);
        foreach (var cell in Guide.Cells(model.Programs(channel.Id) ?? [], from, span)) row.Add(Cell(cell, now, span), cell.Start, cell.Width);
        return Ui.Columns($"{LiveTvPage.NameWidth},*", 0, name, row);
    }

    private Control Cell(GuideCell cell, DateTimeOffset now, TimeSpan span)
    {
        var program = cell.Program;
        var isRunning = program?.Start <= now && program?.End > now;
        var text = program?.Title ?? (model.Programs(channel.Id) is null ? "Programm lädt …" : "Keine Angaben");
        var colors = isRunning ? Colors.Accent : Colors.Surface;
        var title = Ui.Text(text, 13, FontWeight.ExtraBold, lines: 2);
        // Passt das längste Wort nicht hinein, lieber abschneiden als mitten im Wort umbrechen.
        var room = cell.Width * (span / TimeSpan.FromMinutes(30)) * LiveTvPage.HalfHourWidth - 24;
        title.TextWrapping = text.Split(' ', '-').Max(word => word.Length) * 8 > room ? TextWrapping.NoWrap : TextWrapping.WrapWithOverflow;
        Control lines = Ui.Column(1, title, program is null ? null : Ui.Row(5, _recordings.For(program) is null ? null : Ui.Icon(Symbols.Record, 13, Color.FromRgb(230, 40, 40).Brush()),
            Ui.Text($"{Formats.Clock(program.Start)} – {Formats.Clock(program.End)}", 11, FontWeight.SemiBold, 0.8, lines: 1))).Align(vertical: VerticalAlignment.Center);
        // Ein Bild nur dort, wo daneben noch der Titel Platz hat.
        if (program is not null && room > 190 && client.ImageUrl(program, 120) is { } cover)
            lines = Ui.Columns("Auto,*", 9, new Border { Width = 38, Height = 54, CornerRadius = new CornerRadius(5), ClipToBounds = true, Child = new RemoteImage(cover, 120) }, lines);
        var box = new Border
        {
            Background = colors.Color.Brush(program is null ? 0.35 : isRunning ? 1 : 0.92), CornerRadius = new CornerRadius(9), Padding = new Thickness(9, 5), Margin = new Thickness(0, 0, 4, 0), ClipToBounds = true,
            BorderBrush = Theme.Outline.Brush(program is null ? 0.25 : 1), BorderThickness = new Thickness(1.5),
            Child = lines,
        };
        TextElement.SetForeground(box, colors.Text.Brush());
        // Ein Klick zeigt die Sendung mit Beschreibung. Dort lässt sie sich einschalten oder aufnehmen.
        SquishButton? button = null;
        button = new SquishButton(box, () =>
        {
            if (program is null) open();
            else if (MainWindow.Of(button!) is { } window) window.ShowSheet(new ProgramSheet(client, channel, program, window.CloseSheet));
        }, 1)
        {
            HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch, HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Stretch,
        };
        return button.Named(program is null ? $"{channel.Title}: {text}" : $"{channel.Title}, {Formats.Clock(program.Start)}: {program.Title}", showsTip: program is not null);
    }
}

/// <summary>Setzt seine Kinder nach ihrem Anteil an der Breite nebeneinander.</summary>
internal sealed class TimeRow : Panel
{
    private readonly List<(double Start, double Width)> _places = [];

    public void Add(Control child, double start, double width)
    {
        _places.Add((start, width));
        Children.Add(child);
    }

    protected override Size MeasureOverride(Size available)
    {
        var width = double.IsFinite(available.Width) ? available.Width : 1000;
        double height = 0;
        for (var index = 0; index < Children.Count; index++)
        {
            Children[index].Measure(new Size(_places[index].Width > 0 ? _places[index].Width * width : width, available.Height));
            height = Math.Max(height, Children[index].DesiredSize.Height);
        }
        return new Size(width, double.IsFinite(available.Height) ? available.Height : height);
    }

    protected override Size ArrangeOverride(Size final)
    {
        for (var index = 0; index < Children.Count; index++)
        {
            var (start, width) = _places[index];
            Children[index].Arrange(new Rect(start * final.Width, 0, width > 0 ? width * final.Width : Children[index].DesiredSize.Width, final.Height));
        }
        return final;
    }
}

/// <summary>Uhrzeiten über der Programmübersicht, zu jeder halben Stunde eine.</summary>
internal sealed class TimeRuler(DateTimeOffset from, TimeSpan span, DateTimeOffset now) : View
{
    protected override Control Build()
    {
        var row = new TimeRow { Height = 24 };
        var count = (int)Math.Round(span / TimeSpan.FromMinutes(30));
        var isNow = now > from && now < from + span;
        for (var index = 0; index < count; index++)
        {
            // Wo die aktuelle Uhrzeit steht, ist für die halbe Stunde daneben kein Platz mehr.
            if (isNow && Math.Abs((now - from) / span * count - index) < 0.35) continue;
            row.Add(Ui.Text(Formats.Clock(from.AddMinutes(30 * index)), 13, FontWeight.Bold, 0.85, lines: 1), index / (double)count, 1d / count);
        }
        if (isNow)
        {
            var pill = new Border { Background = Colors.Accent.Brush, CornerRadius = new CornerRadius(9), Padding = new Thickness(7, 1), HorizontalAlignment = HorizontalAlignment.Left, Child = Ui.Text(Formats.Clock(now), 12, FontWeight.Black, lines: 1) };
            TextElement.SetForeground(pill, Colors.Accent.Text.Brush());
            row.Add(pill, (now - from) / span, 0);
        }
        return Ui.Columns($"{LiveTvPage.NameWidth},*", 0, null, row);
    }
}

/// <summary>Senderlogos sind verschieden breit und oft durchsichtig. Ein heller Grund macht jedes davon sichtbar.</summary>
internal sealed class ChannelLogo : Border
{
    public ChannelLogo(JellyfinClient client, JellyfinItem channel)
    {
        Background = Color.FromRgb(237, 237, 237).Brush();
        CornerRadius = new CornerRadius(8);
        ClipToBounds = true;
        var url = client.ImageUrl(channel, ImageShape.Poster, 240);
        var letters = Ui.Text(channel.Title.Length > 3 ? channel.Title[..3].ToUpper() : channel.Title.ToUpper(), 17, FontWeight.Black, 0.7);
        letters.Foreground = Brushes.Black;
        Child = letters.Center();
        if (url is null) return;
        var logo = new RemoteImage(url, 400, fits: true) { Margin = new Thickness(7) };
        // Mancher Anbieter nennt Logos, die es nicht mehr gibt. Dann bleibt der Name des Senders.
        logo.Failed += () => Child = letters.Center();
        Child = logo;
    }
}

/// <summary>Programm eines Senders: jetzt und danach.</summary>
public sealed class ChannelPage(JellyfinClient client, JellyfinItem channel) : Page(client)
{
    private List<LiveProgram>? _programs;
    private string? _failure;
    private string? _message;
    private DateTime? _day;

    public override string Title => channel.Title;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        _ = App.Recordings(Client).Open();
        if (_programs is null) Load();
    }

    private async void Load()
    {
        _failure = null;
        try { _programs = await Client.Programs(channel.Id); }
        catch (Exception error) { _failure = Formats.ErrorText(error); }
        Refresh();
    }

    private void Play() => App.Play(channel with { CurrentProgram = Guide.Current(_programs ?? [], DateTimeOffset.Now) ?? App.Live(Client).Current(channel.Id) });

    protected override Control Build() => Ui.Scroll(Ui.Column(16,
    [
        Ui.Row(18, new ChannelLogo(Client, channel).Sized(120, 86), new ThemedButton("Einschalten", true, Play, Symbols.Play).Align(vertical: VerticalAlignment.Center)),
        _message is null ? null : new ThemedPanel(Form.Message(Symbols.Warning, _message)),
        DayRow(),
        .. Rows(),
        _programs is null && _failure is null ? new BusyRing() : null,
        _programs?.Count == 0 ? new ThemedPanel(Ui.Text("Für diesen Sender gibt es keine Programmdaten.")) : null,
        _failure is null ? null : new ThemedPanel(Ui.Column(12, Form.Message(Symbols.Warning, _failure), new ThemedButton("Erneut versuchen", true, Load))),
    ]).Within(900).Margin(Metrics.Edge, 8, Metrics.Edge, 40));

    /// <summary>Tage zur Auswahl. Das ganze Programm auf einmal wären über tausend Zeilen.</summary>
    private ScrollRow? DayRow()
    {
        var days = (_programs ?? []).Select(program => program.Start?.ToLocalTime().Date).OfType<DateTime>().Where(day => day >= DateTime.Today).Distinct().Order().ToList();
        return days.Count < 2 ? null : new ScrollRow(days.Select(day => (Control)new ThemedButton(day == DateTime.Today ? "Heute" : day == DateTime.Today.AddDays(1) ? "Morgen" : day.ToString("ddd d.M."), day == (_day ?? DateTime.Today), () =>
        {
            _day = day;
            Refresh();
        })), 8, 2, 20);
    }

    /// <summary>Sendungen mit einer Überschrift, sobald ein neuer Tag beginnt.</summary>
    private IEnumerable<Control> Rows()
    {
        var day = _day ?? DateTime.Today;
        // Die Nacht gehört noch zum Abend davor.
        foreach (var program in (_programs ?? []).Where(program => program.Start?.ToLocalTime().DateTime is { } start && start < day.AddDays(1).AddHours(5) && (start >= day || _day is null)))
        {
            if (program.Start?.ToLocalTime() is { } start && start.Date > day)
            {
                day = start.Date;
                yield return new SectionTitle(start.ToString("dddd, d. MMMM"));
            }
            yield return Row(program);
        }
    }

    private Control Row(LiveProgram program)
    {
        var progress = program.Progress(DateTimeOffset.Now) ?? 0;
        var cover = Client.ImageUrl(program, 200);
        return new ThemedPanel(Ui.Columns("Auto,Auto,*,Auto", 16,
            Ui.Text(Formats.Clock(program.Start), 16, FontWeight.Black).Align(vertical: VerticalAlignment.Top),
            cover is null ? null : new Border { Width = 70, Height = 100, CornerRadius = new CornerRadius(8), ClipToBounds = true, VerticalAlignment = VerticalAlignment.Top, Child = new RemoteImage(cover, 200) },
            Ui.Column(4, Ui.Text(program.Title, 16, FontWeight.ExtraBold),
                program.EpisodeTitle is null ? null : Ui.Text(program.EpisodeTitle, 13, FontWeight.SemiBold, 0.8),
                string.IsNullOrEmpty(program.Overview) ? null : Ui.Text(program.Overview, 13.5, opacity: 0.85, lines: 3),
                progress is > 0 and < 1 ? new ProgressLine(progress, 6).Margin(0, 4, 0, 0) : null),
            new RecordButton(Client, program, isCompact: true, text => { _message = text; Refresh(); }) { VerticalAlignment = VerticalAlignment.Top }));
    }
}
