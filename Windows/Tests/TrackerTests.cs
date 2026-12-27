using System.Text.Json;
using System.Text.Json.Nodes;
using PluuuPlayer.Trackers;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Dieselben Prüfungen wie in JellyfinKit/Tests/TrackerTests.swift.</summary>
public class TrackerTests
{
    private static readonly TrackerToken Token = new("abc");
    private static readonly TrackedItem Movie = new(
        "Nordlicht", 2025, new Dictionary<string, string> { ["imdb"] = "tt1", ["tmdb"] = "7", ["tvdb"] = "x" }, null, false);
    private static readonly TrackedItem Episode = new(
        "Orbit Neun", 2024, new Dictionary<string, string> { ["tvdb"] = "9" },
        new TrackedEpisode(2, 3, new Dictionary<string, string> { ["tvdb"] = "99" }), true);

    private static TrackerClient Client(TrackerService service) => new(service, " id ", "1");

    private static async Task HasBody(string expected, HttpRequestMessage request)
    {
        var body = await request.Content!.ReadAsStringAsync(TestContext.Current.CancellationToken);
        Assert.True(JsonNode.DeepEquals(JsonNode.Parse(expected), JsonNode.Parse(body)), body);
    }

    [Fact]
    public async Task TraktMovie()
    {
        var request = Client(TrackerService.Trakt).ScrobbleRequest(TrackingEvent.Stop, Movie, 85.126, Token);
        Assert.Equal("https://api.trakt.tv/scrobble/stop", request.RequestUri!.AbsoluteUri);
        Assert.Equal(["id"], request.Headers.GetValues("trakt-api-key"));
        Assert.Equal("Bearer abc", request.Headers.Authorization!.ToString());
        await HasBody("""{"progress":85.13,"movie":{"title":"Nordlicht","year":2025,"ids":{"imdb":"tt1","tmdb":7}}}""", request);
    }

    [Fact]
    public async Task EpisodeBodies()
    {
        await HasBody("""
            {"progress":0,"show":{"title":"Orbit Neun","year":2024,"ids":{"tvdb":9}},"episode":{"season":2,"number":3,"ids":{"tvdb":99}}}
            """, Client(TrackerService.Trakt).ScrobbleRequest(TrackingEvent.Start, Episode, 0, Token));
        var simkl = Client(TrackerService.Simkl).ScrobbleRequest(TrackingEvent.Start, Episode, 0, Token);
        Assert.Equal("https://api.simkl.com/scrobble/start?client_id=id&app-name=pluuu-player&app-version=1", simkl.RequestUri!.AbsoluteUri);
        await HasBody("""{"progress":0,"anime":{"title":"Orbit Neun","year":2024,"ids":{"tvdb":9}},"episode":{"season":2,"number":3}}""", simkl);
    }

    [Fact]
    public async Task WeTrakrEpisode()
    {
        var request = Client(TrackerService.WeTrakr).ScrobbleRequest(TrackingEvent.Pause, Episode, 50, Token);
        Assert.Equal("https://api.wetrakr.com/scrobble/pause", request.RequestUri!.AbsoluteUri);
        Assert.Equal(["id"], request.Headers.GetValues("wetrakr-api-key"));
        Assert.False(request.Headers.Contains("trakt-api-key"));
        await HasBody("""{"progress":50,"show":{"title":"Orbit Neun","year":2024,"ids":{"tvdb":9}},"episode":{"season":2,"number":3}}""", request);
    }

    [Theory]
    [InlineData(TrackerService.Trakt, 400, "", "Pending", null)]
    [InlineData(TrackerService.Trakt, 429, "", "SlowDown", null)]
    [InlineData(TrackerService.Trakt, 418, "", "Failed", TrackerFailure.Denied)]
    [InlineData(TrackerService.Trakt, 410, "", "Failed", TrackerFailure.Expired)]
    [InlineData(TrackerService.WeTrakr, 400, """{"error":"authorization_pending"}""", "Pending", null)]
    [InlineData(TrackerService.WeTrakr, 400, """{"error":"invalid_request"}""", "Failed", TrackerFailure.Http)]
    [InlineData(TrackerService.Simkl, 400, """{"error":"authorization_pending"}""", "Pending", null)]
    [InlineData(TrackerService.Simkl, 400, """{"error":"slow_down"}""", "SlowDown", null)]
    [InlineData(TrackerService.Simkl, 401, """{"error":"invalid_client"}""", "Failed", TrackerFailure.NotRegistered)]
    [InlineData(TrackerService.Simkl, 503, "", "Pending", null)]
    public void ApprovalStates(TrackerService service, int status, string json, string state, TrackerFailure? failure)
    {
        var found = TrackerClient.Approval(service, status, json);
        Assert.Equal((state, failure), (found.State.ToString(), found.Failure));
    }

    [Fact]
    public void CallbackValues()
    {
        Assert.Equal("t.k", TrackerClient.CallbackValues("pluuuplayer://anilist#access_token=t.k&expires_in=60")["access_token"]);
        Assert.Equal("t.k", TrackerClient.CallbackValues("pluuuplayer://anilist/#access_token=t.k&expires_in=60")["access_token"]);
        Assert.Equal(new() { ["code"] = "c", ["state"] = "s" }, TrackerClient.CallbackValues("pluuuplayer://myanimelist?code=c&state=s"));
    }

    [Fact]
    public void MyAnimeListAuthorizationUsesPlainChallenge()
    {
        var verifier = TrackerClient.MakeVerifier();
        Assert.InRange(verifier.Length, 43, 128);
        var url = Client(TrackerService.MyAnimeList).AuthorizationUrl(verifier, "s").AbsoluteUri;
        Assert.Contains("code_challenge=" + verifier, url);
        Assert.Contains("redirect_uri=pluuuplayer%3A%2F%2Fmyanimelist", url);
    }

    [Fact]
    public async Task FormEncoding()
    {
        var request = Client(TrackerService.Simkl).FormRequest("https://example.com", ("scope", "media:read media:write"), ("a", "b+c&d"));
        Assert.Equal("scope=media%3Aread%20media%3Awrite&a=b%2Bc%26d", await request.Content!.ReadAsStringAsync(TestContext.Current.CancellationToken));
    }

    [Theory]
    [InlineData("Orbit Neun Season 2", 2)]
    [InlineData("Orbit Neun 3rd Season", 3)]
    [InlineData("Mob Psycho 100 II", 2)]
    [InlineData("Mob Psycho 100", null)]
    [InlineData("86", null)]
    public void SeasonNumbers(string title, int? expected) => Assert.Equal(expected, AnimeMatcher.SeasonNumber(title));

    [Fact]
    public void AnimeMatchIsExact()
    {
        var entries = JsonSerializer.Deserialize<List<AnimeEntry>>("""
            [{"id":1,"format":"MOVIE","title":{"romaji":"Kimi no Sora"}},
             {"id":2,"format":"TV","title":{"romaji":"Kimi no Sora 2"}},
             {"id":3,"format":"TV","title":{"romaji":"Kimi no Sora","english":"Your Sky!"},"synonyms":["Dein Himmel"],
              "relations":{"edges":[{"relationType":"SEQUEL","node":{"id":9,"type":"ANIME","format":"MOVIE"}},
               {"relationType":"SEQUEL","node":{"id":2,"type":"ANIME","format":"TV"}}]}}]
            """, new JsonSerializerOptions { PropertyNameCaseInsensitive = true })!;
        Assert.Equal(3, AnimeMatcher.ExactMatch("your sky", false, entries)?.Id);
        Assert.Equal(1, AnimeMatcher.ExactMatch("Kimi no Sora", true, entries)?.Id);
        Assert.Null(AnimeMatcher.ExactMatch("Kimi", false, entries));
        Assert.Equal(2, entries[2].SequelId);
    }

    [Fact]
    public void TokenRefreshesEarly()
    {
        var now = DateTimeOffset.UnixEpoch;
        Assert.True(new TrackerToken("a", ExpiresAt: now.AddSeconds(600)).NeedsRefresh(now));
        Assert.False(new TrackerToken("a", ExpiresAt: now.AddSeconds(7200)).NeedsRefresh(now));
        Assert.False(new TrackerToken("a").NeedsRefresh(now));
    }
}
