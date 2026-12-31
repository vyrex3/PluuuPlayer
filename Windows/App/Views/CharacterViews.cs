using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Layout;
using Avalonia.Media;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Trackers;

namespace PluuuPlayer.Views;

/// <summary>
/// Folgen und Charaktere einer Serie, oben wechselt man dazwischen. Beide bleiben dabei an ihrem Platz und werden nur aus- und eingeblendet. Nähme man sie heraus,
/// fände ein Vorleseprogramm die Seite danach nicht mehr.
/// </summary>
internal sealed class AnimeSections : StackPanel
{
    private readonly Control _episodes;
    private readonly JellyfinItem _item;
    private readonly Tabs _tabs;
    private CharacterSection? _characters;

    public AnimeSections(Control episodes, JellyfinItem item)
    {
        (_episodes, _item) = (episodes, item);
        Spacing = 20;
        (episodes.Parent as Panel)?.Children.Remove(episodes);
        _tabs = new Tabs(Show);
        Children.AddRange([_tabs, episodes]);
    }

    private void Show(bool showsCharacters)
    {
        if (showsCharacters && _characters is null) Children.Add(_characters = new CharacterSection(_item));
        _episodes.IsVisible = !showsCharacters;
        if (_characters is not null) _characters.IsVisible = showsCharacters;
    }

    private sealed class Tabs(Action<bool> choose) : View
    {
        private bool _showsCharacters;

        protected override Control Build() => Ui.Flow(12, new ThemedButton("Folgen", !_showsCharacters, () => Choose(false), Symbols.Television),
            new ThemedButton("Charaktere", _showsCharacters, () => Choose(true), Symbols.Sparkles));

        private void Choose(bool showsCharacters)
        {
            if (_showsCharacters == showsCharacters) return;
            _showsCharacters = showsCharacters;
            choose(showsCharacters);
            Refresh();
        }
    }
}

/// <summary>Die Figuren eines Anime mit Bild, Namen und dem, was sie können.</summary>
internal sealed class CharacterSection(JellyfinItem item) : View
{
    private static CharacterCenter Center => AppModel.Shared.Characters;
    private List<AnimeCharacter>? _characters;
    private string? _failure;
    private bool _isLoading;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        if (_characters is null) Load();
    }

    private async void Load()
    {
        if (_isLoading) return;
        (_isLoading, _failure) = (true, null);
        try { _characters = await Center.Load(item); }
        catch (Exception error) when (error is TrackerException or HttpRequestException or OperationCanceledException) { _failure = Formats.TrackerError(error); }
        _isLoading = false;
        Refresh();
        // Die Hauptfiguren gleich auf Deutsch, alle anderen erst, wenn man sie öffnet.
        foreach (var character in (_characters ?? []).Where(character => character.IsMain).Take(8)) await Center.Translate(character.Powers ?? character.About, isAutomatic: true);
    }

    protected override Control Build()
    {
        if (_failure is not null) return new FailureView(_failure, Load);
        if (_characters is null) return new BusyRing().Margin(0, 30, 0, 30);
        if (_characters.Count == 0) return new MascotMessage("Keine Charaktere gefunden", "AniList kennt diesen Anime nicht unter diesem Namen.");
        var grid = new CharacterGrid(character => CharacterSheet.Show(this, character));
        grid.SetItems(_characters);
        return Ui.Column(16, new SectionTitle($"Charaktere · {_characters.Count}"), grid, Ui.Text("Quelle: AniList. Die deutschen Texte übersetzt MyMemory automatisch.", 12.5, FontWeight.SemiBold, 0.7));
    }
}

internal sealed class CharacterCard(AnimeCharacter character, Action open) : View
{
    public const double PictureHeight = 84;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        AppModel.Shared.Characters.Translated += Refresh;
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        AppModel.Shared.Characters.Translated -= Refresh;
    }

    protected override Control Build()
    {
        var picture = new Border { Width = 60, Height = PictureHeight, CornerRadius = new CornerRadius(8), ClipToBounds = true, Child = new RemoteImage(character.Image, 160) { LoadsAhead = true } };
        var text = character.Powers ?? character.About;
        var box = new Border
        {
            Background = Colors.Surface.Brush, Padding = new Thickness(8, 8, 10, 8),
            Child = Ui.Columns("Auto,*", 10, picture, Ui.Column(1,
                Ui.Text(character.Name, 14.5, FontWeight.Black, lines: 1),
                Ui.Text($"{(character.IsMain ? "Hauptfigur" : "Nebenfigur")} · {(text is null ? "noch keine Beschreibung" : character.Powers is null ? "kurz vorgestellt" : "Kräfte")}", 11.5, FontWeight.Bold, 0.7, lines: 1),
                text is null ? null : Ui.Text(AppModel.Shared.Characters.Text(text), 12, opacity: 0.9, lines: 3).Margin(0, 2, 0, 0)).Align(vertical: VerticalAlignment.Top)),
        };
        TextElement.SetForeground(box, Colors.Surface.Text.Brush());
        return new SquishButton(new ThemedFrame(box), open, 1.01) { HorizontalContentAlignment = HorizontalAlignment.Stretch }.Named(character.Name, showsTip: false);
    }
}

internal sealed class CharacterGrid(Action<AnimeCharacter> open) : TileGrid<AnimeCharacter>((character, _) => new CharacterCard(character, () => open(character)), character => character.Id)
{
    protected override double Smallest => 250;
    protected override int FewestColumns => 1;
    protected override double Gap => 12;
    protected override double HeightFor(double width) => CharacterCard.PictureHeight + 16;
    protected override double SlotFor(double width) => HeightFor(width);
}

/// <summary>Die Figuren in der Fernbedienung: erst die wichtigsten, auf Wunsch alle.</summary>
internal sealed class CharacterList(List<AnimeCharacter> characters) : View
{
    private const int First = 6;
    private bool _showsAll = characters.Count <= First + 1;

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        Translate();
    }

    private async void Translate()
    {
        foreach (var character in characters.Where(character => character.IsMain).Take(First)) await AppModel.Shared.Characters.Translate(character.Powers ?? character.About, isAutomatic: true);
    }

    protected override Control Build()
    {
        var grid = new CharacterGrid(character => CharacterSheet.Show(this, character));
        grid.SetItems(_showsAll ? characters : characters.Take(First).ToList());
        return Ui.Column(14, new SectionTitle($"Charaktere · {characters.Count}"), grid, _showsAll ? null : new ThemedButton($"Alle {characters.Count} Charaktere zeigen", false, () =>
        {
            _showsAll = true;
            Refresh();
        }, Symbols.ChevronDown).Align(HorizontalAlignment.Left));
    }
}

/// <summary>Alles über eine Figur, aufgebaut wie bei AniList: Bild, Namen, Beliebtheit, Text und Stimmen. Was etwas verrät, bleibt verdeckt, bis man es antippt.</summary>
internal sealed class CharacterProfile(AnimeCharacter character, bool isNarrow) : View
{
    /// <summary>So viel Text übersetzt die App beim Öffnen. Der Rest bleibt Englisch, das Kontingent am Tag ist klein.</summary>
    private const int MostLetters = 1200;

    private static CharacterCenter Center => AppModel.Shared.Characters;
    private readonly HashSet<StoryPart> _revealed = [];

    protected override async void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        Center.Translated += Refresh;
        await Center.Translate(character.Powers, isAutomatic: false);
        if (character.Story.Count == 0) await Center.Translate(character.About, isAutomatic: false);
        var letters = 0;
        foreach (var part in character.Story.Where(part => !part.IsSpoiler).ToList())
            if ((letters += part.Text.Length) <= MostLetters) await Center.Translate(part.Text, isAutomatic: false);
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        Center.Translated -= Refresh;
    }

    private async void Reveal(StoryPart part)
    {
        _revealed.Add(part);
        Refresh();
        await Center.Translate(part.Text, isAutomatic: false);
    }

    private Control Told(StoryPart part)
    {
        if (!part.IsSpoiler) return Ui.Text(Center.Text(part.Text), 13.5);
        var isOpen = _revealed.Contains(part);
        var box = new Border
        {
            CornerRadius = new CornerRadius(10), Padding = new Thickness(12, 9), Background = Colors.Surface.Brush,
            Child = isOpen ? Ui.Text(Center.Text(part.Text), 13.5) : Ui.Text("Spoiler · zum Lesen anklicken", 13, FontWeight.ExtraBold),
        };
        TextElement.SetForeground(box, Colors.Surface.Text.Brush());
        return isOpen ? box : new SquishButton(box, () => Reveal(part), 1) { HorizontalContentAlignment = HorizontalAlignment.Stretch }.Named("Spoiler zeigen", showsTip: false);
    }

    private static Control Speaker(CharacterVoice voice)
    {
        var name = Ui.Text(voice.Name, 12.5, FontWeight.ExtraBold, lines: 2);
        name.TextAlignment = TextAlignment.Center;
        return Ui.Column(4, new Border { Width = 74, Height = 104, CornerRadius = new CornerRadius(9), ClipToBounds = true, Child = new RemoteImage(voice.Image, 200) }.Align(HorizontalAlignment.Center),
            name, Ui.Text(voice.Language, 11.5, FontWeight.SemiBold, 0.75).Align(HorizontalAlignment.Center)).Sized(98);
    }

    protected override Control Build()
    {
        var picture = new Border { CornerRadius = new CornerRadius(12), ClipToBounds = true, Child = new RemoteImage(character.Image, 460) }.Sized(isNarrow ? 128 : 170, isNarrow ? 183 : 243).Align(HorizontalAlignment.Left, VerticalAlignment.Top);
        var facts = character.Facts.Select(fact => $"{fact.Label}: {fact.Value}").Append(character.Voices.Count == 0 && character.Voice is { } voice ? $"Stimme: {voice}" : null).OfType<string>();
        var head = Ui.Column(8,
            Ui.Column(2, Ui.Text(character.Name, isNarrow ? 19 : 23, FontWeight.Black, lines: 3), character.NativeName is { Length: > 0 } native ? Ui.Text(native, 15, FontWeight.Bold, 0.75) : null),
            Ui.Flow(8, new Sticker(character.IsMain ? "Hauptfigur" : "Nebenfigur")),
            character.Favourites is > 0 and var fans ? Ui.Column(0, Ui.Text("Lieblingsfigur von", 12, FontWeight.Bold, 0.7), Ui.Text($"{fans.ToString("N0", System.Globalization.CultureInfo.GetCultureInfo("de-DE"))} Mitgliedern", 17, FontWeight.Black)) : null,
            Ui.Column(3, facts.Select(fact => Ui.Text(fact, 13, FontWeight.SemiBold, 0.85))));
        List<Control> about = character.Story.Count > 0 ? [.. character.Story.Select(Told)] : character.About is { } text ? [Ui.Text(Center.Text(text), 13.5)] : [];
        return Ui.Column(18, Ui.Columns("Auto,*", isNarrow ? 16 : 24, picture, head),
            character.Powers is null ? null : Ui.Column(4, Ui.Text("Kräfte", 15, FontWeight.Black), Ui.Text(Center.Text(character.Powers), 13.5)),
            about.Count == 0 ? null : Ui.Column(9, [Ui.Text("Über die Figur", 15, FontWeight.Black), .. about]),
            character.Powers is null ? Ui.Text(about.Count == 0 ? "AniList hat zu dieser Figur noch keinen Text." : "Zu Kräften steht bei AniList nichts.", 13, FontWeight.SemiBold, 0.75) : null,
            character.Voices.Count == 0 ? null : Ui.Column(8, Ui.Text("Stimmen", 15, FontWeight.Black), Ui.Flow(10, character.Voices.Take(8).Select(Speaker))),
            Ui.Text("Quelle: AniList. Übersetzt von MyMemory.", 12, FontWeight.SemiBold, 0.7));
    }
}

/// <summary>Eine Figur groß im eigenen Fenster.</summary>
internal sealed class CharacterSheet : View
{
    private readonly AnimeCharacter _character;
    private readonly Action _close;

    public static void Show(Control from, AnimeCharacter character) => MainWindow.Of(from)?.ShowSheet(new CharacterSheet(character, () => MainWindow.Of(from)?.CloseSheet()));

    public CharacterSheet(AnimeCharacter character, Action close)
    {
        (_character, _close) = (character, close);
        this.Center();
        MaxWidth = 720;
        Margin = new Thickness(24, MainWindow.TitleBar + 8, 24, 24);
    }

    protected override Control Build()
    {
        var close = new SquishButton(Ui.Icon(Symbols.Close, 24).Center().Margin(10, 10, 10, 10), _close).Named("Schließen").Align(HorizontalAlignment.Right, VerticalAlignment.Top);
        var isNarrow = (TopLevel.GetTopLevel(this)?.ClientSize.Width ?? 1000) < 700;
        var box = new Border
        {
            Background = Colors.Background.Brush, CornerRadius = new CornerRadius(20), ClipToBounds = true, BorderBrush = Theme.Outline.Brush(), BorderThickness = new Thickness(Theme.OutlineWidth),
            Child = Ui.Layers(Ui.Scroll(new CharacterProfile(_character, isNarrow).Margin(26, 26, 40, 28)), close.Margin(0, 6, 8, 0)),
        };
        TextElement.SetForeground(box, Colors.Background.Text.Brush());
        return box;
    }
}
