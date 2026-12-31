using System.Text.Json.Serialization;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Core;

/// <summary>Bereiche, nach denen die App alle Mediatheken sortiert.</summary>
public enum Category { Movies, Series, Anime, Live, Favorites }

public static class Categories
{
    public static readonly Category[] All = Enum.GetValues<Category>();

    public static string Title(this Category category) => category switch
    {
        Category.Movies => "Filme", Category.Series => "Serien", Category.Anime => "Anime", Category.Favorites => "Favoriten", _ => "Live-TV",
    };

    public static string Symbol(this Category category) => category switch
    {
        Category.Movies => Symbols.Film, Category.Series => Symbols.Television, Category.Anime => Symbols.SparklesTv, Category.Favorites => Symbols.Heart, _ => Symbols.Broadcast,
    };

    public static string[] Types(this Category category) => category switch
    {
        Category.Movies => ["Movie"], Category.Series => ["Series"], Category.Anime => ["Series", "Movie"], _ => [],
    };

    /// <summary>Ob ein Suchtreffer in diesen Bereich gehört.</summary>
    /// <param name="anime">Kennungen der Titel, die Anime sind. An einer Folge selbst steht das nicht.</param>
    public static bool Includes(this Category category, JellyfinItem item, IReadOnlySet<string> anime)
    {
        var isAnime = item.IsAnime || anime.Contains(item.Id) || item.SeriesId is { } series && anime.Contains(series);
        return category switch
        {
            Category.Movies => item.Kind == ItemKind.Movie && !isAnime,
            Category.Series => item.Kind is ItemKind.Series or ItemKind.Season or ItemKind.Episode && !isAnime,
            Category.Anime => isAnime && item.Kind != ItemKind.Collection,
            _ => false,
        };
    }
}

public static class ItemStates
{
    /// <summary>Dieselben Titel mit frischem Stand, damit Häkchen und Balken nach dem Anschauen stimmen.</summary>
    public static async Task<List<JellyfinItem>> WithFreshStates(this JellyfinClient client, List<JellyfinItem> items)
    {
        if (items.Count == 0) return items;
        try
        {
            var states = await client.States(items.Select(item => item.Id));
            return [.. items.Select(item => states.TryGetValue(item.Id, out var state) ? item with { UserData = state } : item)];
        }
        catch (JellyfinException) { return items; }
    }
}

public enum ShelfKind { Resume, NextUp, Latest, Named }

/// <summary>Eine Reihe auf der Startseite oder in einer Kategorie.</summary>
public sealed record Shelf(string Id, ShelfKind Kind, List<JellyfinItem> Items, string Name = "", bool IsWide = false)
{
    public string Title(StyleWords words) => Kind switch
    {
        ShelfKind.Resume => words.Resume,
        ShelfKind.NextUp => words.NextUp,
        ShelfKind.Latest => string.Format(words.Latest, Name),
        _ => Name,
    };
}

/// <summary>Sortierung und Filter einer Liste.</summary>
public sealed record ListChoice(TitleSort Sort = TitleSort.Name, bool IsReversed = false, string? Genre = null)
{
    public TitleFilter Filter { get; init; } = new();
    public bool IsFiltered => Filter.IsActive || Genre is not null;
}

/// <summary>Inhalt einer Kategorie. Bleibt im Speicher, damit der Wechsel zwischen Kategorien sofort geht.</summary>
public sealed class CategoryModel(Category category, JellyfinClient client)
{
    public Category Category { get; } = category;
    public List<Shelf> Shelves { get; private set; } = [];
    public List<string> Genres { get; private set; } = [];
    public List<JellyfinItem> Items { get; private set; } = [];
    public string? Failure { get; private set; }
    public bool IsFinished { get; private set; }
    public ListChoice Choice { get; private set; } = new();
    public FilterChoices Choices { get; private set; } = FilterChoices.None;

    /// <summary>Reihen oder Genres sind neu.</summary>
    public event Action? HeadChanged;
    /// <summary>Titel im Raster sind dazugekommen oder weggefallen.</summary>
    public event Action? ItemsChanged;

    private TitlePager? _pager;
    private List<string>? _animeLibraries;
    private int _run;
    private bool _isLoading;
    private int? _loadedVersion;

    private string CacheKey => client.CacheKey($"kategorie-{Category}");

    /// <summary>Lädt beim ersten Mal alles und danach nur, wenn sich auf dem Server etwas geändert hat.</summary>
    public async Task Open(int version)
    {
        if (_loadedVersion == version) return;
        var isFirst = _loadedVersion is null;
        _loadedVersion = version;
        if (Items.Count == 0) LoadMore();
        else RefreshStates();
        if (isFirst && await DiskCache.Load<List<Shelf>>(CacheKey) is { } saved && Shelves.Count == 0)
        {
            Shelves = saved;
            HeadChanged?.Invoke();
        }
        var genres = client.Genres(Category.Types());
        var choices = client.FilterChoices(null, Category.Types());
        await LoadShelves();
        Choices = await choices;
        try { Genres = (await genres).Where(genre => !genre.Contains("anime", StringComparison.OrdinalIgnoreCase)).ToList(); }
        catch (Exception) { }
        HeadChanged?.Invoke();
    }

    private async void RefreshStates()
    {
        var before = Items;
        var fresh = await client.WithFreshStates(before);
        // Inzwischen dazugekommene Titel kommen ohnehin frisch vom Server.
        if (!Items.Take(before.Count).SequenceEqual(before)) return;
        Items = [.. fresh, .. Items.Skip(before.Count)];
        ItemsChanged?.Invoke();
    }

    /// <summary>Ob ein Titel in dieser Kategorie steht, soweit sie schon geladen ist.</summary>
    public bool Knows(string id) => Items.Any(item => item.Id == id) || Shelves.Any(shelf => shelf.Items.Any(item => item.Id == id));

    public void Show(ListChoice choice)
    {
        if (choice == Choice) return;
        Choice = choice;
        Restart();
        HeadChanged?.Invoke();
    }

    private void Restart()
    {
        _run++;
        _isLoading = false;
        _pager = null;
        Items = [];
        IsFinished = false;
        LoadMore();
    }

    public async void LoadMore()
    {
        if (_isLoading || IsFinished) return;
        _isLoading = true;
        Failure = null;
        ItemsChanged?.Invoke();
        var run = _run;
        try
        {
            var pager = _pager ?? await WantedPager(Choice);
            var page = await pager.Next((query, start, limit) => client.Titles(query, start, limit));
            if (run != _run) return;
            _pager = pager;
            Items = [.. Items, .. page];
            IsFinished = pager.IsFinished || page.Count == 0;
        }
        catch (Exception error)
        {
            if (run != _run) return;
            Failure = Formats.ErrorText(error);
        }
        _isLoading = false;
        ItemsChanged?.Invoke();
    }

    /// <summary>Die Titel mit allem, was gerade ausgewählt ist.</summary>
    private async Task<TitlePager> WantedPager(ListChoice choice)
    {
        var (queries, includes) = await Selection(choice.Sort, choice.Genre);
        return new TitlePager(await client.Resolved(queries.Select(query => query with { IsReversed = choice.IsReversed, Filter = choice.Filter })), includes: includes);
    }

    private async Task<(List<TitleQuery> Queries, Func<JellyfinItem, bool>? Includes)> Selection(TitleSort sort, string? genre)
    {
        var types = Category.Types();
        // Anime hat eine eigene Kategorie und soll bei Filmen und Serien nicht noch einmal auftauchen.
        if (Category != Category.Anime) return ([new TitleQuery(types, Genre: genre, Sort: sort)], item => !item.IsAnime);
        try
        {
            _animeLibraries ??= (await client.Libraries())
                .Where(library => library.IsVideoLibrary && library.Title.Contains("anime", StringComparison.OrdinalIgnoreCase)).Select(library => library.Id).ToList();
        }
        catch (JellyfinException) { }
        var own = (_animeLibraries ?? []).Order().Select(id => new TitleQuery(types, id, genre, Sort: sort)).ToList();
        if (genre is not null)
        {
            // Der Server kann nicht nach zwei Genres zugleich suchen, deshalb sortiert die App den Rest aus.
            return own.Count > 0 ? (own, null) : ([new TitleQuery(types, Genre: genre, Sort: sort)], item => item.IsAnime);
        }
        return ([.. own, new TitleQuery(types, Genre: "Anime", Sort: sort), new TitleQuery(types, Tag: "anime", Sort: sort)], null);
    }

    private async Task LoadShelves()
    {
        var found = (await Task.WhenAll(
            ResumeShelf(),
            Shelf("neu", ShelfKind.Latest, Category.Title(), TitleSort.Newest),
            Shelf("beste", ShelfKind.Named, "Am besten bewertet", TitleSort.Rating))).OfType<Shelf>().ToList();
        if (found.Count == 0) return;
        Shelves = found;
        DiskCache.Save(CacheKey, found);
        HeadChanged?.Invoke();
    }

    private async Task<Shelf?> ResumeShelf()
    {
        if (Category is not (Category.Movies or Category.Series)) return null;
        try
        {
            var items = await client.ResumeItems([Category == Category.Movies ? "Movie" : "Episode"]);
            return items.Count == 0 ? null : new Shelf("weiter", ShelfKind.Resume, items, IsWide: true);
        }
        catch (Exception) { return null; }
    }

    private async Task<Shelf?> Shelf(string id, ShelfKind kind, string name, TitleSort sort)
    {
        try
        {
            var (queries, includes) = await Selection(sort, null);
            var pager = new TitlePager(queries, 30, includes);
            var page = await pager.Next((query, start, limit) => client.Titles(query, start, limit));
            return page.Count == 0 ? null : new Shelf(id, kind, page.Take(20).ToList(), name);
        }
        catch (Exception) { return null; }
    }
}

/// <summary>Inhalt eines Ordners, einer Sammlung oder einer Wiedergabeliste.</summary>
public sealed class FolderModel(JellyfinClient client, JellyfinItem parent)
{
    public JellyfinItem Parent { get; } = parent;
    public List<JellyfinItem> Items { get; private set; } = [];
    public string? Failure { get; private set; }
    public bool IsFinished { get; private set; }
    public ListChoice Choice { get; private set; } = new();
    public FilterChoices Choices { get; private set; } = FilterChoices.None;

    public event Action? HeadChanged;
    public event Action? ItemsChanged;

    private TitlePager? _pager;
    /// <summary>Ob der Server die Titel nach ihrer Art herausgibt. Mediatheken aus Plugins können das oft nicht.</summary>
    private bool? _knowsTypes;
    private bool _isLoading;
    private int _run;
    private int? _version;

    private string[] Types => Parent.CollectionType switch { "movies" => ["Movie"], "tvshows" => ["Series"], _ => [] };

    public async Task Open(int version)
    {
        if (_version == version) return;
        var isFirst = _version is null;
        _version = version;
        if (!isFirst)
        {
            // Nach dem Anschauen stimmen die Häkchen wieder.
            var before = Items;
            var fresh = await client.WithFreshStates(before);
            if (!ReferenceEquals(before, Items)) return;
            Items = fresh;
            ItemsChanged?.Invoke();
            return;
        }
        LoadMore();
        if (Parent.IsPlaylist) return;
        Choices = await client.FilterChoices(Parent.Id, Types);
        HeadChanged?.Invoke();
    }

    public void Show(ListChoice choice)
    {
        if (choice == Choice) return;
        Choice = choice;
        _run++;
        (_isLoading, _pager, Items, IsFinished) = (false, null, [], false);
        LoadMore();
        HeadChanged?.Invoke();
    }

    public async void LoadMore()
    {
        if (_isLoading || IsFinished) return;
        (_isLoading, Failure) = (true, null);
        ItemsChanged?.Invoke();
        var run = _run;
        var isFirst = Items.Count == 0;
        try
        {
            if (Parent.IsPlaylist)
            {
                var found = await client.PlaylistItems(Parent.Id);
                if (run != _run) return;
                (Items, IsFinished) = (found, true);
            }
            else
            {
                var pager = _pager ?? await MakePager(Choice);
                var page = await pager.Next((query, start, limit) => client.Titles(query, start, limit));
                if (run != _run) return;
                _pager = pager;
                Items = [.. Items, .. page];
                IsFinished = pager.IsFinished || page.Count == 0;
            }
        }
        catch (Exception error)
        {
            if (run != _run) return;
            Failure = Formats.ErrorText(error);
        }
        _isLoading = false;
        ItemsChanged?.Invoke();
        // Knöpfe wie „Alle abspielen“ gibt es erst mit Titeln.
        if (isFirst) HeadChanged?.Invoke();
    }

    private async Task<TitlePager> MakePager(ListChoice choice)
    {
        if (Types.Length > 0) _knowsTypes ??= (await client.Titles(new TitleQuery(Types, Parent.Id), limit: 1)).Count > 0;
        if (_knowsTypes == true) return new TitlePager(await client.Resolved([new TitleQuery(Types, Parent.Id, choice.Genre, Sort: choice.Sort, IsReversed: choice.IsReversed, Filter: choice.Filter)]));
        // Solche Ordner filtert die App selbst, der Server würde dort Falsches oder gar nichts liefern.
        var started = choice.Filter.Watched == WatchState.Started ? (await client.StartedSeries()).ToHashSet() : null;
        return new TitlePager([new TitleQuery([], Parent.Id, Sort: choice.Sort, IsReversed: choice.IsReversed, IsDeep: false)],
            includes: item => choice.Filter.Includes(item, started) && (choice.Genre is null || item.Genres?.Contains(choice.Genre) == true));
    }
}

/// <summary>Alles mit einem Herz, dazu Wiedergabelisten und Sammlungen.</summary>
public static class FavoriteShelves
{
    public static async Task<List<Shelf>> Load(JellyfinClient client)
    {
        Task<List<JellyfinItem>> Favorites(string type) => client.Titles(new TitleQuery([type], Filter: new TitleFilter(OnlyFavorites: true)), limit: 200);
        // Fehlt dem Server eine dieser Arten, sollen die Favoriten trotzdem erscheinen.
        async Task<List<JellyfinItem>> Lists(string type)
        {
            try { return await client.Lists(type); }
            catch (Exception) { return []; }
        }
        var found = await Task.WhenAll(Favorites("Movie"), Favorites("Series"), Favorites("Episode"), Favorites("Video"), Lists("Playlist"), Lists("BoxSet"));
        string[] names = ["Filme", "Serien", "Folgen", "Videos", "Playlists", "Sammlungen"];
        return names.Select((name, index) => new Shelf(name, ShelfKind.Named, found[index], name, IsWide: index is 2 or 3)).Where(shelf => shelf.Items.Count > 0).ToList();
    }
}

/// <summary>Kennt alle Titel des Servers in Kurzform. Damit erscheinen Suchvorschläge schon beim ersten Buchstaben.</summary>
public sealed class TitleIndex
{
    public List<JellyfinItem> Items { get; private set; } = [];
    public List<string> Genres { get; private set; } = [];
    private string? _opened;

    /// <summary>Liest die gemerkte Liste und erneuert sie höchstens alle paar Stunden.</summary>
    public async Task Open(JellyfinClient client)
    {
        string key = client.CacheKey("titel-2"), genreKey = client.CacheKey("genres");
        if (_opened == key) return;
        _opened = key;
        Items = await DiskCache.Load<List<JellyfinItem>>(key) ?? [];
        Genres = await DiskCache.Load<List<string>>(genreKey) ?? [];
        if (Items.Count > 0 && DiskCache.Age(key) < TimeSpan.FromHours(4)) return;
        try
        {
            var (titles, genres) = (client.TitleIndex(), client.Genres(["Movie", "Series"]));
            var found = await titles;
            if (_opened != key) return;
            Items = found;
            DiskCache.Save(key, found);
            Genres = await genres;
            DiskCache.Save(genreKey, Genres);
        }
        catch (Exception)
        {
            // Ohne Verbindung beim nächsten Öffnen noch einmal versuchen.
            if (Items.Count == 0) _opened = null;
        }
    }

    public void Close() => (_opened, Items, Genres) = (null, [], []);

    public Task<List<JellyfinItem>> Matches(string term, int limit = 30)
    {
        var items = Items;
        return Task.Run(() => SearchRanking.Matches(items, term, limit));
    }

    public Task<string?> Correction(string term)
    {
        var items = Items;
        return Task.Run(() => SearchRanking.Correction(term, items));
    }
}

/// <summary>Merkt sich die letzten Suchbegriffe auf diesem Gerät.</summary>
public sealed class SearchHistory
{
    public sealed record Saved { public List<string> Terms { get; init; } = []; }

    public List<string> Terms { get; private set; } = Preferences.Load<Saved>("suchen").Terms;

    public void Add(string term)
    {
        if (term.Length < 2) return;
        Terms = [term, .. Terms.Where(other => !string.Equals(other, term, StringComparison.CurrentCultureIgnoreCase)).Take(7)];
        Preferences.Save("suchen", new Saved { Terms = Terms });
    }

    public void Clear()
    {
        Terms = [];
        Preferences.Save("suchen", new Saved());
    }
}
