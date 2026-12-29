using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Layout;
using Avalonia.Media;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Views;

/// <summary>Hier zieht man die Figur an, färbt sie um und legt fest, wie sie sich verhält. Alles wirkt sofort.</summary>
public sealed class FigurePage(JellyfinClient client) : Page(client)
{
    private readonly Mascot _figure = new();
    private readonly ScrollViewer _scroll = Ui.Scroll(new Panel());
    private Control? _layout;

    public override string Title => "Deine Figur";

    private static MascotLook Now { get => App.Mascot; set => App.Mascot = value; }

    /// <summary>Für Änderungen, nach denen auch die Kacheln anders aussehen.</summary>
    private void Change(MascotLook look, Reaction reaction = Reaction.Nod)
    {
        Now = look;
        Refresh();
        _figure.React(reaction);
    }

    protected override Control Build()
    {
        _layout ??= Layout();
        _scroll.Content = Sections();
        return _layout;
    }

    /// <summary>Die Figur bleibt beim Scrollen oben stehen.</summary>
    private Grid Layout()
    {
        Control Button(string title, Reaction reaction) => new ThemedButton(title, false, () => _figure.React(reaction));
        var stage = new ThemedPanel(Ui.Columns("Auto,*", 28, _figure.Sized(170, 170).Margin(18, 14, 0, 6),
            Ui.Column(14,
                new ThemedButton("Überrasch mich!", true, () => Change(Now.Shuffled(Random.Shared), Reaction.Party), Symbols.Wand),
                Ui.Flow(10, Button("Hüpfen", Reaction.Hop), Button("Drehen", Reaction.Spin), Button("Herzen", Reaction.Love), Button("Party", Reaction.Party))).Align(vertical: VerticalAlignment.Center)));
        var layout = new Grid { RowDefinitions = new RowDefinitions("Auto,*") };
        Grid.SetRow(_scroll, 1);
        layout.Children.Add(Ui.Layers(stage).Margin(28, 4, 28, 14).Within(816));
        layout.Children.Add(_scroll);
        return layout;
    }

    private Control Sections()
    {
        var look = Now;
        List<Control?> colors = [Form.Toggle("Eigene Farben", look.UsesOwnColors, value => Change(Now with { UsesOwnColors = value }))];
        if (look.UsesOwnColors)
        {
            colors.Add(Form.Color("Körper", look.Body, value => Now = Now with { Body = value }));
            colors.Add(Form.Color("Blatt", look.Leaf, value => Now = Now with { Leaf = value }));
            colors.Add(Form.Color("Schnabel", look.Beak, value => Now = Now with { Beak = value }));
        }
        var name = new TextBox { Text = look.Name, Width = 220, MaxLength = 16 }.Named("Name der Figur", showsTip: false);
        name.TextChanged += (_, _) => Now = Now with { Name = string.IsNullOrWhiteSpace(name.Text) ? "Pluuu" : name.Text.Trim() };

        return Form.Page(
            Form.Section(null, null, Form.Row("Name", name)),
            Form.Section("Kostüm", "„Passend zum Stil“ zieht die Figur um, sobald du der App einen anderen Stil gibst.",
                Tiles("Passend zum Stil", look.Costume, style => StyleSpec.For(style).Title, (known, style) => known with { Costume = style })),
            Form.Section("Kopf", null, Tiles("Vom Kostüm", look.Head, head => head.Title(), (known, head) => known with { Head = head })),
            Form.Section("Brille", null, Tiles("Vom Kostüm", look.Glasses, glasses => glasses.Title(), (known, glasses) => known with { Glasses = glasses })),
            Form.Section("Dazu", null, Tiles("Vom Kostüm", look.Extra, extra => extra.Title(), (known, extra) => known with { Extra = extra })),
            Form.Section("Augen", null, Tiles("Vom Kostüm", look.Eyes, eyes => eyes.Title(), (known, eyes) => known with { Eyes = eyes })),
            Form.Section("Muster", null, Tiles("Vom Kostüm", look.Skin, skin => skin.Title(), (known, skin) => known with { Skin = skin })),
            Form.Section("Farben", null, colors),
            Form.Section("Verhalten", "Passiert lange nichts, schläft die Figur ein. Bewegst du die Maus, wacht sie wieder auf.",
                Form.Picker("Bewegung", look.Temper, temper => temper.Title(), value => Now = Now with { Temper = value }),
                Form.Picker("Tempo", look.Speed, level => level.SpeedTitle(), value => Now = Now with { Speed = value }),
                Form.Picker("Größe in der Leiste", look.Size, level => level.SizeTitle(), value => Now = Now with { Size = value }),
                Form.Toggle("Schaut der Maus nach", look.FollowsMouse, value => Now = Now with { FollowsMouse = value }),
                Form.Toggle("Sprechblasen", look.Talks, value => Now = Now with { Talks = value })),
            Form.Section(null, null, Form.Link(Symbols.Retry, "Alles zurücksetzen", () => Change(new MascotLook(), Reaction.Spin), isDestructive: true)));
    }

    /// <summary>Auswahl als Reihe kleiner Figuren. Jede zeigt, wie die eigene damit aussähe.</summary>
    private ScrollRow Tiles<T>(string automatic, T? selected, Func<T, string> title, Func<MascotLook, T?, MascotLook> change) where T : struct, Enum
    {
        // Die dunklen Stile haben kein eigenes Kostüm.
        var choices = Enum.GetValues<T>().Where(value => (object)value is not (AppStyle.Dark or AppStyle.UltraDark)).Select(value => (T?)value).Prepend(null);
        return new ScrollRow(choices.Select(choice =>
        {
            var isSelected = EqualityComparer<T?>.Default.Equals(choice, selected);
            var name = choice is { } value ? title(value) : automatic;
            var box = new Border
            {
                Width = 104, Height = 92, Background = Colors.Background.Brush,
                Child = new Mascot(change(Now, choice), isAlive: false).Sized(72, 72).Center(),
            };
            return (Control)new SquishButton(Ui.Column(8, new ThemedFrame(box, 12).Align(HorizontalAlignment.Center),
                Ui.Label(isSelected ? Symbols.CheckCircle : Symbols.Circle, name, 12.5).Align(HorizontalAlignment.Center)), () => Change(change(Now, choice)), lifts: true)
                .Named(name, showsTip: false);
        }), 14, 4, 20);
    }
}
