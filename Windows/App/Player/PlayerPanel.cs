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
using PluuuPlayer.Views;

namespace PluuuPlayer.Player;

internal enum PlayerTab { Channels, Guide, Episodes, Chapters, Info, Characters, Source, Tracks }

/// <summary>Seitenfenster im Player: Folgen, Kapitel, Info, Charaktere, Quelle sowie Ton und Bild. Beim Fernsehen Sender und Programm.</summary>
internal sealed class PlayerPanel : View
{
    private readonly PlayerView _player;
    private readonly PlaybackController _playback;
    private readonly JellyfinClient _client;
    private readonly Action _close;
    private PlayerTab _tab;
    private Control? _content;
    private string _shown = "";

    public PlayerPanel(PlayerView player, PlaybackController playback, JellyfinClient client, PlayerTab tab, Action close)
    {
        (_player, _playback, _client, _tab, _close) = (player, playback, client, tab, close);
        Width = 480;
    }

    public PlayerTab Tab => _tab;

    private List<PlayerTab> Tabs()
    {
        List<PlayerTab> tabs = [];
        var (item, isLocal) = (_playback.Item, _playback.Active?.Method == StreamMethod.Local);
        if (item is { Kind: ItemKind.Channel }) tabs.AddRange([PlayerTab.Channels, PlayerTab.Guide]);
        if (!_playback.IsLive && item is not null)
        {
            if (item is { Kind: ItemKind.Episode, SeriesId: not null }) tabs.Add(PlayerTab.Episodes);
            if (_playback.Chapters.Count > 0) tabs.Add(PlayerTab.Chapters);
            tabs.AddRange([PlayerTab.Info, PlayerTab.Characters]);
            if (!isLocal) tabs.Add(PlayerTab.Source);
        }
        tabs.Add(PlayerTab.Tracks);
        return tabs;
    }

    private static string Title(PlayerTab tab) => tab switch
    {
        PlayerTab.Channels => "Sender", PlayerTab.Guide => "Programm", PlayerTab.Episodes => "Folgen", PlayerTab.Chapters => "Kapitel", PlayerTab.Info => "Info", PlayerTab.Characters => "Charaktere", PlayerTab.Source => "Quelle", _ => "Ton und Bild",
    };

    /// <summary>Wechselt den Reiter. Gibt es ihn hier nicht, etwa Folgen bei einem Film, nimmt das Fenster den ersten.</summary>
    public void Choose(PlayerTab tab)
    {
        (_tab, _content) = (tab, null);
        Refresh();
    }

    public void Update()
    {
        if (_shown != State(Tabs()))
        {
            // Läuft jetzt eine andere Folge, gehören auch Info und Kapitel zu ihr. Die Folgenliste bleibt stehen.
            if (_tab is not (PlayerTab.Episodes or PlayerTab.Channels)) _content = null;
            Refresh();
        }
        if (_content is TrackPanel tracks) tracks.Update();
        else if (_content is SourceTab source) source.Update();
        else if (_content is EpisodesTab episodes) episodes.Update();
        else if (_content is ChannelsTab channels) channels.Update();
    }

    private string State(List<PlayerTab> tabs) => $"{_playback.Item?.Id}{string.Join(",", tabs)}";

    protected override Control Build()
    {
        var tabs = Tabs();
        _shown = State(tabs);
        if (!tabs.Contains(_tab)) (_tab, _content) = (tabs[0], null);
        _content ??= _tab switch
        {
            PlayerTab.Channels => new ChannelsTab(_player, _playback, _client),
            PlayerTab.Guide => new GuideTab(_playback, _client),
            PlayerTab.Episodes => new EpisodesTab(_player, _playback, _client),
            PlayerTab.Chapters => new ChaptersTab(_playback),
            PlayerTab.Info => new InfoTab(_playback),
            PlayerTab.Characters => new CharactersTab(_playback, _client),
            PlayerTab.Source => new SourceTab(_playback),
            _ => new TrackPanel(_playback, _player.RecordHere),
        };
        (_content.Parent as Panel)?.Children.Remove(_content);
        var layout = new Grid { RowDefinitions = new RowDefinitions("Auto,Auto,*"), Background = Colors.Background.Color.Brush(0.96) };
        layout.Children.Add(Ui.Columns("*,Auto", 12, Ui.Text(Title(_tab), 24, FontWeight.Black),
            new SquishButton(Ui.Text("Fertig", 16, FontWeight.Bold).Margin(10, 6, 10, 6), _close) { Focusable = false }).Margin(34, 18, 22, 8));
        if (tabs.Count > 1)
        {
            var row = Ui.Flow(8, tabs.Select(tab => new ThemedButton(Ui.Text(Title(tab), 13.5, FontWeight.ExtraBold, lines: 1), tab == _tab, () => Choose(tab)) { Focusable = false, MinHeight = 38 }.Named(Title(tab), showsTip: false)))
                .Margin(30, 0, 18, 12);
            Grid.SetRow(row, 1);
            layout.Children.Add(row);
        }
        Grid.SetRow(_content, 2);
        layout.Children.Add(_content);
        TextElement.SetForeground(layout, Colors.Background.Text.Brush());
        return layout;
    }

    /// <summary>Zeile mit Bild, wie Folgen, Kapitel und Figuren sie brauchen.</summary>
    internal static SquishButton Row(AppTheme theme, Control? picture, string title, string? details, bool isCurrent, Action action, Control? more = null)
    {
        var box = new Border
        {
            CornerRadius = new CornerRadius(12), Padding = new Thickness(8), Background = (isCurrent ? theme.Colors.Accent : theme.Colors.Surface).Brush,
            Child = Ui.Columns("Auto,*", 12, picture, Ui.Column(2, Ui.Text(title, 14.5, FontWeight.ExtraBold, lines: 2), details is null ? null : Ui.Text(details, 12.5, FontWeight.SemiBold, 0.8, lines: 2), more).Align(vertical: VerticalAlignment.Center)),
        };
        TextElement.SetForeground(box, (isCurrent ? theme.Colors.Accent : theme.Colors.Surface).Text.Brush());
        return new SquishButton(box, action, 1.01) { Focusable = false, HorizontalContentAlignment = HorizontalAlignment.Stretch }.Named(title, showsTip: false);
    }

    internal static Border Picture(string? url, double width, double height, bool isRound = false) => new()
    {
        Width = width, Height = height, CornerRadius = new CornerRadius(isRound ? width / 2 : 7), ClipToBounds = true, VerticalAlignment = VerticalAlignment.Top, Child = new RemoteImage(url, 320),
    };

    /// <summary>Liste zum Scrollen, die den laufenden Eintrag gleich zeigt.</summary>
    internal static ScrollViewer List(Control content, Control? current, Vector? offset = null)
    {
        var scroll = Ui.Scroll(content.Margin(30, 4, 26, 28));
        scroll.AttachedToVisualTree += (_, _) => Dispatcher.UIThread.Post(() =>
        {
            if (offset is { } known) scroll.Offset = known;
            else if (current?.TranslatePoint(default, content) is { } point) scroll.Offset = new Vector(0, Math.Max(point.Y - 60, 0));
        }, DispatcherPriority.Loaded);
        return scroll;
    }
}

/// <summary>Staffeln und Folgen der Serie. Ein Klick wechselt sofort.</summary>
internal sealed class EpisodesTab(PlayerView player, PlaybackController playback, JellyfinClient client) : View
{
    private EpisodeBook? _book;
    private EpisodeBook.Season? _season;
    private string? _failure;
    private string? _playing;
    private ScrollViewer? _scroll;
    private bool _keepsPlace;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        AppModel.Shared.LibraryChanged += Reload;
        if (_book is null) Load();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        AppModel.Shared.LibraryChanged -= Reload;
    }

    private async void Load()
    {
        if (playback.Item is not { SeriesId: { } series } item) return;
        (_failure, _playing) = (null, item.Id);
        try
        {
            _book = await player.Book(series);
            _season = _book.SeasonOf(item);
            if (_season is not null) await _book.Load(_season);
        }
        catch (JellyfinException error) { _failure = error.Message; }
        Refresh();
    }

    /// <summary>Nach einer Folge steht dort „Gesehen“.</summary>
    private async void Reload()
    {
        if (_book is not { } book || _season is not { } season) return;
        try { await book.Load(season, isForced: true); }
        catch (JellyfinException) { return; }
        _keepsPlace = true;
        Refresh();
    }

    public void Update()
    {
        if (_playing == playback.Item?.Id) return;
        _playing = playback.Item?.Id;
        if (playback.Item is { } item && _book?.SeasonOf(item) is { } season && season != _season) Choose(season);
        else
        {
            _keepsPlace = true;
            Refresh();
        }
    }

    private async void Choose(EpisodeBook.Season season)
    {
        _season = season;
        Refresh();
        if (_book is null || _book.Episodes(season) is not null) return;
        try { await _book.Load(season); }
        catch (JellyfinException error) { _failure = error.Message; }
        if (_season == season) Refresh();
    }

    protected override Control Build()
    {
        Vector? offset = _keepsPlace ? _scroll?.Offset : null;
        _keepsPlace = false;
        if (_failure is not null) return new FailureView(_failure, Load);
        if (_book is not { } book) return new BusyRing().Margin(0, 40, 0, 0).Align(vertical: VerticalAlignment.Top);
        Control? current = null;
        var episodes = _season is null ? [] : book.Episodes(_season);
        var rows = episodes?.Select(episode =>
        {
            var isPlaying = episode.Id == playback.Item?.Id;
            var progress = episode.UserData?.PlayedPercentage ?? 0;
            var state = isPlaying ? "Läuft gerade" : episode.UserData?.Played == true ? "Gesehen" : progress > 1 ? $"{(int)progress} % gesehen" : null;
            var picture = Ui.Layers(PlayerPanel.Picture(client.ImageUrl(episode, ImageShape.Landscape, 320), 124, 70), progress is > 1 and < 100 ? new ProgressLine(progress / 100, 5).Align(vertical: VerticalAlignment.Bottom).Margin(6, 0, 6, 5) : null);
            var row = PlayerPanel.Row(Theme, picture, episode.IndexNumber is { } number ? $"{number}. {episode.Title}" : episode.Title,
                string.Join(" · ", new[] { state, episode.RuntimeSeconds is { } seconds ? Formats.ShortDuration(seconds) : null }.OfType<string>()), isPlaying, () => player.PlayEpisode(episode));
            if (isPlaying) current = row;
            return row;
        }).ToList();
        var list = Ui.Column(16,
            book.Seasons.Count < 2 ? null : Ui.Flow(8, book.Seasons.Select(season => new ThemedButton(Ui.Text(season.Title, 13, FontWeight.ExtraBold, lines: 1), season == _season, () => Choose(season)) { Focusable = false, MinHeight = 36 }.Named(season.Title, showsTip: false))),
            rows is null ? new BusyRing().Margin(0, 30, 0, 0) : rows.Count == 0 ? Ui.Text("Der Server kennt zu dieser Staffel keine Folgen.") : Ui.Column(9, rows));
        return _scroll = PlayerPanel.List(list, current, offset);
    }
}

/// <summary>Alle Sender mit dem, was gerade läuft. Ein Klick schaltet um, das Bild läuft daneben weiter.</summary>
internal sealed class ChannelsTab(PlayerView player, PlaybackController playback, JellyfinClient client) : View
{
    private sealed class List(Func<JellyfinItem, LiveRow> make) : TileGrid<JellyfinItem>((channel, _) => make(channel), channel => (channel.Id, channel.ChannelNumber, channel.Title))
    {
        protected override double Smallest => double.PositiveInfinity;
        protected override int FewestColumns => 1;
        protected override double Gap => 8;
        protected override double HeightFor(double width) => 84;
        protected override double SlotFor(double width) => 84;

        public double Top(int index) => index * 92;
        public void Update() { foreach (var row in Children.OfType<LiveRow>()) row.Update(); }
    }

    private sealed class Entry(PlayerView player, PlaybackController playback, JellyfinClient client, LiveModel model, JellyfinItem channel) : LiveRow
    {
        protected override object State => (model.Current(channel.Id), model.Next(channel.Id), model.Programs(channel.Id) is null, DateTime.Now.Minute, playback.Item?.Id == channel.Id);

        protected override Control Content()
        {
            var (now, next) = (model.Current(channel.Id), model.Next(channel.Id));
            return PlayerPanel.Row(Theme, new ChannelLogo(client, channel).Sized(76, 56), string.Join("  ", new[] { channel.ChannelNumber, channel.Title }.OfType<string>()),
                now is null ? model.Programs(channel.Id) is null ? "Programm lädt …" : "Keine Programmdaten" : $"{now.Title} · bis {Formats.Clock(now.End)}", playback.Item?.Id == channel.Id, () => player.Tune(channel),
                next is null ? null : Ui.Text($"{Formats.Clock(next.Start)}  {next.Title}", 11.5, FontWeight.SemiBold, 0.75, lines: 1));
        }
    }

    private readonly LiveModel _model = AppModel.Shared.Live(client);
    private List? _list;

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
        if (_model.Channels is not { Count: > 0 } channels)
        {
            _list = null;
            return _model.Failure is { } failure ? new FailureView(failure, () => _ = _model.Open(isForced: true))
                : _model.IsLoading || _model.Channels is null ? new BusyRing().Margin(0, 40, 0, 0).Align(vertical: VerticalAlignment.Top) : Ui.Text("Dein Server kennt keine Sender.").Margin(30, 10, 26, 0);
        }
        _list = new List(channel => new Entry(player, playback, client, _model, channel));
        _list.RangeChanged += shown => _model.Need(shown.Select(channel => channel.Id), DateTimeOffset.Now, DateTimeOffset.Now.AddHours(3));
        _list.SetItems(channels);
        var (scroll, list, start) = (Ui.Scroll(_list.Margin(30, 4, 26, 28)), _list, channels.FindIndex(channel => channel.Id == playback.Item?.Id));
        // Der laufende Sender steht gleich im Bild.
        scroll.AttachedToVisualTree += (_, _) => Dispatcher.UIThread.Post(() => { if (start > 2) scroll.Offset = new Vector(0, list.Top(start) - 92); }, DispatcherPriority.Loaded);
        return scroll;
    }
}

/// <summary>Was auf dem laufenden Sender in den nächsten Stunden kommt.</summary>
internal sealed class GuideTab(PlaybackController playback, JellyfinClient client) : View
{
    private readonly LiveModel _model = AppModel.Shared.Live(client);
    private int _shown = -1;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        _model.ProgramsChanged += Fill;
        if (playback.Item is { } channel) _model.Need([channel.Id], DateTimeOffset.Now, DateTimeOffset.Now.AddHours(12));
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        _model.ProgramsChanged -= Fill;
    }

    private void Fill()
    {
        if (Coming()?.Count != _shown) Refresh();
    }

    private List<LiveProgram>? Coming() => playback.Item is { } channel ? _model.Programs(channel.Id)?.Where(program => program.End > DateTimeOffset.Now).Take(60).ToList() : null;

    protected override Control Build()
    {
        var programs = Coming();
        _shown = programs?.Count ?? -1;
        if (programs is null) return _model.ProgramFailure is { } failure ? Ui.Text(failure).Margin(30, 10, 26, 0) : new BusyRing().Margin(0, 40, 0, 0).Align(vertical: VerticalAlignment.Top);
        if (programs.Count == 0) return Ui.Text("Zu diesem Sender kennt dein Server kein Programm.").Margin(30, 10, 26, 0);
        return PlayerPanel.List(Ui.Column(9, programs.Select(program =>
        {
            var isRunning = program.Start <= DateTimeOffset.Now;
            var text = string.IsNullOrEmpty(program.Overview) ? null : Ui.Text(program.Overview, 12, opacity: 0.85, lines: 2);
            return (Control)PlayerPanel.Row(Theme, null, $"{Formats.Clock(program.Start)}  {program.Title}", (isRunning ? "Läuft gerade, bis " : "bis ") + Formats.Clock(program.End), isRunning, () => { if (text is not null) text.MaxLines = text.MaxLines == 2 ? 30 : 2; }, text);
        })), null);
    }
}

/// <summary>Kapitel zum Anspringen. Fehlen sie, helfen feste Abschnitte.</summary>
internal sealed class ChaptersTab(PlaybackController playback) : View
{
    private int _current = -2;
    private ScrollViewer? _scroll;
    private int _count;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        playback.TimeChanged += Follow;
        playback.Changed += Follow;
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        playback.TimeChanged -= Follow;
        playback.Changed -= Follow;
    }

    private void Follow()
    {
        if (Chapters.Current(playback.Chapters, playback.Position) != _current || playback.Chapters.Count != _count) Refresh();
    }

    protected override Control Build()
    {
        var chapters = playback.Chapters;
        Vector? offset = _count == chapters.Count ? _scroll?.Offset : null;
        (_current, _count) = (Chapters.Current(chapters, playback.Position), chapters.Count);
        Control? current = null;
        var hasPictures = chapters.Any(chapter => chapter.Image is not null);
        var rows = chapters.Select((chapter, number) =>
        {
            var row = PlayerPanel.Row(Theme, hasPictures ? PlayerPanel.Picture(chapter.Image, 124, 70) : null, chapter.Title, Formats.PlaybackTime(chapter.Start), number == _current, () => playback.SeekTo(chapter.Start));
            if (number == _current) current = row;
            return row;
        }).ToList();
        return _scroll = PlayerPanel.List(Ui.Column(9, [playback.HasChapters ? null : Ui.Text("Dieser Titel hat keine Kapitel. Spring stattdessen in festen Schritten.", 13.5, FontWeight.SemiBold, 0.8).Margin(0, 0, 0, 6), .. rows]), current, offset);
    }
}

/// <summary>Worum es geht, und was gerade läuft.</summary>
internal sealed class InfoTab(PlaybackController playback) : View
{
    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        playback.DetailsLoaded += Refresh;
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        playback.DetailsLoaded -= Refresh;
    }

    protected override Control Build()
    {
        if ((playback.Details ?? playback.Item) is not { } item) return new Panel();
        var facts = new[]
        {
            item.EpisodeLabel, item.ProductionYear?.ToString(), playback.Duration > 0 ? Formats.ShortDuration(playback.Duration) : null, item.OfficialRating, item.CommunityRating is { } rating ? $"★ {rating:0.0}" : null,
        }.OfType<string>().Concat((item.Genres ?? []).Take(4));
        string? Names(string type) => (item.People ?? []).Where(person => person.Type == type).Select(person => person.Name).OfType<string>().Distinct().Take(4).ToList() is { Count: > 0 } names ? string.Join(", ", names) : null;
        var makers = new[] { ("Regie", Names("Director")), ("Drehbuch", Names("Writer")) }.Where(entry => entry.Item2 is not null).Select(entry => Form.Value(entry.Item1, entry.Item2));
        return Ui.Scroll(Ui.Column(18,
            Ui.Column(3, item.SeriesName is null ? null : Ui.Text(item.SeriesName, 15, FontWeight.Bold, 0.8), Ui.Text(item.Title, 23, FontWeight.Black)),
            Ui.Flow(7, facts.Select(fact => new Sticker(fact))),
            Ui.Text(string.IsNullOrEmpty(item.Overview) ? "Zu diesem Titel hat dein Server keine Beschreibung." : item.Overview, 15),
            Form.Section("Was gerade läuft", null, makers.Concat(
            [
                Form.Value("Bild", playback.VideoFormat), Form.Value("Ton", playback.AudioFormat ?? "–"), Form.Value("Quelle", playback.SourceTitle),
                playback.Plan?.Source is { } source && new VersionInfo(source).SizeInGigabytes is { } size ? Form.Value("Größe", $"{size:0.##} GB") : null,
                .. playback.Facts().Where(fact => fact.Name is "Datei" or "Jetzt" or "Weg").Select(fact => Form.Value(fact.Name, fact.Value)),
            ]))).Margin(30, 4, 26, 28));
    }
}

/// <summary>Wer mitspielt. Bei Anime die Figuren von AniList mit ihren Kräften, sonst die Rollen mit ihren Schauspielern.</summary>
internal sealed class CharactersTab(PlaybackController playback, JellyfinClient client) : View
{
    private static CharacterCenter Center => AppModel.Shared.Characters;
    private List<AnimeCharacter> _characters = [];
    private List<JellyfinPerson> _people = [];
    private string? _open;
    private bool _isLoading = true;
    private ScrollViewer? _scroll;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        Center.Translated += Refresh;
        if (_isLoading) Load();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        Center.Translated -= Refresh;
    }

    private async void Load()
    {
        if (playback.Item is not { } item) return;
        try
        {
            // Eine Folge nennt oft nur ihre Gäste. Die Hauptrollen stehen bei der Serie.
            var details = playback.Details ?? await client.Item(item.Id);
            var whole = item.SeriesId is { } series ? await client.Item(series) : details;
            _people = [.. (whole.People ?? []).Concat(details.People ?? []).Where(person => person.IsActor).DistinctBy(person => (person.Id, person.Role)).Take(40)];
            Refresh();
            if (AppModel.Shared.IsAnime(whole) || AppModel.Shared.IsAnime(details)) _characters = await Center.Load(whole);
        }
        catch (Exception error) when (error is JellyfinException or TrackerException or HttpRequestException or OperationCanceledException) { }
        _isLoading = false;
        Refresh();
        foreach (var character in _characters.Where(character => character.IsMain).Take(8)) await Center.Translate(character.Powers ?? character.About, isAutomatic: true);
    }

    private async void Open(AnimeCharacter character)
    {
        _open = _open == character.Id.ToString() ? null : character.Id.ToString();
        Refresh();
        if (_open is null) return;
        await Center.Translate(character.Powers, isAutomatic: false);
        await Center.Translate(character.About, isAutomatic: false);
    }

    protected override Control Build()
    {
        var offset = _scroll?.Offset;
        List<Control?> rows = [];
        if (_characters.Count > 0)
        {
            rows.AddRange(_characters.Select(character =>
            {
                var (isOpen, kind) = (_open == character.Id.ToString(), character.IsMain ? "Hauptfigur" : "Nebenfigur");
                var text = character.Powers ?? character.About;
                Control? Part(string title, string? part) => part is null ? null : Ui.Column(2, Ui.Text(title, 13, FontWeight.Black), Ui.Text(Center.Text(part), 13));
                Control? more = !isOpen ? text is null ? null : Ui.Text(Center.Text(text), 12.5, opacity: 0.9, lines: 3)
                    : Ui.Column(8, Part("Kräfte", character.Powers), Part("Über die Figur", character.About), character.Voice is { } voice ? Ui.Text($"Stimme: {voice}", 12.5, FontWeight.SemiBold, 0.8) : null,
                        text is null ? Ui.Text("AniList hat zu dieser Figur noch keinen Text.", 12.5) : null).Margin(0, 4, 0, 0);
                return PlayerPanel.Row(Theme, PlayerPanel.Picture(character.Image, 62, 88), character.Name, character.Powers is null ? kind : $"{kind} · Kräfte", false, () => Open(character), more);
            }));
            rows.Add(Ui.Text("Quelle: AniList. Die deutschen Texte übersetzt MyMemory automatisch.", 12, FontWeight.SemiBold, 0.7).Margin(0, 8, 0, 0));
        }
        else
        {
            rows.AddRange(_people.Select(person =>
            {
                var hasRole = !string.IsNullOrEmpty(person.Role);
                return PlayerPanel.Row(Theme, PlayerPanel.Picture(client.ImageUrl(person, 200), 58, 58, isRound: true), (hasRole ? person.Role : person.Name) ?? "", hasRole ? $"gespielt von {person.Name}" : null, false, () => { });
            }));
            if (_isLoading) rows.Add(new BusyRing().Margin(0, 30, 0, 0));
            else if (_people.Count == 0) rows.Add(Ui.Text("Zu diesem Titel kennt dein Server keine Rollen."));
        }
        return _scroll = PlayerPanel.List(Ui.Column(9, rows), null, offset);
    }
}

/// <summary>Andere Fassung desselben Titels. Der Player bleibt dabei an derselben Stelle.</summary>
internal sealed class SourceTab(PlaybackController playback) : View
{
    private string? _resolution;
    private string _shown = "";
    private ScrollViewer? _scroll;

    private string State => $"{playback.Plan?.Source.Id}{playback.Versions.Count}{playback.HasPicture}{playback.Failure}";

    public void Update()
    {
        if (_shown != State) Refresh();
    }

    protected override Control Build()
    {
        var offset = _scroll?.Offset;
        _shown = State;
        if (playback.Plan is not { } plan) return new BusyRing().Margin(0, 40, 0, 0).Align(vertical: VerticalAlignment.Top);
        var resolutions = playback.Versions.Select(version => new VersionInfo(version).Resolution).OfType<string>().Distinct().ToList();
        if (_resolution is not null && !resolutions.Contains(_resolution)) _resolution = null;
        var shown = playback.Versions.Where(version => _resolution is null || new VersionInfo(version).Resolution == _resolution);
        return _scroll = PlayerPanel.List(Ui.Column(12,
        [
            Ui.Text(playback.Versions.Count < 2 ? "Dieser Titel hat auf deinem Server nur eine Quelle. Kleiner rechnen kann der Server ihn unter „Ton und Bild“." : "Es geht an derselben Stelle weiter.", 13.5, FontWeight.SemiBold, 0.8),
            resolutions.Count < 2 ? null : Ui.Flow(8, resolutions.Prepend(null).Select(value => new ThemedButton(Ui.Text(value ?? "Alle", 13, FontWeight.ExtraBold), _resolution == value, () =>
            {
                _resolution = value;
                Refresh();
            }) { Focusable = false, MinHeight = 36 })),
            .. shown.Select(version =>
            {
                var isPlaying = version.Id == plan.Source.Id;
                var colors = isPlaying ? Colors.Accent : Colors.Surface;
                var box = new Border { CornerRadius = new CornerRadius(12), Padding = new Thickness(14, 12), Background = colors.Brush, Child = Ui.Columns("*,Auto", 12, new VersionRow(version), !isPlaying ? null : playback.HasPicture ? Ui.Icon(Symbols.Check, 24) : new BusyRing(24)) };
                TextElement.SetForeground(box, colors.Text.Brush());
                return new SquishButton(box, () => _ = playback.SelectVersion(version.Id), 1.01) { Focusable = false, HorizontalContentAlignment = HorizontalAlignment.Stretch }.Named(new VersionInfo(version).Title, showsTip: false);
            }),
        ]), null, offset);
    }
}
