using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Layout;
using Avalonia.Media;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Views;

/// <summary>Knopf, der eine Sendung zum Aufnehmen vormerkt oder die Aufnahme wieder streicht.</summary>
internal sealed class RecordButton(JellyfinClient client, LiveProgram program, bool isCompact = false, Action<string>? say = null) : View
{
    private readonly RecordingCenter _center = AppModel.Shared.Recordings(client);
    private bool _isWorking;
    private string _shown = "";

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        _center.Changed += Update;
        Update();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        _center.Changed -= Update;
    }

    private void Update()
    {
        if (_shown != $"{_center.For(program)?.Status}{_center.For(program) is null}{_isWorking}") Refresh();
    }

    private async void Toggle()
    {
        if (_isWorking) return;
        _isWorking = true;
        Refresh();
        var known = _center.For(program);
        var failure = known is null ? await _center.Record(program) : await _center.Cancel(known);
        _isWorking = false;
        Refresh();
        if (failure is not null) say?.Invoke(failure);
    }

    protected override Control Build()
    {
        var timer = _center.For(program);
        _shown = $"{timer?.Status}{timer is null}{_isWorking}";
        IsVisible = program.End > DateTimeOffset.Now;
        var title = timer is null ? "Aufnehmen" : timer.IsRunning ? "Aufnahme beenden" : "Nicht aufnehmen";
        var red = Color.FromRgb(230, 40, 40).Brush();
        if (isCompact) return new SquishButton(Ui.Icon(timer is null ? Symbols.Record : Symbols.RecordStop, 26, timer is null ? null : red).Center().Margin(8, 8, 8, 8), Toggle).Named($"{program.Title}: {title}");
        return new ThemedButton(title, timer is not null, Toggle, timer is null ? Symbols.Record : Symbols.RecordStop) { IsEnabled = !_isWorking };
    }
}

/// <summary>Eine Sendung mit Bild, Beschreibung und allem, was man mit ihr machen kann.</summary>
internal sealed class ProgramSheet : View
{
    private readonly JellyfinClient _client;
    private readonly JellyfinItem _channel;
    private readonly LiveProgram _program;
    private readonly Action _close;
    private LiveProgram? _full;
    private string? _message;

    public ProgramSheet(JellyfinClient client, JellyfinItem channel, LiveProgram program, Action close)
    {
        (_client, _channel, _program, _close) = (client, channel, program, close);
        this.Center();
        MaxWidth = 720;
        Margin = new Thickness(24, MainWindow.TitleBar + 8, 24, 24);
    }

    protected override async void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        _ = AppModel.Shared.Recordings(_client).Open();
        // In der Übersicht fehlt die Beschreibung, damit sie schnell bleibt.
        if (_program.Overview is not null) return;
        try { _full = (await _client.Programs(_channel.Id, _program.Start?.AddSeconds(1), 1)).FirstOrDefault(found => found.Id == _program.Id); }
        catch (Exception error) when (error is JellyfinException or OperationCanceledException) { return; }
        if (_full is not null) Refresh();
    }

    private async void RecordSeries()
    {
        _message = await AppModel.Shared.Recordings(_client).Record(_program, wholeSeries: true) ?? "Der Server nimmt ab jetzt jede Folge auf.";
        Refresh();
    }

    protected override Control Build()
    {
        var shown = _full ?? _program;
        var now = DateTimeOffset.Now;
        var url = _client.ImageUrl(shown, 480) ?? _client.ImageUrl(_program, 480);
        var isRunning = shown.Start <= now && shown.End > now;
        var texts = Ui.Column(12,
            Ui.Text(shown.Title, 26, FontWeight.Black, lines: 3),
            shown.EpisodeTitle is null ? null : Ui.Text(shown.EpisodeTitle, 15, FontWeight.Bold, 0.85),
            Ui.Text($"{_channel.Title} · {Formats.Day(shown.Start)}, {Formats.Clock(shown.Start)} – {Formats.Clock(shown.End)}", 14.5, FontWeight.Bold, 0.85),
            string.IsNullOrEmpty(shown.Overview) ? null : Ui.Text(shown.Overview, 15),
            Ui.Flow(12,
                isRunning ? new ThemedButton("Einschalten", true, () => { _close(); AppModel.Shared.Play(AppModel.Shared.Live(_client).WithProgram(_channel)); }, Symbols.Play) : null,
                new RecordButton(_client, _program, say: text => { _message = text; Refresh(); }),
                shown.IsSeries == true && shown.End > now ? new ThemedButton("Ganze Serie aufnehmen", false, RecordSeries, Symbols.Record) : null).Margin(0, 6, 0, 0),
            _message is null ? null : Ui.Text(_message, 14, FontWeight.Bold));
        Control content = url is null ? texts : Ui.Columns("Auto,*", 24, new Border { Width = 170, Height = 240, CornerRadius = new CornerRadius(12), ClipToBounds = true, VerticalAlignment = VerticalAlignment.Top, Child = new RemoteImage(url, 480) }, texts);
        var close = new SquishButton(Ui.Icon(Symbols.Close, 24).Center().Margin(10, 10, 10, 10), _close).Named("Schließen").Align(HorizontalAlignment.Right, VerticalAlignment.Top);
        var box = new Border
        {
            Background = Colors.Background.Brush, CornerRadius = new CornerRadius(20), ClipToBounds = true, BorderBrush = Theme.Outline.Brush(), BorderThickness = new Thickness(Theme.OutlineWidth),
            Child = Ui.Layers(Ui.Scroll(content.Margin(26, 26, 48, 28)), close.Margin(0, 6, 8, 0)),
        };
        TextElement.SetForeground(box, Colors.Background.Text.Brush());
        return box;
    }
}

/// <summary>Alle Aufnahmen: was läuft, was geplant ist und was fertig ist.</summary>
public sealed class RecordingsPage(JellyfinClient client) : Page(client)
{
    private RecordingCenter Center => App.Recordings(Client);
    private string? _message;

    public override string Title => "Aufnahmen";

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        Center.Changed += Refresh;
        _ = Center.Open(isForced: true);
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        Center.Changed -= Refresh;
    }

    private async void Do(Task<string?> work)
    {
        _message = await work;
        Refresh();
    }

    protected override Control Build()
    {
        if (Center.Timers is not { } timers || Center.Finished is not { } finished) return Center.Failure is { } failure ? new FailureView(failure, () => _ = Center.Open(isForced: true)) : new BusyMascot();
        Control Timer(RecordingTimer timer) => new ThemedPanel(Ui.Columns("Auto,*,Auto", 16,
            Ui.Icon(timer.IsRunning ? Symbols.Record : Symbols.Calendar, 28, timer.IsRunning ? Color.FromRgb(230, 40, 40).Brush() : null),
            Ui.Column(3, Ui.Text(timer.Name ?? "Aufnahme", 16, FontWeight.ExtraBold, lines: 1),
                Ui.Text(string.Join(" · ", new[] { timer.ChannelName, $"{Formats.Day(timer.Start)}, {Formats.Clock(timer.Start)} – {Formats.Clock(timer.End)}" }.OfType<string>()), 13.5, FontWeight.SemiBold, 0.8, lines: 1),
                timer.SeriesTimerId is { Length: > 0 } series ? new SquishButton(Ui.Text("Ganze Serie nicht mehr aufnehmen", 13, FontWeight.Bold, 0.9), () => Do(Center.CancelSeries(series)), 1) { HorizontalAlignment = HorizontalAlignment.Left } : null).Align(vertical: VerticalAlignment.Center),
            new ThemedButton(timer.IsRunning ? "Beenden" : "Streichen", false, () => Do(Center.Cancel(timer)))));
        Control Recording(JellyfinItem item) => new ThemedPanel(Ui.Columns("Auto,*,Auto", 16,
            new Border { Width = 104, Height = 62, CornerRadius = new CornerRadius(8), ClipToBounds = true, Child = new RemoteImage(Client.ImageUrl(item, ImageShape.Landscape, 300), 300) },
            Ui.Column(3, Ui.Text(item.Title, 16, FontWeight.ExtraBold, lines: 1), Ui.Text(string.IsNullOrEmpty(item.Overview) ? Length(item) : item.Overview, 13, FontWeight.Normal, 0.85, lines: 2)).Align(vertical: VerticalAlignment.Center),
            Ui.Row(8, new ThemedButton("Ansehen", true, () => App.Play(item), Symbols.Play), new ThemedButton(Ui.Icon(Symbols.Trash, 20), false, () => MainWindow.Of(this)?.Ask("Aufnahme löschen?", $"„{item.Title}“ wird auf dem Server gelöscht. Das lässt sich nicht rückgängig machen.", "Löschen", () => Do(Center.Delete(item)))).Named("Löschen"))));
        var (running, planned) = (timers.Where(timer => timer.IsRunning).ToList(), timers.Where(timer => !timer.IsRunning).ToList());
        return Ui.Scroll(Ui.Column(14,
        [
            _message is null ? null : new ThemedPanel(Form.Message(Symbols.Warning, _message)),
            running.Count == 0 ? null : new SectionTitle("Läuft gerade"), .. running.Select(Timer),
            planned.Count == 0 ? null : new SectionTitle("Geplant"), .. planned.Select(Timer),
            finished.Count == 0 ? null : new SectionTitle("Fertig"), .. finished.Select(Recording),
            timers.Count + finished.Count > 0 ? null : new MascotMessage("Noch keine Aufnahmen", "Klick im Programm auf eine Sendung und dann auf „Aufnehmen“. Der Server nimmt sie auf, auch wenn dein PC aus ist."),
        ]).Within(1000).Margin(Metrics.Edge, 8, Metrics.Edge, 40));
    }

    private static string? Length(JellyfinItem item) => item.RuntimeSeconds is { } seconds ? Formats.ShortDuration(seconds) : null;
}
