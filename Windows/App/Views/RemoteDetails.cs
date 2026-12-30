using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Trackers;

namespace PluuuPlayer.Views;

/// <summary>Bild und Ton auf dem anderen Gerät: was gerade läuft und was sich umstellen lässt. Jede Zeile steht immer da, notfalls mit dem Grund, warum es nicht geht.</summary>
internal sealed class RemoteSettings : View
{
    private RemoteDevice? _target;
    private RemoteState? _state;
    private string _shown = "";
    /// <summary>Was eben gewählt wurde, steht sofort da. Das Gerät braucht ein paar Sekunden, bis es das bestätigt.</summary>
    private readonly Dictionary<string, (string Name, long Until)> _chosen = [];

    private static ConnectCenter Connect => AppModel.Shared.Connect;

    public void Update(RemoteDevice target, RemoteState state)
    {
        (_target, _state) = (target, state);
        var now = Environment.TickCount64;
        foreach (var (name, (_, until)) in _chosen.ToList()) if (until < now) _chosen.Remove(name);
        static string All(IEnumerable<RemoteChoice> choices) => string.Join("|", choices.Select(choice => $"{choice.Id}{choice.Name}{choice.IsOn}"));
        var shown = string.Join("\n", target.Id, target.NowPlayingItem?.Id, state.Picture, state.Sound, state.File, state.Way, All(state.Audio), All(state.Subtitles), state.Quality, state.Layout,
            state.AudioNote, state.SubtitleNote, state.LayoutNote, state.QualityNote, state.Report is null, string.Join("|", _chosen.Select(entry => entry.Key + entry.Value.Name)));
        if (shown == _shown) return;
        _shown = shown;
        Refresh();
    }

    public static void Open(Control button, string title, IEnumerable<(string Title, bool IsSelected, Action Choose)> choices)
    {
        if (MainWindow.Of(button) is { } window) window.ShowSheet(new ChoiceSheet(title, choices.ToList(), window.CloseSheet));
    }

    protected override Control Build()
    {
        if (_target is not { } target || _state is not { } state) return new Panel();
        void Keep(string title, string name)
        {
            _chosen[title] = (name, Environment.TickCount64 + 12_000);
            Update(target, state);
        }
        Control Tracks(string symbol, string title, IReadOnlyList<RemoteChoice> choices, string? note, string command, Func<string, PluuuOrder> order) => Setting(symbol, title, choices.FirstOrDefault(choice => choice.IsOn)?.Name ?? "Auswählen", note,
            choices.Select(choice => (choice.Name, choice.IsOn, (Action)(() =>
            {
                Keep(title, choice.Name);
                if (state.Report is not null) Connect.Do((client, device) => client.Order(device, order(choice.Id)));
                else Connect.Do((client, device) => client.Command(device, command, ("Index", choice.Id)));
            }))));

        var facts = new[] { ("Bild", state.Picture), ("Ton", state.Sound), ("Datei", state.File), ("Weg", state.Way) }.Where(fact => fact.Item2 is not null).Select(fact =>
        {
            var name = Ui.Text(fact.Item1, 14.5, FontWeight.Black);
            (name.Width, name.Foreground) = (58, Colors.Highlight.Brush);
            return (Control)Ui.Columns("Auto,*", 12, name, Ui.Text(fact.Item2!, 14.5, FontWeight.SemiBold));
        });
        return new ThemedPanel(Ui.Column(8,
        [
            Ui.Text("Bild und Ton", 18, FontWeight.Black), .. facts,
            Tracks(Symbols.Volume, "Sprache", state.Audio, state.AudioNote, "SetAudioStreamIndex", id => new PluuuOrder.Audio(id)),
            Tracks(Symbols.Subtitles, "Untertitel", state.Subtitles, state.SubtitleNote, "SetSubtitleStreamIndex", id => new PluuuOrder.Subtitles(id)),
            Setting(Symbols.Sliders, "Tonausgabe", state.Layout?.Title() ?? "Stereo, 5.1, 7.1 oder Dolby Atmos", state.LayoutNote, Enum.GetValues<AudioLayout>().Select(layout => (layout.Title(), layout == state.Layout, (Action)(() =>
            {
                Keep("Tonausgabe", layout.Title());
                Connect.Do((client, device) => client.Order(device, new PluuuOrder.Layout(layout)));
            })))),
            Setting(Symbols.Monitor, "Umwandeln", state.Quality?.Title() ?? "Original oder kleiner", state.QualityNote, StreamQualities.All.Select(quality => (quality.Title(), quality == state.Quality, (Action)(() =>
            {
                Keep("Umwandeln", quality.Title());
                Connect.Do((client, device) => client.Order(device, new PluuuOrder.Quality(quality)));
            })))),
        ]));
    }

    private Control Setting(string symbol, string title, string value, string? note, IEnumerable<(string Title, bool IsSelected, Action Choose)> choices)
    {
        if (_chosen.TryGetValue(title, out var chosen)) value = chosen.Name;
        var box = new Border
        {
            CornerRadius = new CornerRadius(12), Padding = new Thickness(14, 9), Background = Colors.Background.Brush, Opacity = note is null ? 1 : 0.55,
            Child = Ui.Columns("Auto,*,Auto", 14, Ui.Icon(symbol, 23), Ui.Column(1, Ui.Text(title, 15, FontWeight.ExtraBold), Ui.Text(note ?? value, 13, FontWeight.SemiBold, 0.8, lines: 2)), note is null ? Ui.Icon(Symbols.ChevronRight, 20) : new Panel()),
        };
        TextElement.SetForeground(box, Colors.Background.Text.Brush());
        if (note is not null) return box;
        SquishButton? button = null;
        button = new SquishButton(box, () => Open(button!, title, choices), 1) { HorizontalContentAlignment = HorizontalAlignment.Stretch }.Named(title, showsTip: false);
        return button;
    }
}

/// <summary>Alles zum Titel, der auf dem anderen Gerät läuft: Kapitel, Figuren, Merken und Bewerten.</summary>
internal sealed class RemoteDetails : StackPanel
{
    private readonly JellyfinClient _client;
    private readonly JellyfinItem _item;
    private readonly Action<List<JellyfinItem>> _similar;
    private readonly Decorator _panel = new(), _chapters = new(), _figures = new(), _about = new();
    private JellyfinItem? _details;
    /// <summary>Rollen, Bewertung und Favorit gehören zur Serie, nicht zur einzelnen Folge.</summary>
    private JellyfinItem? _whole;
    private IReadOnlyList<Chapter> _parts = [];
    private int _current = -2;
    private bool _isFavorite, _hasStarted;
    private int? _stars;
    private string? _message;
    private string _shown = "";

    private static AppModel App => AppModel.Shared;

    public RemoteDetails(JellyfinClient client, JellyfinItem item, Action<List<JellyfinItem>> similar)
    {
        (_client, _item, _similar) = (client, item, similar);
        Spacing = 22;
        Children.AddRange([_chapters, _figures, _panel.Within(980).Margin(Metrics.Edge, 0, Metrics.Edge, 0), _about.Within(980).Margin(Metrics.Edge, 0, Metrics.Edge, 0)]);
    }

    public string ItemId => _item.Id;
    /// <summary>Der Titel mit allen Angaben, sobald er geladen ist.</summary>
    public JellyfinItem? Details => _details;
    public IReadOnlyList<Chapter> Parts => _parts;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        Update();
        if (_hasStarted) return;
        _hasStarted = true;
        Load();
    }

    private async void Load()
    {
        async Task<T?> Try<T>(Task<T> request) where T : class { try { return await request; } catch (Exception error) when (error is JellyfinException or OperationCanceledException) { return null; } }
        var details = await Try(_client.Item(_item.Id)) ?? _item;
        _details = details;
        _whole = details.SeriesId is { } series ? await Try(_client.Item(series)) ?? details : details;
        _isFavorite = _whole.UserData?.IsFavorite == true;
        _shown = "";
        if (!string.IsNullOrEmpty(details.Overview)) _about.Child = new ThemedPanel(Ui.Text(details.Overview, 15));
        Update();
        _similar(await Try(_client.Similar(_whole.Id)) ?? []);
        ShowFigures(await Figures(_whole));
    }

    private static async Task<List<AnimeCharacter>> Figures(JellyfinItem whole)
    {
        if (!App.IsAnime(whole)) return [];
        try { return await App.Characters.Load(whole); }
        catch (Exception error) when (error is TrackerException or HttpRequestException or OperationCanceledException) { return []; }
    }

    private void ShowFigures(List<AnimeCharacter> figures)
    {
        if (figures.Count > 0)
        {
            _figures.Child = Ui.Column(4, new SectionTitle("Charaktere").Margin(Metrics.Edge, 0, Metrics.Edge, 0), new ScrollRow(figures.Select(figure => new FigureTile(figure, () =>
                MainWindow.Of(this)?.ShowSheet(new CharacterSheet(figure, () => MainWindow.Of(this)?.CloseSheet())))), 14));
            return;
        }
        var people = (_whole?.People ?? []).Concat(_details?.People ?? []).Where(person => person.IsActor).DistinctBy(person => (person.Id, person.Role)).Take(30).ToList();
        if (people.Count > 0) _figures.Child = new CastRow(_client, people, "Charaktere");
    }

    /// <summary>Die Stelle im Film und was das Gerät über seine Kapitel erzählt.</summary>
    public void Update()
    {
        if (App.Connect.Target is not { } target || target.NowPlayingItem?.Id != _item.Id) return;
        if (_details is { } details)
        {
            var length = details.RuntimeSeconds ?? _item.RuntimeSeconds ?? 0;
            var parts = new RemoteState(target, details, App.Connect.Report, Formats.Language).Chapters(_client.Chapters(details, length), length);
            if (!parts.SequenceEqual(_parts)) (_parts, _current) = (parts, -2);
        }
        var shown = $"{_isFavorite}{_stars}{_message}{_whole is null}";
        if (shown != _shown)
        {
            _shown = shown;
            ShowPanel();
        }
        FollowChapter();
    }

    private void FollowChapter()
    {
        if (_parts.Count == 0) return;
        var current = Chapters.Current(_parts, App.Connect.Position);
        if (current == _current) return;
        var isFirst = _current == -2;
        _current = current;
        if (!isFirst && _chapters.Child is StackPanel { Children: [_, ScrollRow row] })
        {
            foreach (var (tile, index) in row.Items.OfType<ChapterTile>().Select((tile, index) => (tile, index))) tile.IsCurrent = index == current;
            return;
        }
        _chapters.Child = Ui.Column(4, new SectionTitle("Kapitel").Margin(Metrics.Edge, 0, Metrics.Edge, 0),
            new ScrollRow(_parts.Select((part, index) => new ChapterTile(part, () => App.Connect.Seek(part.Start)) { IsCurrent = index == current }), 12));
    }

    private void Say(string text)
    {
        _message = text;
        Update();
        DispatcherTimer.RunOnce(() =>
        {
            if (_message != text) return;
            _message = null;
            Update();
        }, TimeSpan.FromSeconds(6));
    }

    private void ShowPanel()
    {
        if (_whole is not { } whole) return;
        Control[] buttons =
        [
            new ThemedButton(_isFavorite ? "Favorit" : "Zu den Favoriten", _isFavorite, SetFavorite, _isFavorite ? Symbols.Star : Symbols.StarLine),
            new ThemedButton("Zur Trakt-Bibliothek", false, () =>
            {
                if (App.Trackers.IsConnected(TrackerService.Trakt)) Work("In deiner Sammlung", (client, entry, token) => client.SetCollection(entry, true, token), TrackerService.Trakt);
                else Say("Melde dich dafür in den Einstellungen unter „Tracker“ bei Trakt an.");
            }, Symbols.Plus),
            new ThemedButton("Merkliste", false, () => Work("Auf der Merkliste", (client, entry, token) => client.SetWatchlist(entry, true, token)), Symbols.BookmarkLine),
            Choice(_stars is { } stars ? $"Bewertet: {stars}" : "Bewerten", Symbols.Star, Enumerable.Range(1, 10).Reverse().Select(value => ($"{value} von 10", _stars == value, (Action)(() =>
            {
                _stars = value;
                Work($"Mit {value} von 10 bewertet", (client, entry, token) => client.Rate(entry, value, token));
            })))),
        ];
        _panel.Child = new ThemedPanel(Ui.Column(12, Ui.Text("Merken und bewerten", 18, FontWeight.Black), Ui.Flow(12, buttons), _message is null ? null : Ui.Text(_message, 15, FontWeight.Bold)));
    }

    /// <summary>Knopf mit einer Liste zum Auswählen.</summary>
    private static ThemedButton Choice(string title, string symbol, IEnumerable<(string Title, bool IsSelected, Action Choose)> choices)
    {
        ThemedButton? button = null;
        button = new ThemedButton(title, false, () => RemoteSettings.Open(button!, title, choices), symbol);
        return button;
    }

    private async void SetFavorite()
    {
        if (_whole is not { } whole) return;
        _isFavorite = !_isFavorite;
        var wanted = _isFavorite;
        Update();
        try
        {
            await _client.SetFavorite(wanted, whole.Id);
            Say(wanted ? $"„{whole.Title}“ ist jetzt ein Favorit." : "Kein Favorit mehr.");
        }
        catch (JellyfinException error)
        {
            _isFavorite = !wanted;
            Say(Formats.ErrorText(error));
        }
    }

    private async void Work(string done, Func<TrackerClient, DiscoverItem, TrackerToken, Task> action, TrackerService? only = null)
    {
        if (_whole is not { } whole) return;
        var (services, problem) = await App.Trackers.Everywhere(whole, action, only);
        Say(services.Count == 0 ? problem ?? "Melde dich dafür in den Einstellungen bei einem Tracker an." : $"{done} bei {string.Join(" und ", services)}.");
    }
}

/// <summary>Fenster mit einer Liste zum Auswählen.</summary>
internal sealed class ChoiceSheet : View
{
    private readonly string _title;
    private readonly List<(string Title, bool IsSelected, Action Choose)> _choices;
    private readonly Action _close;

    public ChoiceSheet(string title, List<(string Title, bool IsSelected, Action Choose)> choices, Action close)
    {
        (_title, _choices, _close) = (title, choices, close);
        this.Center();
        Width = 460;
        Margin = new Thickness(24, MainWindow.TitleBar + 8, 24, 24);
    }

    protected override Control Build() => new ThemedPanel(Ui.Column(10,
        Ui.Columns("*,Auto", 12, Ui.Text(_title, 19, FontWeight.Black), new ThemedButton(Ui.Icon(Symbols.Close, 20), false, _close).Named("Abbrechen")),
        new Border { MaxHeight = 460, Child = Ui.Scroll(Ui.Column(0, _choices.Select(choice => (Control)new SquishButton(Ui.Columns("*,Auto", 12, Ui.Text(choice.Title, 15, choice.IsSelected ? FontWeight.Bold : FontWeight.Normal), choice.IsSelected ? Ui.Icon(Symbols.Check, 20) : new Panel()).Margin(4, 9, 4, 9), () =>
        {
            _close();
            choice.Choose();
        }, 1) { HorizontalContentAlignment = HorizontalAlignment.Stretch }.Named(choice.Title, showsTip: false)))) }));
}

/// <summary>Ein Kapitel mit Bild und Zeit.</summary>
internal sealed class ChapterTile(Chapter chapter, Action choose) : View
{
    public bool IsCurrent
    {
        get;
        set
        {
            if (field == value) return;
            field = value;
            Refresh();
        }
    }

    protected override Control Build()
    {
        var part = IsCurrent ? Colors.Accent : Colors.Surface;
        var box = new Border
        {
            Width = 176, CornerRadius = new CornerRadius(12), ClipToBounds = true, Background = part.Brush,
            Child = Ui.Column(0, chapter.Image is null ? null : new Border { Height = 99, Child = new RemoteImage(chapter.Image, 320) },
                Ui.Column(1, Ui.Text(chapter.Title, 13.5, FontWeight.ExtraBold, lines: 1), Ui.Text(Formats.PlaybackTime(chapter.Start), 12.5, FontWeight.SemiBold, 0.8)).Margin(11, 8, 11, 9)),
        };
        TextElement.SetForeground(box, part.Text.Brush());
        return new SquishButton(box, choose).Named($"Kapitel: {chapter.Title}", showsTip: false);
    }
}

internal sealed class FigureTile(AnimeCharacter figure, Action open) : View
{
    protected override Control Build()
    {
        var name = Ui.Text(figure.Name, 13, FontWeight.ExtraBold, lines: 2);
        name.TextAlignment = TextAlignment.Center;
        return new SquishButton(Ui.Column(5, new Border { Width = 92, Height = 92, CornerRadius = new CornerRadius(46), ClipToBounds = true, Child = new RemoteImage(figure.Image, 200) }.Align(HorizontalAlignment.Center),
            name, Ui.Text(figure.IsMain ? "Hauptfigur" : "Nebenfigur", 11.5, FontWeight.SemiBold, 0.75).Align(HorizontalAlignment.Center)).Sized(116), open) { VerticalAlignment = VerticalAlignment.Top }.Named(figure.Name, showsTip: false);
    }
}

/// <summary>Läuft auf dem anderen Gerät ein Sender, stehen hier alle anderen mit ihrem Programm. Ein Klick schaltet dort um.</summary>
internal sealed class RemoteChannels : View
{
    private sealed class List(Func<JellyfinItem, LiveRow> make) : TileGrid<JellyfinItem>((channel, _) => make(channel), channel => (channel.Id, channel.ChannelNumber, channel.Title))
    {
        protected override double Smallest => 380;
        protected override int FewestColumns => 1;
        protected override double Gap => 12;
        protected override double HeightFor(double width) => 96;
        protected override double SlotFor(double width) => 96;

        public void Update() { foreach (var row in Children.OfType<LiveRow>()) row.Update(); }
    }

    private sealed class Entry(JellyfinClient client, LiveModel model, JellyfinItem channel) : LiveRow
    {
        private static bool IsPlaying(JellyfinItem channel) => AppModel.Shared.Connect.Target?.NowPlayingItem?.Id == channel.Id;

        protected override object State => (model.Current(channel.Id), model.Next(channel.Id), model.Programs(channel.Id) is null, DateTime.Now.Minute, IsPlaying(channel));

        protected override Control Content()
        {
            var (now, next, isPlaying) = (model.Current(channel.Id), model.Next(channel.Id), IsPlaying(channel));
            var part = isPlaying ? Colors.Accent : Colors.Surface;
            var box = new Border
            {
                CornerRadius = new CornerRadius(12), Padding = new Thickness(10, 8), Background = part.Brush,
                Child = Ui.Columns("Auto,*,Auto", 12, new ChannelLogo(client, channel).Sized(76, 56), Ui.Column(2,
                    Ui.Text(string.Join("  ", new[] { channel.ChannelNumber, channel.Title }.OfType<string>()), 14.5, FontWeight.ExtraBold, lines: 1),
                    Ui.Text(now is null ? model.Programs(channel.Id) is null ? "Programm lädt …" : "Keine Programmdaten" : $"{now.Title} · bis {Formats.Clock(now.End)}", 12.5, FontWeight.SemiBold, 0.85, lines: 1),
                    now?.Progress(DateTimeOffset.Now) is { } progress ? new ProgressLine(progress, 4, isPlaying) : null,
                    next is null ? null : Ui.Text($"{Formats.Clock(next.Start)}  {next.Title}", 12, FontWeight.SemiBold, 0.75, lines: 1)).Align(vertical: VerticalAlignment.Center),
                    new SquishButton(Ui.Icon(Symbols.Info, 22).Center().Margin(6, 6, 6, 6), () => Shell.Of(this)?.Push(new ChannelPage(client, channel))).Named($"Programm von {channel.Title}")),
            };
            TextElement.SetForeground(box, part.Text.Brush());
            return new SquishButton(box, () => { if (!isPlaying) AppModel.Shared.Connect.Play(channel, 0); }, 1) { HorizontalContentAlignment = HorizontalAlignment.Stretch }.Named($"{channel.Title} einschalten", showsTip: false);
        }
    }

    private readonly JellyfinClient _client;
    private readonly LiveModel _model;
    private List? _list;

    public RemoteChannels(JellyfinClient client) => (_client, _model) = (client, AppModel.Shared.Live(client));

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        _model.Changed += Fill;
        _model.ProgramsChanged += Update;
        _ = _model.Open();
        Fill();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        _model.Changed -= Fill;
        _model.ProgramsChanged -= Update;
    }

    public void Update() => _list?.Update();

    private void Fill()
    {
        if (_list is null || _model.Channels is not { Count: > 0 } channels) Refresh();
        else _list.SetItems(channels);
    }

    protected override Control Build()
    {
        Control content;
        if (_model.Channels is { Count: > 0 } channels)
        {
            _list = new List(channel => new Entry(_client, _model, channel));
            _list.RangeChanged += shown => _model.Need(shown.Select(channel => channel.Id), DateTimeOffset.Now, DateTimeOffset.Now.AddHours(3));
            _list.SetItems(channels);
            content = _list;
        }
        else
        {
            _list = null;
            content = _model.Failure is { } failure ? Form.Message(Symbols.Warning, failure) : _model.IsLoading || _model.Channels is null ? new BusyRing() : Ui.Text("Dein Server kennt keine Sender.");
        }
        return Ui.Column(14, new SectionTitle("Sender und Programm"), content).Margin(Metrics.Edge, 0, Metrics.Edge, 0);
    }
}
