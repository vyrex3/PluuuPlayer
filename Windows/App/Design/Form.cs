using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Layout;
using Avalonia.Media;

namespace PluuuPlayer.Design;

/// <summary>Farben für die fertigen Bedienelemente von Avalonia: Textfelder, Auswahllisten, Schalter und Regler.</summary>
public static class ControlColors
{
    public static void Apply(IResourceDictionary resources, AppTheme theme)
    {
        var (surface, accent) = (theme.Colors.Surface, theme.Colors.Accent);
        var text = surface.Text;
        void Set(string name, IBrush brush, params string[] states)
        {
            resources[name] = brush;
            foreach (var state in states) resources[name + state] = brush;
        }
        string[] hover = ["PointerOver", "Pressed", "Focused", "Disabled"];

        resources["SystemAccentColor"] = accent.Color;
        Set("TextControlBackground", text.Brush(0.08), hover);
        Set("TextControlForeground", text.Brush(), hover);
        Set("TextControlBorderBrush", text.Brush(0.25), "PointerOver", "Disabled");
        Set("TextControlBorderBrushFocused", accent.Brush);
        // Die Standardfarbe für Hinweise ist auf farbigen Flächen kaum lesbar.
        Set("TextControlPlaceholderForeground", text.Brush(), hover);
        Set("TextControlSelectionHighlightColor", accent.Color.Brush(0.6));
        Set("ComboBoxBackground", text.Brush(0.08), "PointerOver", "Pressed", "Disabled");
        Set("ComboBoxForeground", text.Brush(), "PointerOver", "Pressed", "Focused");
        Set("ComboBoxDropDownGlyphForeground", text.Brush(0.8));
        Set("ComboBoxBorderBrush", text.Brush(0.25), "Disabled");
        Set("ComboBoxBorderBrushPointerOver", accent.Brush);
        Set("ComboBoxDropDownBackground", surface.Brush);
        Set("ComboBoxDropDownBorderBrush", text.Brush(0.25));
        Set("ComboBoxItemForeground", text.Brush(), "PointerOver", "Pressed");
        Set("ComboBoxItemForegroundSelected", accent.Text.Brush(), "PointerOver", "Pressed");
        Set("ComboBoxItemBackgroundPointerOver", text.Brush(0.12));
        Set("ComboBoxItemBackgroundSelected", accent.Brush, "PointerOver", "Pressed");
        Set("ToggleSwitchFillOn", accent.Brush, "PointerOver", "Pressed");
        Set("ToggleSwitchStrokeOn", accent.Brush, "PointerOver", "Pressed");
        Set("ToggleSwitchKnobFillOn", accent.Text.Brush(), "PointerOver", "Pressed");
        Set("ToggleSwitchStrokeOff", text.Brush(0.6), "PointerOver", "Pressed");
        Set("ToggleSwitchKnobFillOff", text.Brush(0.75), "PointerOver", "Pressed");
        Set("ToggleSwitchContentForeground", text.Brush(), "Disabled");
        Set("SliderTrackValueFill", accent.Brush, "PointerOver", "Pressed");
        Set("SliderTrackFill", text.Brush(0.25), "PointerOver", "Pressed");
        Set("SliderThumbBackground", accent.Brush, "PointerOver", "Pressed");
        Set("MenuFlyoutPresenterBackground", surface.Brush);
        Set("MenuFlyoutPresenterBorderBrush", text.Brush(0.25));
        Set("MenuFlyoutItemForeground", text.Brush(), "PointerOver", "Pressed");
        Set("MenuFlyoutItemBackgroundPointerOver", text.Brush(0.12));
        Set("MenuFlyoutItemBackgroundPressed", text.Brush(0.2));
        Set("FlyoutPresenterBackground", surface.Brush);
        Set("ToolTipBackground", surface.Brush);
        Set("ToolTipForeground", text.Brush());
        Set("ToolTipBorderBrush", text.Brush(0.25));
        Set("ScrollBarPanningThumbBackground", theme.Colors.Background.Text.Brush(0.4));
        Set("ScrollBarThumbFill", theme.Colors.Background.Text.Brush(0.45), "PointerOver");
        Set("ScrollBarThumbFillPressed", accent.Brush);
        Set("ScrollBarTrackFill", Brushes.Transparent, "PointerOver");
        Set("ScrollBarBackground", Brushes.Transparent, "PointerOver");
        Set("ScrollBarTrackStroke", Brushes.Transparent, "PointerOver");
    }
}

/// <summary>Bausteine für Seiten mit Einstellungen, aufgebaut wie die Listen auf dem iPhone.</summary>
public static class Form
{
    /// <summary>Seite, deren Inhalt nicht breiter wird, als sich gut lesen lässt.</summary>
    public static Control Page(params IEnumerable<Control?> sections) => Ui.Column(26, sections).Margin(28, 8, 28, 40).Within(816);

    public static Control Section(string? title, string? note, params IEnumerable<Control?> rows) => new SectionBox(title, note, rows.OfType<Control>().ToList());

    private sealed class SectionBox(string? title, string? note, List<Control> rows) : View
    {
        protected override Control Build()
        {
            var list = new StackPanel();
            foreach (var row in rows)
            {
                (row.Parent as Border)?.Child = null;
                if (list.Children.Count > 0) list.Children.Add(new Border { Height = 1, Background = Colors.Surface.Text.Brush(0.12), Margin = new Thickness(16, 0, 0, 0) });
                list.Children.Add(new Border { Child = row, Padding = new Thickness(16, 6), MinHeight = 48 });
            }
            var box = new Border { Child = list, Background = Colors.Surface.Brush, CornerRadius = new CornerRadius(14), ClipToBounds = true };
            TextElement.SetForeground(box, Colors.Surface.Text.Brush());
            return Ui.Column(8,
                title is null ? null : Ui.Text(title, 14, FontWeight.SemiBold, 0.8).Margin(16, 0, 16, 0), box,
                note is null ? null : Ui.Text(note, 13, opacity: 0.75).Margin(16, 0, 16, 0));
        }
    }

    public static Control Row(string label, Control control) =>
        Ui.Columns("*,Auto", 16, Ui.Text(label), control.Align(HorizontalAlignment.Right, VerticalAlignment.Center));

    public static Control Value(string label, string? value) => Row(label, new SelectableTextBlock { Text = value, Opacity = 0.75, FontSize = 15 });

    public static Control Toggle(string label, bool value, Action<bool> changed)
    {
        var toggle = new ToggleSwitch { IsChecked = value, OnContent = null, OffContent = null, MinWidth = 0 }.Named(label, showsTip: false);
        toggle.IsCheckedChanged += (_, _) => changed(toggle.IsChecked == true);
        return Row(label, toggle);
    }

    public static Control Picker<T>(string label, IReadOnlyList<T> choices, T value, Func<T, string> title, Action<T> changed)
    {
        var box = new ComboBox { ItemsSource = choices.Select(title).ToList(), SelectedIndex = choices.ToList().IndexOf(value), MinWidth = 220 }.Named(label, showsTip: false);
        box.SelectionChanged += (_, _) => { if (box.SelectedIndex >= 0) changed(choices[box.SelectedIndex]); };
        return Row(label, box);
    }

    public static Control Picker<T>(string label, T value, Func<T, string> title, Action<T> changed) where T : struct, Enum =>
        Picker(label, Enum.GetValues<T>(), value, title, changed);

    public static Control Slider(string label, double value, double from, double to, Action<double> changed)
    {
        var slider = new Slider { Minimum = from, Maximum = to, Value = value, Width = 240, SmallChange = (to - from) / 20 }.Named(label, showsTip: false);
        slider.ValueChanged += (_, e) => changed(e.NewValue);
        return Row(label, slider);
    }

    public static Control Color(string label, Rgb value, Action<Rgb> changed)
    {
        var picker = new ColorView { Color = value.Color, IsAlphaEnabled = false, IsAlphaVisible = false }.Named(label, showsTip: false);
        var swatch = new Border { Width = 96, Height = 32, CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(2), Background = value.Brush, BorderBrush = Colors.Gray.Brush(0.6) };
        var button = new SquishButton(swatch).Named(label + " ändern");
        picker.ColorChanged += (_, e) =>
        {
            swatch.Background = Rgb.From(e.NewColor).Brush;
            changed(Rgb.From(e.NewColor));
        };
        var flyout = new Flyout { Content = picker, Placement = PlacementMode.LeftEdgeAlignedTop };
        View? page = null;
        flyout.Opened += (_, _) =>
        {
            for (var parent = button.Parent; parent is not null; parent = parent.Parent) page = parent as View ?? page;
            page?.SetValue(View.IsHeldProperty, true);
        };
        flyout.Closed += (_, _) => page?.SetValue(View.IsHeldProperty, false);
        button.Flyout = flyout;
        return Row(label, button);
    }

    /// <summary>Zeile, die zu einer weiteren Seite führt oder etwas auslöst.</summary>
    public static Control Link(string? symbol, string text, Action action, bool isDestructive = false, string? note = null, bool isChecked = false)
    {
        var color = isDestructive ? Avalonia.Media.Color.Parse("#FF5A5F").Brush() : null;
        var label = Ui.Text(text, 15, FontWeight.SemiBold);
        if (color is not null) label.Foreground = color;
        return new SquishButton(Ui.Columns("Auto,*,Auto", 12,
            symbol is null ? null : Ui.Icon(symbol, 20, color),
            Ui.Column(2, label, note is null ? null : Ui.Text(note, 12, FontWeight.SemiBold, 0.75)).Align(vertical: VerticalAlignment.Center),
            isChecked ? Ui.Icon(Symbols.CheckCircle, 20) : isDestructive ? null : Ui.Icon(Symbols.ChevronRight, 20)).Margin(0, 6, 0, 6), action, 1).Named(text, showsTip: false);
    }

    public static Control Message(string symbol, string text) =>
        Ui.Columns("Auto,*", 12, Ui.Icon(symbol), Ui.Text(text)).Margin(0, 6, 0, 6);
}
