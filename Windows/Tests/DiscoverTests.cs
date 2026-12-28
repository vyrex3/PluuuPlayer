using System.Text.Json.Nodes;
using PluuuPlayer.Trackers;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Kataloge der Tracker für „Erkunden". Dieselben Prüfungen gibt es in Kotlin und Swift.</summary>
public class DiscoverTests
{
    private static readonly TrackerToken Token = new("abc");
    private static TrackerClient Client(TrackerService service) => new(service, "id", "1");

    private static DiscoverItem Item(TrackerService service, DiscoverKind kind = DiscoverKind.Movie, string title = "Nordlicht", int? year = 2025, params (string, string)[] ids) =>
        new() { Service = service, Id = "7", Kind = kind, Title = title, Year = year, Ids = ids.ToDictionary(id => id.Item1, id => id.Item2) };

    private static async Task HasBody(string expected, HttpRequestMessage request)
    {
        var body = await request.Content!.ReadAsStringAsync(TestContext.Current.CancellationToken);
        Assert.True(JsonNode.DeepEquals(JsonNode.Parse(expected), JsonNode.Parse(body)), body);
    }

    [Fact]
    public void TraktEntry()
    {
        var item = TrackerClient.Trakt(JsonNode.Parse("""
            {"watchers":2172,"show":{"ids":{"imdb":"tt9","slug":"orbit-neun","tmdb":12,"trakt":7,"tvdb":3},"year":2025,"title":"Orbit Neun","original_title":"Orbit Neun","rating":8.7654,"runtime":55,
             "aired_episodes":8,"genres":["science-fiction","slice-of-life","dark-comedy"],"trailer":"https://youtube.com/watch?v=x","images":{"poster":["media.trakt.tv/p.webp"],"fanart":[]},"overview":"Text"}}
            """))!;
        Assert.Equal((DiscoverKind.Show, "7", "Orbit Neun", 2025, 8.8, 55, 8), (item.Kind, item.Id, item.Title, item.Year, item.Rating, item.Minutes, item.Episodes));
        Assert.Equal(("https://media.trakt.tv/p.webp", null, "https://trakt.tv/shows/orbit-neun"), (item.Poster, item.Backdrop, item.Link));
        Assert.Null(item.OtherTitle);
        Assert.Equal(["Science-Fiction", "Alltag", "Dark comedy"], item.Genres);
        Assert.Equal("3", item.Ids["tvdb"]);
        Assert.EndsWith("schauen gerade", item.Note);
        Assert.Equal("Trakt-serie-7", item.Key);
    }

    [Fact]
    public void SimklEntries()
    {
        var trending = TrackerClient.Simkl(JsonNode.Parse("""
            {"title":"Salzwind","poster":"19/abc","fanart":null,"ids":{"simkl_id":21,"slug":"salzwind","tmdb":"5"},"release_date":"12/26/2023","runtime":"1h 38m","ratings":{"simkl":{"rating":null},"imdb":{"rating":7.4}},"trailer":"xyz"}
            """), DiscoverKind.Movie)!;
        Assert.Equal((2023, 98, 7.4, "https://simkl.com/movies/21/salzwind"), (trending.Year, trending.Minutes, trending.Rating, trending.Link));
        Assert.Equal("https://wsrv.nl/?url=https://simkl.in/posters/19/abc_m.webp&q=90", trending.Poster);
        Assert.Equal("https://www.youtube.com/watch?v=xyz", trending.Trailer);

        var found = TrackerClient.Simkl(JsonNode.Parse("""{"title":"Fuchsfeuer","year":2025,"endpoint_type":"anime","ids":{"simkl":4},"ep_count":12}"""), null)!;
        Assert.Equal((DiscoverKind.Anime, "4", 12), (found.Kind, found.Id, found.Episodes));
        Assert.Null(TrackerClient.Simkl(JsonNode.Parse("""{"title":"X","ids":{"simkl":4},"genres":["Hentai"]}"""), DiscoverKind.Anime));
    }

    [Fact]
    public void WeTrakrEntry()
    {
        var item = TrackerClient.WeTrakr(JsonNode.Parse("""
            {"type":"show","id":55,"title":"Hafenviertel","ids":{"tmdb":4,"imdb":"tt4"},"poster_path":"/p.jpg","first_air_date":"2024-12-26T00:00:00.000Z","rating":0,"episode_run_time":[48],"number_of_episodes":8,
             "genres":["Sci-Fi & Fantasy"],"videos":[{"site":"YouTube","type":"Trailer","key":"en","iso_639_1":"en"},{"site":"YouTube","type":"Trailer","key":"de","iso_639_1":"de"}]}
            """))!;
        Assert.Equal((2024, 48, 8, "https://image.tmdb.org/t/p/w342/p.jpg", "https://www.youtube.com/watch?v=de"), (item.Year, item.Minutes, item.Episodes, item.Poster, item.Trailer));
        Assert.Null(item.Rating);
        Assert.Null(TrackerClient.WeTrakr(JsonNode.Parse("""{"type":"movie","id":1,"title":"X","adult":true}""")));
    }

    [Fact]
    public void AniListEntry()
    {
        var item = TrackerClient.AniList(JsonNode.Parse("""
            {"id":9,"idMal":8,"title":{"romaji":"Kitsunebi","english":"Fuchsfeuer"},"coverImage":{"extraLarge":"https://a/b.jpg"},"averageScore":88,"episodes":12,"duration":24,"seasonYear":2026,"format":"TV",
             "genres":["Slice of Life"],"description":"Eins.\n<br><br>\nZwei &amp; <i>drei</i>.","trailer":{"id":"t","site":"youtube"},"siteUrl":"https://anilist.co/anime/9"}
            """))!;
        Assert.Equal((DiscoverKind.Anime, "Fuchsfeuer", "Kitsunebi", 8.8), (item.Kind, item.Title, item.OtherTitle, item.Rating));
        Assert.Equal("Eins.\n\nZwei & drei.", item.Overview);
        Assert.Equal(("9", "8"), (item.Ids["anilist"], item.Ids["mal"]));
    }

    [Fact]
    public async Task WatchlistBodies()
    {
        var movie = Item(TrackerService.Trakt, ids: ("tmdb", "5"));
        var trakt = Client(TrackerService.Trakt).WatchlistRequest(movie, true, Token);
        Assert.Equal("https://api.trakt.tv/sync/watchlist", trakt.RequestUri!.AbsoluteUri);
        Assert.Equal("Bearer abc", trakt.Headers.Authorization!.ToString());
        await HasBody("""{"movies":[{"ids":{"trakt":7}}]}""", trakt);
        Assert.EndsWith("/sync/watchlist/remove", Client(TrackerService.Trakt).WatchlistRequest(movie, false, Token).RequestUri!.AbsoluteUri);

        var anime = Item(TrackerService.Simkl, DiscoverKind.Anime);
        await HasBody("""{"anime":[{"ids":{"simkl":7},"to":"plantowatch"}]}""", Client(TrackerService.Simkl).WatchlistRequest(anime, true, Token));
        var removal = Client(TrackerService.Simkl).WatchlistRequest(anime, false, Token);
        Assert.StartsWith("https://api.simkl.com/sync/history/remove?client_id=id", removal.RequestUri!.AbsoluteUri);
        await HasBody("""{"anime":[{"ids":{"simkl":7}}]}""", removal);

        var show = Item(TrackerService.WeTrakr, DiscoverKind.Show, ids: [("tmdb", "5"), ("imdb", "tt5")]);
        await HasBody("""{"shows":[{"ids":{"imdb":"tt5","tmdb":5},"status":"planning"}]}""", Client(TrackerService.WeTrakr).WatchlistRequest(show, true, Token));
        await HasBody("""{"shows":[{"ids":{"imdb":"tt5","tmdb":5},"rating":9}]}""", Client(TrackerService.WeTrakr).RateRequest(show, 9, Token));
    }

    [Theory]
    [InlineData("2026-12-28", "WINTER", 2027, "SPRING", 2027)]
    [InlineData("2027-01-05", "WINTER", 2027, "SPRING", 2027)]
    [InlineData("2027-08-01", "SUMMER", 2027, "FALL", 2027)]
    [InlineData("2027-11-30", "FALL", 2027, "WINTER", 2028)]
    public void Seasons(string day, string season, int year, string next, int nextYear) =>
        Assert.Equal((season, year, next, nextYear), TrackerClient.Seasons(DateTime.Parse(day, System.Globalization.CultureInfo.InvariantCulture)));

    [Theory]
    [InlineData("1h 45m", 105)]
    [InlineData("55m", 55)]
    [InlineData("2h", 120)]
    [InlineData("", null)]
    [InlineData(null, null)]
    public void Minutes(string? text, int? expected) => Assert.Equal(expected, TrackerClient.Minutes(text));

    [Theory]
    [InlineData("Mecha Garten Season 2", "Mecha Garten")]
    [InlineData("Black Clover 2nd Season", "Black Clover")]
    [InlineData("Fuchsfeuer: The Final Season Part 2", "Fuchsfeuer")]
    [InlineData("Klingen II", "Klingen")]
    [InlineData("Season 2", "Season 2")]
    [InlineData("Orbit Neun", "Orbit Neun")]
    public void SeriesTitles(string title, string expected) => Assert.Equal(expected, TitleMatcher<string>.SeriesTitle(title));

    [Fact]
    public void ServerTitles()
    {
        var server = new TitleMatcher<string>();
        server.Add("film", "Nordlicht", 2025, true, new Dictionary<string, string?> { ["Tmdb"] = "5", ["Imdb"] = "" });
        server.Add("alt", "Salzwind", 1990, true, null);
        server.Add("serie", "Mecha Garten", 2024, false, new Dictionary<string, string?> { ["Tmdb"] = "5" });

        Assert.Equal("film", server.Find(Item(TrackerService.Trakt, title: "Northern Light", ids: ("tmdb", "5"))));
        // Dieselbe Nummer meint bei TMDB als Serie etwas anderes.
        Assert.Equal("serie", server.Find(Item(TrackerService.Trakt, DiscoverKind.Show, "Anders", ids: ("tmdb", "5"))));
        Assert.Equal("film", server.Find(Item(TrackerService.Trakt, title: "nordlicht!", year: 2026)));
        Assert.Null(server.Find(Item(TrackerService.Trakt, title: "Salzwind", year: 2023)));
        Assert.Equal("serie", server.Find(Item(TrackerService.AniList, DiscoverKind.Anime, "Mecha Garten Season 2", 2026)));
        Assert.Null(server.Find(Item(TrackerService.AniList, DiscoverKind.Movie, "Mecha Garten", 2024)));
    }

    [Fact]
    public void RowsAreSafe()
    {
        foreach (var service in TrackerClient.DiscoverServices)
        {
            var rows = TrackerClient.Rows(service);
            Assert.Equal(rows.Count, rows.Select(row => row.Id).Distinct().Count());
            Assert.Contains(rows, row => row is { Id: DiscoverRow.Watchlist, NeedsLogin: true });
            Assert.True(rows.Count(row => !row.NeedsLogin) >= 5);
        }
        // Simkl verlangt seinen Namen über den eigenen Listen.
        Assert.All(TrackerClient.Rows(TrackerService.Simkl).Where(row => row.Id.StartsWith("heute") || row.Id.StartsWith("monat")), row => Assert.StartsWith("Simkl", row.Title));
    }
}
