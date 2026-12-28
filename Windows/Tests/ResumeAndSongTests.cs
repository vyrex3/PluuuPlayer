using System.Net;
using System.Text.Json.Nodes;
using PluuuPlayer.Trackers;
using Xunit;

namespace PluuuPlayer.Tests;

public class ResumeAndSongTests
{
    // Weiterschauen

    [Fact]
    public void TraktPositions()
    {
        var movie = TrackerClient.PausedTrakt(JsonNode.Parse("""
            {"progress":45.32,"paused_at":"2026-12-27T20:15:00.000Z","id":1,"type":"movie","movie":{"title":"Salzwind","year":2024,"ids":{"trakt":5,"imdb":"tt5","tmdb":55}}}
            """))!;
        Assert.Equal(("Salzwind", true, 45.32, (int?)null), (movie.Item.Title, movie.Item.IsMovie, movie.Progress, movie.Number));
        Assert.Equal("55", movie.Item.Ids["tmdb"]);
        var episode = TrackerClient.PausedTrakt(JsonNode.Parse("""
            {"progress":10,"paused_at":"2026-12-28T20:15:00.000Z","id":2,"type":"episode","episode":{"season":2,"number":7,"title":"Ebbe","ids":{"trakt":9}},
             "show":{"title":"Hafenviertel","year":2025,"ids":{"trakt":6,"tvdb":66}}}
            """))!;
        Assert.Equal(("Hafenviertel", false, 2, 7), (episode.Item.Title, episode.Item.IsMovie, episode.Season, episode.Number));
        Assert.Null(TrackerClient.PausedTrakt(JsonNode.Parse("""{"progress":10,"type":"movie","movie":{"title":"Ohne Zeit","ids":{"trakt":5}}}""")));
    }

    [Fact]
    public void SimklCountsAnimeLikeTvdb()
    {
        var anime = TrackerClient.PausedSimkl(JsonNode.Parse("""
            {"id":3,"progress":42.2,"paused_at":"2026-12-28T10:00:00Z","type":"episode","episode":{"season":1,"number":27,"tvdb_season":2,"tvdb_number":3},
             "anime":{"title":"Sternenpostamt","year":2024,"ids":{"simkl":8,"tvdb":88}}}
            """))!;
        Assert.Equal((DiscoverKind.Anime, 2, 3), (anime.Item.Kind, anime.Season, anime.Number));
        var movie = TrackerClient.PausedSimkl(JsonNode.Parse(
            """{"progress":75,"paused_at":"2026-12-28T10:00:00Z","type":"movie","movie":{"title":"Neonregen","year":2023,"ids":{"simkl":4,"imdb":"tt4"}}}"""))!;
        Assert.True(movie.Item.IsMovie);
    }

    [Fact]
    public void WeTrakrPositions()
    {
        var movie = TrackerClient.PausedWeTrakr(JsonNode.Parse("""
            {"type":"movie","id":126,"title":"Salzwind","release_date":"2024-05-01T00:00:00.000Z","ids":{"tmdb":55},
             "playback":{"status":"paused","progress_percent":7,"runtime_seconds":5880,"tracked_at":"2026-08-15T21:31:34.956Z"}}
            """))!;
        Assert.Equal((true, 7), (movie.Item.IsMovie, movie.Progress));
        var episode = TrackerClient.PausedWeTrakr(JsonNode.Parse("""
            {"type":"episode","id":174658,"season_number":1,"number":4,"title":"Ebbe","show":{"id":77,"title":"Hafenviertel","ids":{"tvdb":66}},
             "playback":{"status":"playing","progress_percent":61,"tracked_at":"2026-08-16T21:31:34.956Z"}}
            """))!;
        Assert.Equal(("Hafenviertel", false, 1, 4, "66"), (episode.Item.Title, episode.Item.IsMovie, episode.Season, episode.Number, episode.Item.Ids["tvdb"]));
        Assert.Null(TrackerClient.PausedWeTrakr(JsonNode.Parse("""{"type":"movie","id":1,"title":"Ohne Stelle","ids":{}}""")));
    }

    [Theory]
    [InlineData(50, 3600d, 1800d)]
    [InlineData(0.2, 3600d, null)]
    [InlineData(99, 3600d, null)]
    [InlineData(50, null, null)]
    public void PositionInSeconds(double progress, double? runtime, double? expected) => Assert.Equal(expected, PausedTitle.Seconds(progress, runtime));

    private sealed class Answer(params string[] texts) : HttpMessageHandler
    {
        public List<HttpRequestMessage> Requests { get; } = [];
        public string Body { get; private set; } = "";

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel)
        {
            Requests.Add(request);
            if (request.Content is not null) Body = await request.Content.ReadAsStringAsync(cancel);
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(texts[Math.Min(Requests.Count, texts.Length) - 1]) };
        }
    }

    [Fact]
    public async Task NewestPositionComesFirst()
    {
        var answer = new Answer("""
            [{"type":"movie","id":1,"title":"Alt","ids":{"tmdb":1},"release_date":"2020-01-01","playback":{"progress_percent":10,"tracked_at":"2026-01-01T00:00:00Z"}}]
            """, """
            [{"type":"episode","season_number":1,"number":2,"show":{"id":2,"title":"Neu","ids":{"tmdb":2}},"playback":{"progress_percent":20,"tracked_at":"2026-02-01T00:00:00Z"}}]
            """);
        var found = await new TrackerClient(TrackerService.WeTrakr, "id", "1", new HttpClient(answer)).Paused(new TrackerToken("t"), cancel: TestContext.Current.CancellationToken);
        Assert.Equal(2, found.Count);
        Assert.True(found[0].At > found[1].At);
        Assert.Equal("Bearer t", answer.Requests[0].Headers.Authorization?.ToString());
        Assert.Empty(await new TrackerClient(TrackerService.AniList, "id", "1", new HttpClient(answer)).Paused(new TrackerToken("t"), cancel: TestContext.Current.CancellationToken));
    }

    // Liederkennung

    private static byte[] Tone(int count = 8000) => SongFinder.Wav([.. Enumerable.Range(0, count).Select(index => (short)(8000 * Math.Sin(index * 0.2)))], 16000);

    [Fact]
    public async Task SongIsSentAsFile()
    {
        var answer = new Answer("""
            {"status":"success","result":{"artist":"Imagine Dragons","title":"Warriors","album":"Warriors","release_date":"2014-09-18","song_link":"https://lis.tn/Warriors",
             "apple_music":{"artwork":{"url":"https://is2-ssl.mzstatic.com/a/{w}x{h}bb.jpeg"}}}}
            """);
        var song = await new SongFinder(" ", new HttpClient(answer)).Find(Tone(), TestContext.Current.CancellationToken);
        Assert.Equal(new Song("Warriors", "Imagine Dragons", "Warriors", 2014, "https://is2-ssl.mzstatic.com/a/300x300bb.jpeg", "https://lis.tn/Warriors"), song);
        Assert.Equal("https://api.audd.io/", answer.Requests[0].RequestUri?.AbsoluteUri);
        // Ohne eigenen Schlüssel gilt der öffentliche zum Ausprobieren.
        Assert.Contains("test", answer.Body);
        Assert.Contains("ton.wav", answer.Body);
    }

    [Theory]
    [InlineData("""{"status":"success","result":null}""", SongFailure.Unknown)]
    [InlineData("""{"status":"error","error":{"error_code":900,"error_message":"x"}}""", SongFailure.InvalidKey)]
    [InlineData("""{"status":"error","error":{"error_code":901,"error_message":"x"}}""", SongFailure.LimitReached)]
    [InlineData("""{"status":"error","error":{"error_code":300,"error_message":"x"}}""", SongFailure.NoSound)]
    [InlineData("<html>", SongFailure.Failed)]
    [InlineData("[]", SongFailure.Failed)]
    public void SongFailures(string json, SongFailure expected) => Assert.Equal(expected, Assert.Throws<SongException>(() => SongFinder.Read(json)).Failure);

    [Fact]
    public void OnlySecureLinksAreKept()
    {
        var song = SongFinder.Read("""{"status":"success","result":{"title":"A","artist":"B","release_date":"0000-00-00","song_link":"javascript:alert(1)","spotify":{"album":{"images":[{"url":"http://i.example/a.jpg"}]}}}}""");
        Assert.Equal(new Song("A", "B"), song);
    }

    [Fact]
    public async Task SilenceStaysHere()
    {
        var answer = new Answer("{}");
        var error = await Assert.ThrowsAsync<SongException>(() => new SongFinder("", new HttpClient(answer)).Find(SongFinder.Wav(new short[20000], 16000), TestContext.Current.CancellationToken));
        Assert.Equal(SongFailure.NoSound, error.Failure);
        Assert.Empty(answer.Requests);
    }

    [Fact]
    public void WavHeader()
    {
        var wav = SongFinder.Wav([1, -2], 16000);
        Assert.Equal(48, wav.Length);
        Assert.Equal("524946462800000057415645666D74201000000001000100803E0000007D00000200100064617461040000000100FEFF", Convert.ToHexString(wav));
    }
}
