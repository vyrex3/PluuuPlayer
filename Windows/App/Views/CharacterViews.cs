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
    private sealed class Grid(Action<AnimeCharacter> open) : TileGrid<AnimeCharacter>((character, _) => new CharacterCard(character, () => open(character)), character => character.Id)
    {
        protected override double Smallest => 360;
        protected override int FewestColumns => 1;
        protected override double Gap => 16;
        protected override double HeightFor(double width) => CharacterCard.PictureHeight + 24;
        protected override double SlotFor(double width) => HeightFor(width);
    }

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
        var grid = new Grid(character => MainWindow.Of(this)?.ShowSheet(new CharacterSheet(character, () => MainWindow.Of(this)?.CloseSheet())));
        grid.SetItems(_characters);
        return Ui.Column(16, new SectionTitle($"Charaktere · {_characters.Count}"), grid, Ui.Text("Quelle: AniList. Die deutschen Texte übersetzt MyMemory automatisch.", 12.5, FontWeight.SemiBold, 0.7));
    }
}

internal sealed class CharacterCard(AnimeCharacter character, Action open) : View
{
    public const double PictureHeight = 156;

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
        var picture = new Border { Width = 110, Height = PictureHeight, CornerRadius = new CornerRadius(10), ClipToBounds = true, Child = new RemoteImage(character.Image, 230) { LoadsAhead = true } };
        var text = character.Powers ?? character.About;
        var box = new Border
        {
            Background = Colors.Surface.Brush, Padding = new Thickness(12, 12, 14, 12),
            Child = Ui.Columns("Auto,*", 14, picture, Ui.Column(4,
                Ui.Text(character.Name, 17, FontWeight.Black, lines: 1),
                Ui.Text(character.IsMain ? "Hauptfigur" : "Nebenfigur", 12, FontWeight.Bold, 0.7, lines: 1),
                Ui.Text(text is null ? "Noch keine Beschreibung" : character.Powers is null ? "Kurz vorgestellt" : "Kräfte", 12.5, FontWeight.ExtraBold, 0.9, lines: 1).Margin(0, 4, 0, 0),
                text is null ? null : Ui.Text(AppModel.Shared.Characters.Text(text), 13, opacity: 0.9, lines: 5)).Align(vertical: VerticalAlignment.Top)),
        };
        TextElement.SetForeground(box, Colors.Surface.Text.Brush());
        return new SquishButton(new ThemedFrame(box), open, 1.01) { HorizontalContentAlignment = HorizontalAlignment.Stretch }.Named(character.Name, showsTip: false);
    }
}

/// <summary>Eine Figur groß, mit allem, was über sie bekannt ist.</summary>
internal sealed class CharacterSheet : View
{
    private readonly AnimeCharacter _character;
    private readonly Action _close;
    private static CharacterCenter Center => AppModel.Shared.Characters;

    public CharacterSheet(AnimeCharacter character, Action close)
    {
        (_character, _close) = (character, close);
        this.Center();
        MaxWidth = 780;
        Margin = new Thickness(24, MainWindow.TitleBar + 8, 24, 24);
    }

    protected override async void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        Center.Translated += Refresh;
        await Center.Translate(_character.Powers, isAutomatic: false);
        await Center.Translate(_character.About, isAutomatic: false);
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        Center.Translated -= Refresh;
    }

    protected override Control Build()
    {
        Control? Part(string title, string? text) => text is null ? null : Ui.Column(4, Ui.Text(title, 16, FontWeight.Black), Ui.Text(Center.Text(text), 15));
        var picture = new Border { CornerRadius = new CornerRadius(14), ClipToBounds = true, VerticalAlignment = VerticalAlignment.Top, Child = new RemoteImage(_character.Image, 460) }.Sized(220, 320);
        var facts = _character.Facts.Select(fact => $"{fact.Label}: {fact.Value}").Append(_character.Voice is { } voice ? $"Stimme: {voice}" : null).OfType<string>();
        var side = Ui.Column(14,
            Ui.Column(2, Ui.Text(_character.Name, 28, FontWeight.Black, lines: 2), _character.NativeName is { Length: > 0 } native ? Ui.Text(native, 15, FontWeight.Bold, 0.75) : null),
            Ui.Flow(8, new Sticker(_character.IsMain ? "Hauptfigur" : "Nebenfigur")),
            Part("Kräfte", _character.Powers), Part("Über die Figur", _character.About),
            _character.Powers is null ? Ui.Text(_character.About is null ? "AniList hat zu dieser Figur noch keinen Text." : "Zu Kräften steht bei AniList nichts.", 13.5, FontWeight.SemiBold, 0.75) : null,
            Ui.Column(3, facts.Select(fact => Ui.Text(fact, 13.5, FontWeight.SemiBold, 0.85))));
        var close = new SquishButton(Ui.Icon(Symbols.Close, 24).Center().Margin(10, 10, 10, 10), _close).Named("Schließen").Align(HorizontalAlignment.Right, VerticalAlignment.Top);
        var isNarrow = (TopLevel.GetTopLevel(this)?.ClientSize.Width ?? 1000) < 700;
        Control content = isNarrow ? Ui.Column(18, picture.Align(HorizontalAlignment.Center), side) : Ui.Columns("Auto,*", 24, picture, side);
        var box = new Border
        {
            Background = Colors.Background.Brush, CornerRadius = new CornerRadius(20), ClipToBounds = true, BorderBrush = Theme.Outline.Brush(), BorderThickness = new Thickness(Theme.OutlineWidth),
            Child = Ui.Layers(Ui.Scroll(content.Margin(26, 26, 40, 28)), close.Margin(0, 6, 8, 0)),
        };
        TextElement.SetForeground(box, Colors.Background.Text.Brush());
        return box;
    }
}
