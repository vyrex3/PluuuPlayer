using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Layout;
using Avalonia.Media;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Views;

/// <summary>Reihen untereinander. Beim Auffrischen bleiben unveränderte Reihen stehen, damit nichts springt.</summary>
internal sealed class ShelfList(JellyfinClient client)
{
    private readonly Dictionary<string, (Shelf Shelf, ItemRow Row)> _rows = [];

    public IEnumerable<Control> Rows(IEnumerable<Shelf> shelves)
    {
        List<Control> result = [];
        foreach (var shelf in shelves)
        {
            if (!_rows.TryGetValue(shelf.Id, out var known) || !IsSame(known.Shelf, shelf))
                _rows[shelf.Id] = known = (shelf, new ItemRow(client, shelf.Title, shelf.Items, shelf.IsWide ? ImageShape.Landscape : ImageShape.Poster));
            result.Add(known.Row);
        }
        return result;
    }

    private static bool IsSame(Shelf left, Shelf right) => left.Kind == right.Kind && left.Name == right.Name
        && left.Items.Select(Key).SequenceEqual(right.Items.Select(Key));

    private static (string, double?, bool?) Key(JellyfinItem item) => (item.Id, item.UserData?.PlayedPercentage, item.UserData?.Played);
}

public sealed class HomePage(JellyfinClient client) : Page(client)
{
    private readonly ShelfList _shelves = new(client);
    private readonly StackPanel _list = new() { Spacing = 26, Margin = new Thickness(0, 6, 0, 40) };
    private readonly CategoryTiles _tiles = new();
    private ScrollViewer? _scroll;
    private List<Shelf>? _rows;
    private bool _isComplete;
    private string? _failure;
    private int? _version;

    public override string Title => "Start";
    private string CacheKey => Client.CacheKey("start");

    protected override void OnAttachedToVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnAttachedToVisualTree(e);
        App.LibraryChanged += Update;
        Update();
    }

    protected override void OnDetachedFromVisualTree(VisualTreeAttachmentEventArgs e)
    {
        base.OnDetachedFromVisualTree(e);
        App.LibraryChanged -= Update;
    }

    private void Update()
    {
        if (_version == App.LibraryVersion) return;
        _version = App.LibraryVersion;
        Load();
    }

    protected override Control Build()
    {
        // Die Reihen behalten ihren Platz, auch wenn sich das Design ändert.
        _scroll ??= Ui.Scroll(_list);
        (_scroll.Parent as Panel)?.Children.Remove(_scroll);
        Fill();
        return Ui.Layers(_scroll,
            _rows is null && _failure is not null ? new FailureView(_failure, Load) : _rows is null ? new BusyMascot()
            : _isComplete && _rows.Count == 0 ? new EmptyView("Auf dem Server gibt es noch keine Filme oder Serien.") : null);
    }

    private void Fill()
    {
        _list.Children.Clear();
        _list.Children.Add(_tiles);
        _list.Children.AddRange(_shelves.Rows(_rows ?? []));
        if (_rows is not null && !_isComplete) _list.Children.Add(new BusyRing());
    }

    private void Show(List<Shelf> rows, bool isComplete)
    {
        var needsBuild = _rows is null || _rows.Count == 0 || rows.Count == 0;
        (_rows, _isComplete) = (rows, isComplete);
        if (needsBuild) Refresh();
        else Fill();
    }

    private async void Load()
    {
        _failure = null;
        // Die Seite vom letzten Mal steht sofort da. Im Hintergrund holt die App den neuen Stand.
        if (_rows is null && await DiskCache.Load<List<Shelf>>(CacheKey) is { Count: > 0 } saved && _rows is null) Show(saved, true);
        try
        {
            var (resume, nextUp) = (Client.ResumeItems(), Client.NextUp());
            var libraries = (await Client.Libraries()).Where(library => library.IsVideoLibrary).ToList();
            var top = new[]
            {
                new Shelf("resume", ShelfKind.Resume, await resume, IsWide: true), new Shelf("nextUp", ShelfKind.NextUp, await nextUp, IsWide: true),
            }.Where(shelf => shelf.Items.Count > 0).ToList();

            // Beim ersten Öffnen erscheint jede Reihe, sobald sie da ist. Beim Auffrischen bleibt die alte Seite stehen, bis alles geladen ist.
            var isFirst = _rows is null;
            if (isFirst) Show(top, false);
            var loaded = new Shelf?[libraries.Count];
            List<Shelf> Current() => [.. top, .. loaded.OfType<Shelf>()];
            await Task.WhenAll(libraries.Select(async (library, index) =>
            {
                if (await Row(library) is not { Items.Count: > 0 } row) return;
                loaded[index] = row;
                if (isFirst) Show(Current(), false);
            }));
            Show(Current(), true);
            DiskCache.Save(CacheKey, Current());
        }
        catch (Exception error)
        {
            if (_rows is not null) return;
            _failure = Formats.ErrorText(error);
            Refresh();
        }
    }

    /// <summary>Mediatheken aus Plugins kennen oft kein „Neu hinzugefügt". Dann zeigt die Reihe ihre ersten Titel.</summary>
    private async Task<Shelf?> Row(JellyfinItem library)
    {
        try
        {
            if (await Client.Latest(library.Id) is { Count: > 0 } latest) return new Shelf(library.Id, ShelfKind.Latest, latest, library.Title);
        }
        catch (JellyfinException) { }
        try { return new Shelf(library.Id, ShelfKind.Named, (await Client.Titles(library, limit: 20)).Items, library.Title); }
        catch (JellyfinException) { return null; }
    }
}

/// <summary>Die vier Kategorien als große Knöpfe auf der Startseite.</summary>
internal sealed class CategoryTiles : View
{
    protected override Control Build()
    {
        var grid = new Avalonia.Controls.Primitives.UniformGrid { Rows = 1, ColumnSpacing = 14 };
        foreach (var category in Categories.All)
        {
            var box = new Border
            {
                Background = Colors.Surface.Brush, Height = 84,
                Child = Ui.Column(6, Ui.Icon(category.Symbol(), 30, Colors.Accent.Brush), Ui.Text(category.Title(), 14, FontWeight.ExtraBold, lines: 1).Align(HorizontalAlignment.Center)).Center(),
            };
            TextElement.SetForeground(box, Colors.Surface.Text.Brush());
            grid.Children.Add(new SquishButton(new ThemedFrame(box), () => Shell.Of(this)?.Open(category), lifts: true).Named(category.Title(), showsTip: false).Entering(grid.Children.Count));
        }
        return grid.Margin(Metrics.Edge, 4, Metrics.Edge, 4);
    }
}
