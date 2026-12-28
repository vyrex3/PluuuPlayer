using System.Text.Json.Serialization;
using PluuuPlayer.Design;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Core;

/// <summary>Bereiche, nach denen die App alle Mediatheken sortiert.</summary>
public enum Category { Movies, Series, Anime, Live }

public static class Categories
{
    public static readonly Category[] All = Enum.GetValues<Category>();

    public static string Title(this Category category) => category switch
    {
        Category.Movies => "Filme", Category.Series => "Serien", Category.Anime => "Anime", _ => "Live-TV",
    };

    public static string Symbol(this Category category) => category switch
    {
        Category.Movies => Symbols.Film, Category.Series => Symbols.Television, Category.Anime => Symbols.SparklesTv, _ => Symbols.Broadcast,
    };

    public static string[] Types(this Category category) => category switch
    {
        Category.Movies => ["Movie"], Category.Series => ["Series"], Category.Anime => ["Series", "Movie"], _ => [],
    };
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

/// <summary>Inhalt einer Kategorie. Bleibt im Speicher, damit der Wechsel zwischen Kategorien sofort geht.</summary>
public sealed class CategoryModel(Category category, JellyfinClient client)
{
    public Category Category { get; } = category;
    public List<Shelf> Shelves { get; private set; } = [];
    public List<string> Genres { get; private set; } = [];
    public List<JellyfinItem> Items { get; private set; } = [];
    public string? Failure { get; private set; }
    public bool IsFinished { get; private set; }
    public string? Genre { get; private set; }
    public TitleSort Sort { get; private set; } = TitleSort.Name;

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
        await LoadShelves();
        try { Genres = (await genres).Where(genre => !genre.Contains("anime", StringComparison.OrdinalIgnoreCase)).ToList(); }
        catch (Exception) { return; }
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

    public void Show(string? genre, TitleSort sort)
    {
        if (genre == Genre && sort == Sort) return;
        (Genre, Sort) = (genre, sort);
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
            var pager = _pager ?? await MakePager(Sort, Genre);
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

    private async Task<TitlePager> MakePager(TitleSort sort, string? genre, int limit = 60)
    {
        var types = Category.Types();
        // Anime hat eine eigene Kategorie und soll bei Filmen und Serien nicht noch einmal auftauchen.
        if (Category != Category.Anime) return new TitlePager([new TitleQuery(types, Genre: genre, Sort: sort)], limit, item => !item.IsAnime);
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
            return own.Count > 0 ? new TitlePager(own, limit) : new TitlePager([new TitleQuery(types, Genre: genre, Sort: sort)], limit, item => item.IsAnime);
        }
        return new TitlePager([.. own, new TitleQuery(types, Genre: "Anime", Sort: sort), new TitleQuery(types, Tag: "anime", Sort: sort)], limit);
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
        if (Category is Category.Anime or Category.Live) return null;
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
            var pager = await MakePager(sort, null, 30);
            var page = await pager.Next((query, start, limit) => client.Titles(query, start, limit));
            return page.Count == 0 ? null : new Shelf(id, kind, page.Take(20).ToList(), name);
        }
        catch (Exception) { return null; }
    }
}

/// <summary>Senderliste mit den laufenden Sendungen.</summary>
public sealed class LiveModel(JellyfinClient client)
{
    public List<JellyfinItem>? Channels { get; private set; }
    public string? Failure { get; private set; }
    public event Action? Changed;
    private DateTime _loadedAt;

    public async Task Open()
    {
        var key = client.CacheKey("sender");
        if (Channels is null && await DiskCache.Load<List<JellyfinItem>>(key) is { } saved)
        {
            Channels ??= saved;
            Changed?.Invoke();
        }
        // Das Programm ändert sich laufend, öfter als einmal in der Minute aber nicht.
        if (DateTime.UtcNow - _loadedAt < TimeSpan.FromMinutes(1)) return;
        try
        {
            Channels = await client.Channels();
            Failure = null;
            _loadedAt = DateTime.UtcNow;
            DiskCache.Save(key, Channels);
        }
        catch (Exception error)
        {
            if (Channels is null) Failure = Formats.ErrorText(error);
        }
        Changed?.Invoke();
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
        string key = client.CacheKey("titel"), genreKey = client.CacheKey("genres");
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
