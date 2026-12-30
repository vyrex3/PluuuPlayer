using System.Net;
using System.Text;
using System.Text.Json.Nodes;
using PluuuPlayer.Trackers;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Seerr, Radarr und Sonarr. Dieselben Prüfungen gibt es in Kotlin und Swift.</summary>
public class WishTests
{
    private sealed class Fake(Func<HttpRequestMessage, string?, (int Status, string Text, string? Header)> answer) : HttpMessageHandler
    {
        public List<string> Asked { get; } = [];

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel)
        {
            Asked.Add($"{request.Method} {request.RequestUri} {(request.Headers.TryGetValues("X-Api-Key", out var key) ? key.First() : "-")} {(request.Headers.TryGetValues("Cookie", out var cookie) ? cookie.First() : "-")}");
            var (status, text, header) = answer(request, request.Content is null ? null : await request.Content.ReadAsStringAsync(cancel));
            if (status == 0) throw new HttpRequestException("aus");
            var response = new HttpResponseMessage((HttpStatusCode)status) { Content = new StringContent(text, Encoding.UTF8, "application/json"), RequestMessage = request };
            if (header is not null) response.Headers.TryAddWithoutValidation(header.Split('|')[0], header.Split('|')[1]);
            return response;
        }
    }

    private static CancellationToken Cancel => TestContext.Current.CancellationToken;

    [Theory]
    [InlineData("192.168.1.5", 5055, "http://192.168.1.5:5055/")]
    [InlineData("nas:5055/requests", 5055, "http://nas:5055/")]
    [InlineData("https://seerr.example.org/discover/movies?x=1", 5055, "https://seerr.example.org/")]
    [InlineData("example.org/radarr/settings/general", 7878, "https://example.org/radarr")]
    [InlineData("nas.local", 7878, "http://nas.local:7878/")]
    [InlineData("nas:8989/series/dark", 8989, "http://nas:8989/")]
    public void TriesUsualAddresses(string input, int port, string first) => Assert.Equal(first, WishServer.Candidates(input, port)[0].AbsoluteUri);

    [Fact]
    public void RefusesNonsense() => Assert.Empty(WishServer.Candidates("mein server", 1).Concat(WishServer.Candidates(" ", 1)).Concat(WishServer.Candidates("ftp://a", 1)));

    [Fact]
    public async Task FollowsRedirectsWithoutTheKey()
    {
        var fake = new Fake((request, _) => request.RequestUri!.Scheme == "http" ? (301, "", "Location|https://seerr.example.org/api/v1/settings/public") : (200, """{"initialized":true}""", null));
        var client = await SeerrClient.Find("http://seerr.example.org", "geheim", new HttpClient(fake), Cancel);
        Assert.Equal("https://seerr.example.org/", client.Address.AbsoluteUri);
        Assert.All(fake.Asked, line => Assert.EndsWith("- -", line));
    }

    [Fact]
    public async Task SaysWhatIsWrong()
    {
        var silent = await Assert.ThrowsAsync<WishException>(() => SeerrClient.Find("nas:1", null, new HttpClient(new Fake((_, _) => (0, "", null))), Cancel));
        Assert.Contains("antwortet kein Seerr", silent.Message);
        var other = await Assert.ThrowsAsync<WishException>(() => RadarrClient.Find("nas:1", "k", new HttpClient(new Fake((_, _) => (200, "<html>", null))), Cancel));
        Assert.Contains("aber nicht Radarr", other.Message);
        var sonarr = new RadarrClient(new Uri("http://nas"), "k", new HttpClient(new Fake((_, _) => (200, """{"appName":"Sonarr","version":"4"}""", null))));
        Assert.Contains("läuft Sonarr", (await Assert.ThrowsAsync<WishException>(() => sonarr.Version(Cancel))).Message);
        var radarr = new SonarrClient(new Uri("http://nas"), "k", new HttpClient(new Fake((_, _) => (200, """{"appName":"Radarr","version":"6"}""", null))));
        Assert.Contains("läuft Radarr, nicht Sonarr", (await Assert.ThrowsAsync<WishException>(() => radarr.Version(Cancel))).Message);
        var locked = new SonarrClient(new Uri("http://nas"), "k", new HttpClient(new Fake((_, _) => (401, "", null))));
        Assert.Contains("in Sonarr unter", (await Assert.ThrowsAsync<WishException>(() => locked.Profiles(Cancel))).Message);
    }

    /// <summary>Beim Kopieren rutscht leicht ein fremdes Zeichen mit. In einer Anfrage ist es verboten.</summary>
    [Fact]
    public async Task RefusesOddKeys()
    {
        var fake = new Fake((_, _) => (200, "{}", null));
        foreach (var key in new[] { "schlüssel", "abc\ndef", "„abc“" })
            Assert.Contains("Zeichen", (await Assert.ThrowsAsync<WishException>(() => new SeerrClient(new Uri("http://nas"), key, null, new HttpClient(fake)).Account(Cancel))).Message);
        Assert.Empty(fake.Asked);
    }

    [Fact]
    public async Task SurvivesOddAnswers()
    {
        SeerrClient Client(string text) => new(new Uri("http://nas"), "k", null, new HttpClient(new Fake((_, _) => (200, text, null))));
        Assert.Empty(await Client("""{"results":[1,null,"x",{"media":3},{"media":{"tmdbId":"a"}}]}""").Requests(cancel: Cancel));
        Assert.Empty((await Client("""{"results":[1,[],{"id":1,"id":2,"mediaType":"movie","title":"Doppelt"}]}""").Trending(cancel: Cancel)).Items);
        Assert.Equal(WishState.None, await Client("[1]").Request(new WishItem { TmdbId = 1, IsMovie = true, Title = "A" }, cancel: Cancel));
    }

    [Fact]
    public async Task SignsInOverJellyfin()
    {
        var fake = new Fake((request, body) => request.RequestUri!.AbsolutePath switch
        {
            "/api/v1/auth/jellyfin/quickconnect/initiate" => (200, """{"code":"123456","secret":"s"}""", null),
            "/api/v1/auth/jellyfin/quickconnect/authenticate" => (body == """{"secret":"s"}""" ? 200 : 400, "{}", "Set-Cookie|connect.sid=s%3Aabc; Path=/; HttpOnly"),
            _ => (200, """{"id":1,"displayName":"Nela"}""", null),
        });
        var client = new SeerrClient(new Uri("http://nas:5055"), http: new HttpClient(fake));
        var (code, secret) = await client.StartQuickConnect(Cancel);
        Assert.Equal(("123456", "s"), (code, secret));
        await client.FinishQuickConnect(secret, Cancel);
        Assert.Equal(("connect.sid=s%3Aabc", "Nela"), (client.Cookie, await client.Account(Cancel)));
        Assert.EndsWith("- connect.sid=s%3Aabc", fake.Asked[^1]);
    }

    private const string Series = """
        {"id":7,"mediaType":"tv","name":"Hafenviertel","originalName":"Harbor","firstAirDate":"2024-03-01","posterPath":"/p.jpg","backdropPath":null,"voteAverage":7.5,
         "seasons":[{"seasonNumber":0,"episodeCount":3},{"seasonNumber":1,"episodeCount":8},{"seasonNumber":2,"episodeCount":6},{"seasonNumber":3,"episodeCount":6}],
         "mediaInfo":{"status":4,"seasons":[{"seasonNumber":1,"status":5},{"seasonNumber":2,"status":1}],"requests":[{"id":5,"status":1,"seasons":[{"seasonNumber":2,"status":1}]}]}}
        """;

    [Fact]
    public void ReadsTitles()
    {
        var show = SeerrClient.Read(JsonNode.Parse(Series), null)!;
        Assert.Equal((7, false, "Hafenviertel", "Harbor", 2024, "https://image.tmdb.org/t/p/w500/p.jpg", null, WishState.Partly, 5), (show.TmdbId, show.IsMovie, show.Title, show.OtherTitle, show.Year, show.Poster, show.Backdrop, show.State, show.RequestId));
        Assert.Equal([new WishSeason(1, 8, WishState.Available), new WishSeason(2, 6, WishState.Pending), new WishSeason(3, 6, WishState.None)], show.Seasons);
        Assert.True(show.IsOpen);
        Assert.Null(SeerrClient.Read(JsonNode.Parse("""{"id":3,"mediaType":"person","name":"Theo"}"""), null));
        Assert.Null(SeerrClient.Read(JsonNode.Parse("""{"mediaType":"movie"}"""), null));
        // Einzelheiten kommen ohne „mediaType“.
        Assert.True(SeerrClient.Read(JsonNode.Parse("""{"id":9,"title":"Nordlicht","releaseDate":""}"""), true) is { IsMovie: true, Year: null, State: WishState.None });
    }

    [Theory]
    [InlineData(null, null, WishState.None)]
    [InlineData(1, null, WishState.None)]
    [InlineData(2, 1, WishState.Pending)]
    [InlineData(3, 2, WishState.Searching)]
    [InlineData(1, 3, WishState.Declined)]
    [InlineData(3, 4, WishState.Failed)]
    [InlineData(4, 2, WishState.Partly)]
    [InlineData(5, 5, WishState.Available)]
    [InlineData(7, null, WishState.None)]
    public void KnowsTheState(int? media, int? request, WishState expected) => Assert.Equal(expected, SeerrClient.StateOf(media, request, null));

    [Fact]
    public async Task ListsRequestsWithProgress()
    {
        var fake = new Fake((request, _) => request.RequestUri!.AbsolutePath switch
        {
            "/api/v1/request" => (200, """
                {"results":[{"id":1,"type":"movie","status":2,"requestedBy":{"displayName":"Theo"},"media":{"tmdbId":9,"status":3,"downloadStatus":[{"size":1000,"sizeLeft":250,"timeLeft":"00:09:30"}]}},
                            {"id":2,"type":"tv","status":1,"media":{"tmdbId":7,"status":2}},{"id":3,"type":"movie","status":2,"media":{"tmdbId":404,"status":3}}]}
                """, null),
            "/api/v1/movie/9" => (200, """{"id":9,"title":"Nordlicht"}""", null),
            "/api/v1/tv/7" => (200, Series, null),
            _ => (404, "{}", null),
        });
        var found = await new SeerrClient(new Uri("http://nas"), "k", http: new HttpClient(fake)).Requests(cancel: Cancel);
        Assert.Equal(["Nordlicht", "Hafenviertel"], found.Select(item => item.Title));
        Assert.Equal((WishState.Loading, 0.75, 10, "Theo", 1), (found[0].State, found[0].Progress, found[0].MinutesLeft, found[0].By, found[0].RequestId));
        Assert.Equal(WishState.Pending, found[1].State);
    }

    [Fact]
    public async Task Wishes()
    {
        List<string?> sent = [];
        var answer = (201, """{"status":2,"media":{"status":3}}""");
        var client = new SeerrClient(new Uri("http://nas"), "k", http: new HttpClient(new Fake((_, body) =>
        {
            sent.Add(body);
            return (answer.Item1, answer.Item2, null);
        })));
        var movie = new WishItem { TmdbId = 9, IsMovie = true, Title = "Nordlicht" };
        Assert.Equal(WishState.Searching, await client.Request(movie, cancel: Cancel));
        await client.Request(new WishItem { TmdbId = 7, Title = "Hafenviertel" }, cancel: Cancel);
        await client.Request(new WishItem { TmdbId = 7, Title = "Hafenviertel" }, [2, 3], Cancel);
        Assert.Equal(["""{"mediaType":"movie","mediaId":9}""", """{"mediaType":"tv","mediaId":7,"seasons":"all"}""", """{"mediaType":"tv","mediaId":7,"seasons":[2,3]}"""], sent);
        foreach (var (status, text, expected) in new[]
        {
            (409, "{}", "schon gewünscht"), (202, "{}", "schon alles da"), (403, """{"message":"Movie Quota exceeded."}""", "Kontingent"), (403, """{"message":"invalid csrf token"}""", "CSRF"),
            (403, """{"error":"You do not have permission to access this endpoint"}""", "nicht mehr an"), (403, """{"message":"You do not have permission to make movie requests."}""", "nichts wünschen"), (500, "", "500"),
        })
        {
            answer = (status, text);
            Assert.Contains(expected, (await Assert.ThrowsAsync<WishException>(() => client.Request(movie, cancel: Cancel))).Message);
        }
    }

    [Fact]
    public async Task AddsToRadarr()
    {
        JsonNode? sent = null;
        var fake = new Fake((request, body) =>
        {
            switch (request.Method.Method, request.RequestUri!.AbsolutePath)
            {
                case ("GET", "/radarr/api/v3/movie/lookup/tmdb"): return (200, """{"title":"Nordlicht","tmdbId":9,"year":2025,"titleSlug":"9","images":[]}""", null);
                case ("POST", "/radarr/api/v3/movie"): sent = JsonNode.Parse(body!); return (201, "{}", null);
                default: return (404, "{}", null);
            }
        });
        await new RadarrClient(new Uri("http://nas/radarr"), "k", new HttpClient(fake)).Add(9, 4, "/filme", Cancel);
        Assert.Equal((4, "/filme", true, true, 9), (sent!["qualityProfileId"]!.GetValue<int>(), sent["rootFolderPath"]!.GetValue<string>(), sent["monitored"]!.GetValue<bool>(), sent["addOptions"]!["searchForMovie"]!.GetValue<bool>(), sent["tmdbId"]!.GetValue<int>()));
    }

    [Fact]
    public async Task ReadsRadarr()
    {
        var fake = new Fake((request, _) => request.RequestUri!.AbsolutePath == "/api/v3/queue"
            ? (200, """{"records":[{"size":2000,"sizeleft":500,"timeleft":"01:00:01","status":"downloading","movie":{"id":3,"tmdbId":9,"title":"Nordlicht","images":[{"coverType":"poster","remoteUrl":"https://image.tmdb.org/x.jpg"}]}},{"size":1,"movie":null},{"size":0,"trackedDownloadStatus":"error","movie":{"id":4,"tmdbId":8,"title":"Salzwind"}}]}""", null)
            : (200, """[{"tmdbId":9,"title":"Nordlicht","id":3,"hasFile":true,"ratings":{"tmdb":{"value":7.1}}},{"tmdbId":8,"title":"Salzwind","id":0},{"title":"Ohne Nummer"},{"tmdbId":5,"title":"Offen","id":6,"hasFile":false}]""", null));
        var client = new RadarrClient(new Uri("http://nas"), "k", new HttpClient(fake));
        var queue = await client.Queue(Cancel);
        Assert.Equal((2, 0.75, 61, WishState.Loading, "https://image.tmdb.org/x.jpg"), (queue.Count, queue[0].Progress, queue[0].MinutesLeft, queue[0].State, queue[0].Poster));
        Assert.Equal((WishState.Failed, null), (queue[1].State, queue[1].Progress));
        Assert.Equal([WishState.Available, WishState.None, WishState.Searching], (await client.Search("nord", Cancel)).Select(item => item.State));
        Assert.Contains("http://nas/api/v3/movie/lookup?term=nord k -", fake.Asked[^1]);
    }

    // Sonarr

    private const string NewShow = """{"title":"Harbor","tvdbId":70,"tmdbId":7,"year":2024,"monitored":true,"genres":["Drama"],"seasons":[{"seasonNumber":0,"monitored":false},{"seasonNumber":1,"monitored":true},{"seasonNumber":2,"monitored":true}]}""";
    private const string OldShow = """
        {"id":3,"title":"Harbor","tvdbId":70,"tmdbId":7,"monitored":true,"path":"/serien/Harbor","qualityProfileId":1,"seasons":[{"seasonNumber":0,"monitored":false},
         {"seasonNumber":1,"monitored":true,"statistics":{"episodeFileCount":8,"totalEpisodeCount":8}},{"seasonNumber":2,"monitored":true,"statistics":{"episodeFileCount":2,"totalEpisodeCount":6}},
         {"seasonNumber":3,"monitored":false,"statistics":{"episodeFileCount":0,"totalEpisodeCount":6}},{"seasonNumber":4,"monitored":true,"statistics":{"episodeFileCount":0,"totalEpisodeCount":0}}]}
        """;

    private static (SonarrClient Client, List<(string What, JsonNode? Body)> Sent) Sonarr(params (string Path, string Text)[] answers)
    {
        List<(string, JsonNode?)> sent = [];
        return (new SonarrClient(new Uri("http://nas/sonarr"), "k", new HttpClient(new Fake((request, body) =>
        {
            var path = request.RequestUri!.PathAndQuery.Replace("/sonarr/api/v3", "");
            if (request.Method != HttpMethod.Get)
            {
                sent.Add(($"{request.Method} {path}", JsonNode.Parse(body!)));
                return (201, "{}", null);
            }
            return answers.FirstOrDefault(answer => answer.Path == path) is { Text: { } text } ? (200, text, null) : (200, "[]", null);
        }))), sent);
    }

    private static string Seasons(JsonNode? show) => string.Join(" ", show!["seasons"]!.AsArray().Select(season => $"{season!["seasonNumber"]}{(season["monitored"]!.GetValue<bool>() ? "+" : "-")}"));

    [Fact]
    public async Task AddsToSonarr()
    {
        var item = new WishItem { TmdbId = 7, Title = "Hafenviertel" };
        var (client, sent) = Sonarr(("/series/lookup?term=tmdb:7", $"[{NewShow}]"));
        await client.Add(item, null, 4, "/serien", "/anime", Cancel);
        await client.Add(item, [2], 4, "/serien", "/anime", Cancel);
        Assert.Equal(["POST /series", "POST /series"], sent.Select(entry => entry.What));
        var (all, one) = (sent[0].Body!, sent[1].Body!);
        Assert.Equal(("0- 1+ 2+", "0- 1- 2+", "all", "none"), (Seasons(all), Seasons(one), all["monitorNewItems"]!.ToString(), one["monitorNewItems"]!.ToString()));
        Assert.Equal((4, "/serien", 70, true, true, null), (all["qualityProfileId"]!.GetValue<int>(), all["rootFolderPath"]!.ToString(), all["tvdbId"]!.GetValue<int>(), all["monitored"]!.GetValue<bool>(), all["addOptions"]!["searchForMissingEpisodes"]!.GetValue<bool>(), all["seriesType"]));
        Assert.Contains("zählt die Staffeln", (await Assert.ThrowsAsync<WishException>(() => client.Add(item, [9], 4, "/serien", null, Cancel))).Message);
    }

    [Fact]
    public async Task AnimeGetsItsOwnFolder()
    {
        var (client, sent) = Sonarr(("/series/lookup?term=tvdb:70", $"[{NewShow.Replace("Drama", "Anime")}]"));
        var item = new WishItem { TmdbId = 0, TvdbId = 70, Title = "Harbor" };
        await client.Add(item, null, 1, "/serien", "/anime", Cancel);
        await client.Add(item, null, 1, "/serien", null, Cancel);
        Assert.Equal([("/anime", "anime"), ("/serien", "anime")], sent.Select(entry => (entry.Body!["rootFolderPath"]!.ToString(), entry.Body["seriesType"]!.ToString())));
    }

    /// <summary>Steht die Serie schon in Sonarr, kommen nur Staffeln dazu. Abgeschaltete Folgen darin gehen wieder an.</summary>
    [Fact]
    public async Task AddsSeasonsToAKnownShow()
    {
        var (client, sent) = Sonarr(("/series?tvdbId=70", $"[{OldShow}]"), ("/episode?seriesId=3", """
            [{"id":21,"seasonNumber":2,"hasFile":true,"monitored":false},{"id":22,"seasonNumber":2,"hasFile":false,"monitored":false},{"id":23,"seasonNumber":2,"hasFile":false,"monitored":true},{"id":11,"seasonNumber":1,"hasFile":false,"monitored":false}]
            """));
        var item = new WishItem { TmdbId = 7, TvdbId = 70, Title = "Hafenviertel" };
        await client.Add(item, [2], 4, "/serien", null, Cancel);
        Assert.Equal(["PUT /series/3", "PUT /episode/monitor", "POST /command"], sent.Select(entry => entry.What));
        Assert.Equal(("0- 1+ 2+ 3- 4+", 1, "/serien/Harbor", """{"episodeIds":[22],"monitored":true}""", """{"name":"MissingEpisodeSearch","seriesId":3}"""),
            (Seasons(sent[0].Body), sent[0].Body!["qualityProfileId"]!.GetValue<int>(), sent[0].Body!["path"]!.ToString(), sent[1].Body!.ToJsonString(), sent[2].Body!.ToJsonString()));
        sent.Clear();
        await client.Add(item, null, 4, "/serien", null, Cancel);
        Assert.Equal("0- 1+ 2+ 3+ 4+", Seasons(sent[0].Body));
    }

    [Fact]
    public async Task ReadsSonarr()
    {
        var (client, _) = Sonarr(("/series/lookup?term=harbor", """[{"id":3,"title":"Harbor","tvdbId":70},{"title":"Neu","tvdbId":71,"tmdbId":0,"ratings":{"value":8.1},"remotePoster":"https://a.example/p.jpg","seasons":[{"seasonNumber":1,"monitored":true}]},{"title":"Ohne Nummer"}]"""), ("/series/3", OldShow),
            ("/queue?page=1&pageSize=200&includeSeries=true", $$$"""
                {"records":[{"id":1,"downloadId":"A","size":4000,"sizeleft":1000,"timeleft":"00:05:00","status":"downloading","series":{{{OldShow}}}},{"id":2,"downloadId":"A","size":4000,"sizeleft":1000,"timeleft":"00:05:00","status":"downloading","series":{{{OldShow}}}},
                            {"id":3,"downloadId":"B","size":4000,"sizeleft":3000,"timeleft":"00:20:00","status":"downloading","series":{{{OldShow}}}},{"id":4,"downloadId":"C","size":9000,"sizeleft":9000,"status":"failed","series":{{{OldShow}}}},
                            {"id":5,"trackedDownloadStatus":"error","size":10,"sizeleft":10,"series":{"id":9,"title":"Klemmt","tvdbId":90}},{"id":6}]}
                """));
        var found = await client.Search("harbor", Cancel);
        Assert.Equal([("serie-7", WishState.Partly), ("serie-tvdb-71", WishState.None)], found.Select(item => (item.Key, item.State)));
        Assert.Equal([new WishSeason(1, 8, WishState.Available), new WishSeason(2, 6, WishState.Partly), new WishSeason(3, 6, WishState.None), new WishSeason(4, 0, WishState.Searching)], found[0].Seasons);
        Assert.Equal((8.1, "https://a.example/p.jpg", WishState.None), (found[1].Rating, found[1].Poster, found[1].Seasons[0].State));
        var queue = await client.Queue(Cancel);
        Assert.Equal([("serie-7", WishState.Loading, 0.5, 20), ("serie-tvdb-90", WishState.Failed, null, null)], queue.Select(item => (item.Key, item.State, item.Progress, item.MinutesLeft)));
        Assert.True(queue[0].Matches(new WishItem { TmdbId = 0, TvdbId = 70, Title = "" }) && !queue[0].Matches(new WishItem { TmdbId = 8, Title = "" }) && !queue[0].Matches(new WishItem { TmdbId = 7, IsMovie = true, Title = "" }));
    }

    /// <summary>Kennt Sonarr die Nummer bei TMDB nicht, sucht es nach dem Namen. Ein fremder Titel darf dabei nicht durchrutschen.</summary>
    [Fact]
    public async Task FindsShowsByName()
    {
        var (client, _) = Sonarr(("/series/lookup?term=Harbor", """[{"title":"Harbor","tvdbId":69,"tmdbId":5,"year":2024},{"title":"Harbor","tvdbId":70,"year":2024},{"title":"Harbor","tvdbId":71,"year":1999}]"""));
        var item = new WishItem { TmdbId = 7, Title = "Hafenviertel", OtherTitle = "Harbor", Year = 2024 };
        Assert.Equal(70, (await client.Show(item, Cancel))?.TvdbId);
        Assert.Null(await client.Show(item with { Year = 2010 }, Cancel));
    }

    [Fact]
    public void KnowsWhatIsStillOpen()
    {
        WishItem Show(WishState state, params WishState[] seasons) => new() { TmdbId = 1, Title = "", State = state, Seasons = [.. seasons.Select((season, index) => new WishSeason(index + 1, 8, season))] };
        Assert.True(Show(WishState.Searching, WishState.Searching, WishState.None).IsOpen);
        Assert.False(Show(WishState.Searching, WishState.Searching, WishState.Available).IsOpen);
        Assert.False(Show(WishState.Available, WishState.Available, WishState.None).IsOpen);
        Assert.True(Show(WishState.Partly).IsOpen);
        Assert.False((Show(WishState.Partly) with { IsMovie = true }).IsOpen);
    }
}
