using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Layout;
using Avalonia.Media;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Views;

/// <summary>Alles zu einem Film, einer Serie oder einer Folge.</summary>
public sealed class DetailPage(JellyfinClient client, JellyfinItem item) : Page(client)
{
    private JellyfinItem? _details;
    private List<JellyfinItem> _similar = [];
    private List<JellyfinItem>? _bonus;
    private string? _failure;
    private int? _version;
    private SeriesSection? _series;
    private CharacterSection? _characters;
    private AnimeSections? _sections;
    private ScrollViewer? _scroll;
    /// <summary>Kommen später mehr Angaben dazu, baut sich die Seite neu. Auftreten soll sie nur einmal.</summary>
    private bool _hasEntered;

    /// <summary>Bis die vollständigen Daten da sind, reicht die Kurzfassung aus der Liste.</summary>
    private JellyfinItem Shown => App.Resume.Apply(_details ?? item);

    public override string Title => item.Title;
    public override bool BleedsToTop => true;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        App.LibraryChanged += Update;
        App.Resume.Changed += Refresh;
        App.Connect.Changed += TargetChanged;
        App.Party.Changed += TargetChanged;
        Update();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        App.LibraryChanged -= Update;
        App.Resume.Changed -= Refresh;
        App.Connect.Changed -= TargetChanged;
        App.Party.Changed -= TargetChanged;
    }

    private (string?, bool) _target;

    /// <summary>Der Knopf zum Abspielen sagt, wo der Film laufen wird.</summary>
    private void TargetChanged()
    {
        var now = (App.Connect.Target?.Name, App.Party.IsActive);
        if (_target == now) return;
        _target = now;
        Refresh();
    }

    private async void Update()
    {
        if (_version == App.LibraryVersion) return;
        _version = App.LibraryVersion;
        _failure = null;
        // Zu einer einzelnen Folge gibt es nichts Ähnliches, wohl aber zu ihrer Serie.
        var similar = _similar.Count > 0 ? Task.FromResult(_similar) : Client.Similar(item.Kind == ItemKind.Episode ? item.SeriesId ?? item.Id : item.Id);
        // Was schon als Anime erkannt ist, bleibt es beim Neuladen.
        try { _details = await Client.Item(item.Id) is var loaded && _details?.IsAnime == true ? loaded.AsAnime() : loaded; }
        catch (Exception error) { _failure = Formats.ErrorText(error); }
        Refresh();
        if (_details is { } known && await App.Characters.Recognize(known, Client) is { IsAnime: true } anime && !known.IsAnime && _details == known)
        {
            _details = anime;
            Refresh();
        }
        if (_bonus is null && item.Kind is ItemKind.Movie or ItemKind.Series)
        {
            _bonus = await Client.Bonus(item.Id);
            if (_bonus.Count > 0) Refresh();
        }
        try
        {
            var found = await similar;
            if (found.Count == 0 || found == _similar) return;
            _similar = found;
            Refresh();
        }
        catch (JellyfinException) { }
    }

    protected override Control Build()
    {
        var offset = _scroll?.Offset ?? default;
        var shown = Shown;
        if (_sections is null && _series is { Parent: Panel old }) old.Children.Remove(_series);
        if (_characters is { Parent: Panel other }) other.Children.Remove(_characters);
        if (_sections is { Parent: Panel both }) both.Children.Remove(_sections);
        if (shown.Kind == ItemKind.Series) _series ??= new SeriesSection(Client, shown);
        var hasCharacters = App.IsAnime(shown) && shown.Kind is ItemKind.Series or ItemKind.Movie;
        // Ein Film hat keine Folgen, dort stehen die Figuren gleich mit auf der Seite.
        if (hasCharacters && shown.Kind == ItemKind.Movie) _characters ??= new CharacterSection(shown);
        if (hasCharacters && _series is not null) _sections ??= new AnimeSections(_series, shown);
        var people = shown.People ?? [];
        var cast = (people.Any(person => person.IsActor) ? people.Where(person => person.IsActor) : people).Take(30).ToList();

        T First<T>(T control, int order) where T : Control => _hasEntered ? control : control.Entering(order);
        var info = Ui.Column(20,
            Ui.Flow(8, Facts(shown).Concat(shown.MediaSources?.FirstOrDefault() is { } source ? MediaBadges.For(source) : []).Select((fact, index) => First(new Sticker(fact), index))),
            shown.IsPlayable ? First(PlayButtons(shown), 3) : shown.Kind == ItemKind.Series ? First(Ui.Flow(12, new ShuffleButton(shown.Id, ["Episode"]), PlayedButton(shown), new FavoriteButton(Client, shown), Trailer(shown)), 3) : null,
            string.IsNullOrEmpty(shown.Overview) ? null : First(new ThemedPanel(Ui.Text(shown.Overview, 15.5)).Limited(), 5),
            _failure is null ? null : new ThemedPanel(Form.Message(Symbols.Warning, _failure)).Limited(),
            _sections is null ? _series : _sections, _characters).Margin(Metrics.Edge, 22, Metrics.Edge, 0);

        _scroll = Ui.Scroll(Ui.Column(26, Header(shown), info,
            cast.Count == 0 ? null : new CastRow(Client, cast),
            _bonus is not { Count: > 0 } bonus ? null : new ItemRow(Client, _ => "Trailer und Extras", bonus),
            _similar.Count == 0 ? null : new ItemRow(Client, words => words.Similar, _similar)).Margin(0, 0, 0, 40));
        _hasEntered = true;
        var scroll = _scroll;
        scroll.AttachedToVisualTree += (_, _) => Avalonia.Threading.Dispatcher.UIThread.Post(() => scroll.Offset = offset, Avalonia.Threading.DispatcherPriority.Loaded);
        return scroll;
    }

    private Control Header(JellyfinItem shown)
    {
        var picture = new RemoteImage(Client.BackdropUrl(shown, 1920) ?? Client.ImageUrl(shown, ImageShape.Landscape, 1920));
        var shade = new Border
        {
            Background = new LinearGradientBrush
            {
                StartPoint = new RelativePoint(0, 0.35, RelativeUnit.Relative), EndPoint = new RelativePoint(0, 1, RelativeUnit.Relative),
                GradientStops = { new GradientStop(Avalonia.Media.Colors.Transparent, 0), new GradientStop(Color.FromArgb(150, 0, 0, 0), 1) },
            },
        };
        var line = shown.SeriesName is null ? null : string.Join(" · ", new[] { shown.SeriesName, shown.EpisodeLabel }.OfType<string>());
        Control? seriesLink = line is null ? null : new SquishButton(new Lettering(() => Ui.Text(line, 18, FontWeight.ExtraBold)), OpenSeries, 1)
        {
            HorizontalAlignment = HorizontalAlignment.Left,
        }.Named("Zur Serie");
        var title = Ui.Column(4, seriesLink, new Lettering(() => Ui.Text(shown.Title, 44, FontWeight.Black, lines: 2)))
            .Align(HorizontalAlignment.Left, VerticalAlignment.Bottom).Margin(Metrics.Edge, 0, Metrics.Edge, 20);
        var border = new Border { Background = Theme.Outline.Brush(), Height = Theme.OutlineWidth, VerticalAlignment = VerticalAlignment.Bottom };
        if (!_hasEntered)
        {
            title.Entering(2, x: -50, y: 0);
            // Das große Bild zieht sich beim Öffnen langsam auf seine Größe zusammen.
            picture.AttachedToVisualTree += (_, _) => Animate.Grow(picture, TopLevel.GetTopLevel(this)?.ClientSize ?? default, 1.12, 1100, springs: false);
        }
        // In flachen Fenstern soll unter dem Bild noch etwas zu sehen sein.
        var height = TopLevel.GetTopLevel(this)?.ClientSize.Height ?? 800;
        var header = Ui.Layers(picture, shade, title, border).Sized(height: Math.Clamp(height * 0.5, 260, 460));
        header.ClipToBounds = true;
        return header;
    }

    private async void OpenSeries()
    {
        if (Shown.SeriesId is not { } id) return;
        try { Open(await Client.Item(id)); }
        catch (JellyfinException) { }
    }

    private static IEnumerable<string> Facts(JellyfinItem shown) => new[]
    {
        shown.ProductionYear?.ToString(),
        shown.Kind == ItemKind.Series || shown.RuntimeSeconds is not { } seconds ? null : Formats.ShortDuration(seconds),
        shown.OfficialRating,
        shown.CommunityRating is { } rating ? $"★ {rating:0.0}" : null,
    }.OfType<string>();

    private Control PlayButtons(JellyfinItem shown)
    {
        var resume = shown.ResumeSeconds;
        var quality = new ThemedButton(App.Settings.Quality.Title(), symbol: Symbols.Sliders);
        quality.Flyout = Menus.Choice(StreamQualities.All, App.Settings.Quality, value => value.GigabytesPerHour() is { } size ? $"{value.Title()} · höchstens {size:0.##} GB pro Stunde" : value.Title(), value =>
        {
            App.Settings = App.Settings with { Quality = value };
            Refresh();
        });
        quality.Named("Qualität beim Schauen");
        return Ui.Flow(12,
            new ThemedButton((resume > 5 ? $"Weiter ab {Formats.PlaybackTime(resume)}" : "Abspielen") + (App.Connect.Target is { } target ? $" auf {target.Name}" : App.Party.IsActive ? " für alle" : ""), true, () => App.Play(shown),
                App.Connect.Target is not null ? Symbols.Cast : App.Party.IsActive ? Symbols.People : Symbols.Play),
            resume > 5 ? new ThemedButton("Von vorn", false, () => App.Play(shown, fromBeginning: true)) : null,
            quality, Trailer(shown),
            PlayedButton(shown), new FavoriteButton(Client, shown),
            new DownloadButton(shown));
    }

    /// <summary>Der Trailer im Internet. Liegt einer auf dem Server, steht er weiter unten.</summary>
    private Control? Trailer(JellyfinItem shown) => shown.RemoteTrailers?.Select(trailer => Uri.TryCreate(trailer.Url, UriKind.Absolute, out var url) && url.Scheme is "https" or "http" ? url : null).FirstOrDefault(url => url is not null) is { } address
        ? new ThemedButton("Trailer", false, () => TopLevel.GetTopLevel(this)?.Launcher.LaunchUriAsync(address), Symbols.Trailer) : null;

    private Control PlayedButton(JellyfinItem shown)
    {
        var isPlayed = shown.UserData?.Played == true;
        return new ThemedButton(Ui.Icon(isPlayed ? Symbols.Eye : Symbols.EyeLine, 22), false, () => Marks.SetPlayed(Client, this, shown, !isPlayed)).Named(isPlayed ? "Als ungesehen markieren" : "Als gesehen markieren");
    }
}

/// <summary>Spielt eine Serie oder Mediathek in zufälliger Reihenfolge.</summary>
internal sealed class ShuffleButton : Decorator
{
    public ShuffleButton(string? parentId, string[] types) => Child = new ThemedButton("Zufällig", false, async () =>
    {
        if (await AppModel.Shared.Shuffle(parentId, types) is { } failure) MainWindow.Of(this)?.Ask("Zufällig abspielen", failure, "Gut", () => { });
    }, Symbols.Wand);
}

/// <summary>Staffeln einer Serie mit ihren Folgen. Ein Klick spielt die Folge ab, das Info-Zeichen öffnet ihre Seite.</summary>
internal sealed class SeriesSection(JellyfinClient client, JellyfinItem series) : View
{
    private sealed record Season(string Id, int? Number, string Name)
    {
        public string Title => Number switch { 0 => "Extras", { } number => $"Staffel {number}", null => Name };
        public bool IsGrouped => Id.StartsWith("nummer-", StringComparison.Ordinal);
    }

    private readonly Dictionary<string, List<JellyfinItem>> _episodes = [];
    /// <summary>Staffeln, deren Folgen nicht ankamen. Beim nächsten Öffnen fragt die App noch einmal.</summary>
    private readonly Dictionary<string, string> _missed = [];
    private List<Season> _seasons = [];
    private Season? _selected;
    private bool _isSearching = true;
    private string? _failure;
    private int? _version;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        AppModel.Shared.LibraryChanged += Update;
        Update();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        AppModel.Shared.LibraryChanged -= Update;
    }

    private void Update()
    {
        if (_version == AppModel.Shared.LibraryVersion) return;
        _version = AppModel.Shared.LibraryVersion;
        Load();
    }

    protected override Control Build()
    {
        if (_selected is not { } season)
        {
            return _isSearching ? Ui.Column(10, new BusyRing(), Ui.Text("Staffeln werden gesucht …", 15, FontWeight.Bold).Align(HorizontalAlignment.Center)).Margin(0, 20, 0, 20)
                : new MascotMessage("Keine Folgen gefunden", _failure ?? "Der Server kennt zu dieser Serie noch keine Folgen.", new ThemedButton("Noch mal suchen", true, Load));
        }
        var shown = _episodes.GetValueOrDefault(season.Id);
        var heading = shown is null ? season.Title : $"{season.Title} · {shown.Count} {(shown.Count == 1 ? "Folge" : "Folgen")}";
        return Ui.Column(18,
            new SectionTitle(heading),
            _seasons.Count < 2 && shown is null ? null : Ui.Flow(12,
            [
                .. _seasons.Count < 2 ? [] : _seasons.Select(other => new ThemedButton(other.Title, other == season, () => Select(other))),
                shown is null ? null : new SeasonDownloadButton(season.Title, shown),
                shown is not { Count: > 0 } ? null : PlayedButton(season, shown),
            ]),
            shown is null ? _missed.TryGetValue(season.Id, out var problem) ? new FailureView(problem, () => Select(season)) : new BusyRing().Margin(0, 20, 0, 20) : Ui.Column(14, shown.Select(episode => new EpisodeRow(client, episode))).Within(1000));
    }

    private Control PlayedButton(Season season, List<JellyfinItem> shown)
    {
        var isPlayed = shown.All(episode => episode.UserData?.Played == true);
        // Selbst geordnete Staffeln kennt der Server nicht, dort zählt jede Folge einzeln.
        return new ThemedButton(isPlayed ? "Staffel ist gesehen" : "Staffel als gesehen markieren", false, () => Marks.SetPlayed(
            client, this, $"{series.Title}, {season.Title}", season.IsGrouped ? shown.Select(episode => episode.Id).ToList() : [season.Id], !isPlayed), isPlayed ? Symbols.Eye : Symbols.EyeLine);
    }

    private void Select(Season season)
    {
        _selected = season;
        _missed.Remove(season.Id);
        Refresh();
        LoadEpisodes(false);
    }

    private async void Load()
    {
        var isFirst = _seasons.Count == 0;
        (_isSearching, _failure) = (true, null);
        if (isFirst) Refresh();
        try
        {
            // Plugins legen Staffeln oft erst an, wenn eine Serie zum ersten Mal geöffnet wird.
            foreach (var delay in new[] { 0, 2, 4, 6 })
            {
                if (delay > 0) await Task.Delay(TimeSpan.FromSeconds(delay));
                if (await FindSeasons() || !IsShown) break;
            }
        }
        catch (Exception error) { _failure = Formats.ErrorText(error); }
        _isSearching = false;
        Refresh();
        LoadEpisodes(true);
    }

    private async Task<bool> FindSeasons()
    {
        var found = await client.Seasons(series.Id);
        if (found.Count > 0)
        {
            _seasons = found.Select(season => new Season(season.Id, season.IndexNumber, season.Title)).ToList();
            // Dort weitermachen, wo noch etwas offen ist.
            var open = found.FirstOrDefault(season => season.UserData?.Played != true && season.IndexNumber > 0)
                ?? found.FirstOrDefault(season => season.IndexNumber > 0) ?? found[0];
            _selected = _seasons.FirstOrDefault(season => season.Id == (_selected?.Id ?? open.Id)) ?? _seasons[0];
            return true;
        }
        // Ohne Staffeln: Folgen direkt holen und selbst nach Staffelnummer ordnen.
        var groups = (await client.AllEpisodes(series.Id)).GroupBy(episode => episode.ParentIndexNumber ?? 1).OrderBy(group => group.Key).ToList();
        if (groups.Count == 0) return false;
        _seasons = groups.Select(group => new Season($"nummer-{group.Key}", group.Key, $"Staffel {group.Key}")).ToList();
        foreach (var group in groups) _episodes[$"nummer-{group.Key}"] = [.. group];
        _selected = _seasons.FirstOrDefault(season => season.Id == _selected?.Id) ?? _seasons.FirstOrDefault(season => season.Number > 0) ?? _seasons[0];
        return true;
    }

    private async void LoadEpisodes(bool isRefresh)
    {
        if (_selected is not { IsGrouped: false } season || !isRefresh && _episodes.ContainsKey(season.Id)) return;
        try
        {
            var found = await client.Episodes(series.Id, season.Id);
            if (found.Count == 0) found = (await client.AllEpisodes(series.Id)).Where(episode => episode.ParentIndexNumber == season.Number).ToList();
            _episodes[season.Id] = found;
            _missed.Remove(season.Id);
        }
        catch (JellyfinException error) { _missed[season.Id] = Formats.ErrorText(error); }
        if (_selected == season) Refresh();
    }
}

internal sealed class EpisodeRow(JellyfinClient client, JellyfinItem episode) : View
{
    protected override Control Build()
    {
        var title = episode.IndexNumber is { } number ? $"{number}. {episode.Title}" : episode.Title;
        var progress = episode.UserData?.PlayedPercentage ?? 0;
        var state = episode.UserData?.Played == true ? "Gesehen" : progress > 1 ? $"{(int)progress} % gesehen" : null;
        var details = string.Join(" · ", new[] { episode.RuntimeSeconds is { } seconds ? Formats.ShortDuration(seconds) : null, state }.OfType<string>());

        var thumbnail = new Border
        {
            Width = Metrics.EpisodeWidth, Height = Metrics.EpisodeWidth * 9 / 16, CornerRadius = new CornerRadius(8), ClipToBounds = true,
            Child = Ui.Layers(new RemoteImage(client.ImageUrl(episode, ImageShape.Landscape, 400), 400), new PlayBadge(),
                progress is > 0 and < 100 ? new ProgressLine(progress / 100, 6).Align(vertical: VerticalAlignment.Bottom).Margin(8, 0, 8, 7) : null),
        };
        var play = new SquishButton(Ui.Columns("Auto,*", 16, thumbnail, Ui.Column(4,
            Ui.Text(title, 16, FontWeight.ExtraBold, lines: 2),
            details.Length == 0 ? null : Ui.Text(details, 12.5, FontWeight.SemiBold, 0.75),
            string.IsNullOrEmpty(episode.Overview) ? null : Ui.Text(episode.Overview, 13, opacity: 0.85, lines: 2)).Align(vertical: VerticalAlignment.Center)),
            () => AppModel.Shared.Play(episode), 1).Named($"{title} abspielen", showsTip: false);
        play.ContextMenu = ItemMenu.For(client, episode, this);
        var info = new SquishButton(Ui.Icon(Symbols.Info, 24).Center().Margin(8, 8, 8, 8), () => Shell.Of(this)?.Push(new DetailPage(client, episode))).Named($"Infos zu {title}");
        var box = new Border
        {
            Background = Colors.Surface.Brush, Padding = new Thickness(10, 10, 10, Theme.Spec.Frame == FrameKind.Drip ? 20 : 10),
            Child = Ui.Columns("*,Auto", 8, play, Ui.Column(2, info, new DownloadButton(episode, isCompact: true)).Align(vertical: VerticalAlignment.Center)),
        };
        TextElement.SetForeground(box, Colors.Surface.Text.Brush());
        return new ThemedFrame(box);
    }
}

/// <summary>Kleiner Knopf auf einem Vorschaubild.</summary>
internal sealed class PlayBadge : View
{
    protected override Control Build() => new Border
    {
        Width = 36, Height = 36, CornerRadius = new CornerRadius(18), Background = Colors.Accent.Brush,
        Child = Ui.Icon(Symbols.Play, 20, Colors.Accent.Text.Brush()).Center(),
    }.Center();
}

/// <summary>Waagerechte Reihe mit den Schauspielern eines Titels.</summary>
internal sealed class CastRow : View
{
    private readonly (JellyfinClient Client, IReadOnlyList<JellyfinPerson> People, string? Title) _row;

    /// <param name="title">null: Überschrift des Stils, zum Beispiel „Besetzung".</param>
    public CastRow(JellyfinClient client, IReadOnlyList<JellyfinPerson> people, string? title = null) => _row = (client, people, title);

    protected override Control Build() => Ui.Column(4,
        new SectionTitle(_row.Title ?? Theme.Spec.Words.Cast).Margin(Metrics.Edge, 0, Metrics.Edge, 0),
        new ScrollRow(_row.People.Select(person => new PersonCard(_row.Client, person)), Metrics.Spacing, arrowOffset: 36));
}

internal sealed class PersonCard(JellyfinClient client, JellyfinPerson person) : View
{
    protected override Control Build()
    {
        var url = client.ImageUrl(person, 240);
        var line = (Theme.Spec.Frame == FrameKind.Comic ? Theme.Outline : Colors.Accent.Color).Brush();
        var portrait = new Border
        {
            Width = Metrics.PersonWidth, Height = Metrics.PersonWidth, CornerRadius = new CornerRadius(Metrics.PersonWidth / 2), ClipToBounds = true,
            BorderBrush = line, BorderThickness = new Thickness(Theme.HasThickOutlines ? 3 : 1.5), Background = Colors.Surface.Brush,
            Child = url is null ? Ui.Icon(Symbols.Person, 48, Colors.Accent.Brush).Center() : new RemoteImage(url, 240, showsFigure: false),
        }.Align(HorizontalAlignment.Center);
        TextBlock Line(string? text, double size, FontWeight weight, double opacity)
        {
            var block = Ui.Text(text, size, weight, opacity, lines: 2);
            block.TextAlignment = TextAlignment.Center;
            return block;
        }
        return new SquishButton(Ui.Column(5, portrait, Line(person.Name, 13, FontWeight.ExtraBold, 1),
            string.IsNullOrEmpty(person.Role) ? null : Line(person.Role, 12, FontWeight.SemiBold, 0.75)).Sized(Metrics.PersonWidth + 24),
            () => Shell.Of(this)?.Push(new PersonPage(client, person))) { VerticalAlignment = VerticalAlignment.Top }
            .Named(string.Join(", ", new[] { person.Name, person.Role }.OfType<string>()), showsTip: false);
    }
}
