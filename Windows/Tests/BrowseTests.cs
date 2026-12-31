using PluuuPlayer.Core;
using PluuuPlayer.JellyfinKit;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Filter, Favoriten, Listen und die Suche nach Folgen und Dateien (0.17.0).</summary>
public class BrowseTests
{
    private static JellyfinItem Movie(string id, string name) => new() { Id = id, Name = name, Type = "Movie" };
    private static JellyfinItem Episode(string id, int season, int number) => new() { Id = id, Name = id, Type = "Episode", ParentIndexNumber = season, IndexNumber = number };
    private static UserData State(bool played = false, bool favorite = false, long position = 0) => new(position, null, played, null, IsFavorite: favorite);

    [Fact]
    public void ErasStayShort()
    {
        Assert.Equal(["2026", "2024", "2010er", "1990er"], Era.Choices([1998, 2026, 2024, 2019, 2012, 1994, 0]).Select(era => era.Title));
        Assert.Equal(["2010", "2000er"], Era.Choices([2010, 2009]).Select(era => era.Title));
        Assert.Empty(Era.Choices([]));
        Assert.Equal(10, new Era(1990, 1999).Years.Count());
    }

    [Fact]
    public void FiltersOnTheDevice()
    {
        var seen = Movie("1", "A") with { ProductionYear = 1994, OfficialRating = "FSK-12", UserData = State(played: true, favorite: true) };
        var open = Movie("2", "B") with { UserData = State(position: 6000000000) };
        var series = new JellyfinItem { Id = "s", Type = "Series" };
        string Found(TitleFilter filter) => string.Concat(new[] { seen, open, series }.Where(item => filter.Includes(item, new HashSet<string> { "s" })).Select(item => item.Id));
        Assert.Equal("12s", Found(new()));
        Assert.False(new TitleFilter().IsActive);
        Assert.Equal("2s", Found(new(WatchState.Unplayed)));
        Assert.Equal("2s", Found(new(WatchState.Started)));
        Assert.Equal("1", Found(new(WatchState.Played)));
        Assert.Equal("1", Found(new(OnlyFavorites: true, Era: new Era(1990, 1999), Rating: "FSK-12")));
        Assert.Equal("", Found(new(Era: new Era(2020))));
    }

    [Fact]
    public async Task CategoryAsksTheServer()
    {
        var server = new FakeServer();
        server.Answer("GET /Shows/NextUp", """{"Items":[{"Id":"e1","Type":"Episode","SeriesId":"s1"},{"Id":"e2","Type":"Episode","SeriesId":"s2"}]}""");
        server.Answer("GET /UserItems/Resume", """{"Items":[{"Id":"e9","Type":"Episode","SeriesId":"s2"}]}""");
        server.Answer("GET /Items", """{"Items":[{"Id":"s2","Name":"Zwei","Type":"Series"}],"TotalRecordCount":1}""");
        var model = new CategoryModel(Category.Series, server.Client());
        model.Show(new ListChoice { Filter = new TitleFilter(WatchState.Started) });
        await FakeServer.Until(() => model.IsFinished);
        // Bei Serien weiß der Server nicht, welche angefangen sind. Die App fragt über ihre Folgen.
        Assert.Equal(1, server.Count("GET /Items ", "ids=s2%2Cs1", "includeItemTypes=Series"));
        Assert.Equal(0, server.Count("IsResumable"));
        Assert.Equal(["s2"], model.Items.Select(item => item.Id));
        model.Show(new ListChoice(IsReversed: true) { Filter = new TitleFilter(WatchState.Unplayed, Era: new Era(1990, 1999), Rating: "FSK-12") });
        await FakeServer.Until(() => model.IsFinished);
        Assert.Equal(1, server.Count("filters=IsUnplayed", "years=1990", "years=1999", "officialRatings=FSK-12", "sortOrder=Descending"));
    }

    [Fact]
    public async Task FoldersWithoutKindAreFilteredHere()
    {
        var server = new FakeServer();
        server.Answer("GET /Items", """{"Items":[{"Id":"a","Type":"Movie","UserData":{"Played":true}},{"Id":"b","Type":"Movie","UserData":{"Played":false,"IsFavorite":true}},{"Id":"c","Type":"Movie"}]}""");
        var folder = new FolderModel(server.Client(), new JellyfinItem { Id = "f1", Type = "CollectionFolder" });
        await folder.Open(0);
        await FakeServer.Until(() => folder.IsFinished);
        Assert.Equal(3, folder.Items.Count);
        folder.Show(new ListChoice { Filter = new TitleFilter(WatchState.Unplayed) });
        await FakeServer.Until(() => folder.IsFinished);
        Assert.Equal(["b", "c"], folder.Items.Select(item => item.Id));
        Assert.Equal(0, server.Count("filters="));
    }

    [Fact]
    public async Task ReadsWhatThereIsToFilter()
    {
        var server = new FakeServer();
        server.Answer("GET /Items/Filters", """{"Genres":["Krimi","Drama"],"OfficialRatings":["FSK-12","FSK-6",""],"Years":[2026,2019]}""");
        var choices = await server.Client().FilterChoices("l1", ["Movie"]);
        Assert.Equal(["Drama", "Krimi"], choices.Genres);
        Assert.Equal(["FSK-6", "FSK-12"], choices.Ratings);
        Assert.Equal(["2026", "2010er"], choices.Eras.Select(era => era.Title));
        server.Answer("GET /Items/Filters", "", System.Net.HttpStatusCode.NotFound);
        Assert.Empty((await server.Client().FilterChoices(null, [])).Ratings);
    }

    [Fact]
    public async Task PlaylistsKeepTheirOrder()
    {
        var server = new FakeServer();
        server.Answer("GET /Playlists/p1/Items", """{"Items":[{"Id":"z","Type":"Movie"},{"Id":"x","Type":"Audio"},{"Id":"a","Type":"Episode"}]}""");
        var list = new FolderModel(server.Client(), new JellyfinItem { Id = "p1", Type = "Playlist" });
        Assert.Equal(ItemKind.Collection, list.Parent.Kind);
        await list.Open(0);
        await FakeServer.Until(() => list.IsFinished);
        Assert.Equal(["z", "a"], list.Items.Select(item => item.Id));
    }

    [Theory]
    [InlineData("Naruto S01E02", "naruto", 1, 2)]
    [InlineData("Naruto: Shippūden s2e13", "naruto shippuden", 2, 13)]
    [InlineData("Naruto 1x02", "naruto", 1, 2)]
    [InlineData("Naruto Staffel 1 Folge 20", "naruto", 1, 20)]
    [InlineData("Naruto Folge 27", "naruto", null, 27)]
    [InlineData("Naruto 027", "naruto", null, 27)]
    public void ReadsEpisodes(string text, string title, int? season, int number) => Assert.Equal(new EpisodeTerm(title, season, number), EpisodeTerm.Read(text));

    [Theory]
    [InlineData("Naruto"), InlineData("1917"), InlineData("Blade Runner 2049"), InlineData("Naruto Folge"), InlineData("")]
    public void KeepsNumbersInTitles(string text) => Assert.Null(EpisodeTerm.Read(text));

    [Fact]
    public void CountsThroughSeasons()
    {
        Assert.Equal(new() { ["a"] = 1, ["b"] = 2, ["c"] = 3 }, EpisodeCount.Numbers([Episode("a", 1, 1), Episode("b", 1, 2), Episode("c", 2, 1), Episode("x", 0, 1)]));
        Assert.Equal(new() { ["a"] = 1, ["b"] = 2, ["c"] = 3 }, EpisodeCount.Numbers([Episode("a", 1, 1), Episode("b", 1, 2), Episode("c", 2, 3)]));
        // Fehlt etwas, wird nicht geraten.
        Assert.Equal(new() { ["a"] = 1 }, EpisodeCount.Numbers([Episode("a", 1, 1), Episode("b", 1, 3), Episode("c", 2, 1)]));
        Assert.Empty(EpisodeCount.Numbers([Episode("c", 2, 1)]));
    }

    [Fact]
    public void SameTitleNeedsProof()
    {
        var film = Movie("1", "Nordlicht") with { ProductionYear = 2025 };
        Assert.True(film.IsSameTitle(Movie("2", "NORDLICHT!") with { ProductionYear = 2025 }));
        Assert.False(film.IsSameTitle(Movie("2", "Nordlicht") with { ProductionYear = 1998 }));
        Assert.False(film.IsSameTitle(Movie("2", "Nordlicht")));
        var known = Movie("3", "Aurora") with { ProviderIds = new() { ["Tmdb"] = "7" } };
        Assert.True(known.IsSameTitle(Movie("4", "Nordlicht") with { ProviderIds = new() { ["Tmdb"] = "7", ["Imdb"] = "tt1" } }));
        Assert.False(known.IsSameTitle(Movie("4", "Aurora") with { ProviderIds = new() { ["Tmdb"] = "8" } }));
    }

    [Fact]
    public void FindsWordsInAnyOrder()
    {
        JellyfinItem[] titles = [Movie("1", "Naruto: Shippūden"), Movie("2", "Boruto") with { OriginalTitle = "Naruto Next Generations" }, Movie("3", "Neonregen")];
        Assert.Equal(["1"], SearchRanking.Matches(titles, "naruto shippuden", 9).Select(item => item.Id));
        Assert.Equal(["1"], SearchRanking.Matches(titles, "shippuden naruto", 9).Select(item => item.Id));
        Assert.Equal(["1", "2"], SearchRanking.Matches(titles, "naruto", 9).Select(item => item.Id));
    }

    [Fact]
    public async Task EpisodeWithoutFileUsesItsTwin()
    {
        var server = new FakeServer();
        server.Answer("GET /Items/e3", """{"Id":"e3","Type":"Episode","SeriesId":"n1"}""");
        server.Answer("POST /Items/e3/PlaybackInfo", """{"MediaSources":[]}""");
        server.Answer("GET /Items/n1", """{"Id":"n1","Name":"Naruto","Type":"Series","Genres":["Anime"]}""");
        server.Answer("GET /Items", """{"Items":[{"Id":"e3","Type":"Episode","ParentIndexNumber":2,"IndexNumber":1},{"Id":"z3","Type":"Episode","ParentIndexNumber":2,"IndexNumber":1}]}""");
        server.Answer("GET /Items/z3", """{"Id":"z3","Type":"Episode","MediaSources":[{"Id":"q1","Protocol":"File"},{"Id":"q2","Protocol":"File"}]}""");
        var files = await server.Client().Files(Episode("e3", 2, 1) with { SeriesId = "n1" });
        Assert.Equal(["q1", "q2"], files.Select(file => file.Id));
        Assert.All(files, file => Assert.Equal("z3", file.Owner?.Id));
        server.Answer("GET /Items/z3", "{}");
        server.Answer("POST /Items/z3/PlaybackInfo", """{"MediaSources":[]}""");
        await Assert.ThrowsAsync<JellyfinException>(() => server.Client().Files(Episode("e3", 2, 1) with { SeriesId = "n1" }));
    }

    [Fact]
    public void ScopesKnowAnime()
    {
        var episode = Episode("e", 1, 1) with { SeriesId = "n1" };
        HashSet<string> anime = ["n1"];
        Assert.True(Category.Anime.Includes(episode, anime));
        Assert.False(Category.Series.Includes(episode, anime));
        Assert.True(Category.Series.Includes(episode, new HashSet<string>()));
        Assert.True(Category.Movies.Includes(Movie("m", "A"), anime));
    }
}
