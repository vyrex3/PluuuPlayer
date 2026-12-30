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

/// <summary>Alles zum Titel, der auf dem anderen Gerät läuft: Format, Sprache, Kapitel, Figuren, Merken und Bewerten.</summary>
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
        Children.AddRange([_panel.Within(980).Margin(Metrics.Edge, 0, Metrics.Edge, 0), _chapters, _figures, _about.Within(980).Margin(Metrics.Edge, 0, Metrics.Edge, 0)]);
    }

    public string ItemId => _item.Id;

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
        _parts = _client.Chapters(details, details.RuntimeSeconds ?? 0);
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

    /// <summary>Was das andere Gerät gerade meldet: Stelle, Tonspur, Untertitel.</summary>
    public void Update()
    {
        if (App.Connect.Target is not { } target || target.NowPlayingItem?.Id != _item.Id) return;
        var state = target.PlayState;
        var shown = $"{state?.MediaSourceId}{state?.AudioStreamIndex}{state?.SubtitleStreamIndex}{state?.PlayMethod}{target.TranscodingInfo}{_isFavorite}{_stars}{_message}{_details is null}{App.Trackers.IsConnected(TrackerService.Trakt)}";
        if (shown != _shown)
        {
            _shown = shown;
            ShowPanel(target);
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

    private void ShowPanel(RemoteDevice target)
    {
        var known = _details ?? _item;
        var state = target.PlayState;
        var source = known.MediaSources?.FirstOrDefault(entry => entry.Id == state?.MediaSourceId) ?? known.MediaSources?.FirstOrDefault();
        var labels = source is null ? [] : MediaBadges.Line(source, state?.AudioStreamIndex);
        if (state?.PlayMethod == "Transcode" && target.TranscodingInfo is { } change)
        {
            var parts = string.Join(", ", new[] { change.IsVideoDirect == true ? null : change.VideoCodec?.ToUpperInvariant(), change.IsAudioDirect == true ? null : change.AudioCodec?.ToUpperInvariant() }.OfType<string>());
            labels.Add(parts.Length == 0 ? "Umgewandelt" : $"Umgewandelt: {parts}");
        }
        void Send(string command, int index) => App.Connect.Do((client, device) => client.Command(device, command, ("Index", $"{index}")));

        List<Control?> buttons = [];
        if (source?.AudioStreams is { Count: > 0 } sounds && target.Can("SetAudioStreamIndex"))
        {
            var active = state?.AudioStreamIndex ?? (sounds.FirstOrDefault(stream => stream.IsDefault == true) ?? sounds[0]).Index;
            buttons.Add(Choice("Sprache", Symbols.Volume, sounds.Select(stream => (SoundName(stream), stream.Index == active, (Action)(() => Send("SetAudioStreamIndex", stream.Index ?? 0))))));
        }
        if (source?.SubtitleStreams is { Count: > 0 } texts && target.Can("SetSubtitleStreamIndex"))
        {
            var active = state?.SubtitleStreamIndex ?? -1;
            buttons.Add(Choice("Untertitel", Symbols.Subtitles, texts.Select(stream => (stream.DisplayTitle ?? Formats.Language(stream.Language) ?? "Untertitel", stream.Index == active, (Action)(() => Send("SetSubtitleStreamIndex", stream.Index ?? 0))))
                .Prepend(("Aus", active < 0, () => Send("SetSubtitleStreamIndex", -1)))));
        }
        if (target.IsPluuu) buttons.Add(Choice("Tonausgabe", Symbols.Sliders, Enum.GetValues<AudioLayout>().Select(layout => (layout.Title(), false, (Action)(() =>
        {
            App.Connect.Do((client, device) => client.SetAudioLayout(device, layout));
            Say($"„{target.Name}“ gibt den Ton jetzt so aus: {layout.Title()}");
        })))));
        if (_whole is { } whole)
        {
            buttons.Add(new ThemedButton(_isFavorite ? "Favorit" : "Zu den Favoriten", _isFavorite, SetFavorite, _isFavorite ? Symbols.Star : Symbols.StarLine));
            if (App.Trackers.IsConnected(TrackerService.Trakt))
                buttons.Add(new ThemedButton("Zur Trakt-Bibliothek", false, () => Work("In deiner Sammlung", (client, entry, token) => client.SetCollection(entry, true, token), TrackerService.Trakt), Symbols.Plus));
            buttons.Add(new ThemedButton("Merkliste", false, () => Work("Auf der Merkliste", (client, entry, token) => client.SetWatchlist(entry, true, token)), Symbols.BookmarkLine));
            buttons.Add(Choice(_stars is { } stars ? $"Bewertet: {stars}" : "Bewerten", Symbols.Star, Enumerable.Range(1, 10).Reverse().Select(value => ($"{value} von 10", _stars == value, (Action)(() =>
            {
                _stars = value;
                Work($"Mit {value} von 10 bewertet", (client, entry, token) => client.Rate(entry, value, token));
            })))));
        }
        _panel.Child = labels.Count == 0 && buttons.Count == 0 ? null : new ThemedPanel(Ui.Column(14,
            labels.Count == 0 ? null : Ui.Flow(8, labels.Select(label => new Sticker(label))), Ui.Flow(12, buttons), _message is null ? null : Ui.Text(_message, 15, FontWeight.Bold)));
    }

    private static string SoundName(JellyfinStream stream) => string.Join(" · ", new[]
    {
        Formats.Language(stream.Language) ?? stream.Title ?? "Tonspur",
        MediaBadges.AudioName(stream.Codec ?? "", stream.Profile, stream.AudioSpatialFormat == "DolbyAtmos" || stream.Profile?.Contains("Atmos", StringComparison.OrdinalIgnoreCase) == true, stream.AudioSpatialFormat == "DTSX"),
        MediaBadges.ChannelLayout(stream.Channels ?? 0), LosslessAudio.IsLossless(stream.Codec ?? "", stream.Profile) ? "Lossless" : null,
    }.OfType<string>());

    /// <summary>Knopf mit einer Liste zum Auswählen.</summary>
    private static ThemedButton Choice(string title, string symbol, IEnumerable<(string Title, bool IsSelected, Action Choose)> choices)
    {
        ThemedButton? button = null;
        button = new ThemedButton(title, false, () =>
        {
            var menu = new ContextMenu();
            foreach (var (name, isSelected, choose) in choices)
            {
                var entry = new MenuItem { Header = name, Icon = isSelected ? Ui.Icon(Symbols.Check, 18) : null };
                entry.Click += (_, _) => choose();
                menu.Items.Add(entry);
            }
            menu.Open(button!);
        }, symbol);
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
