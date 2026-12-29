using System.Net;
using PluuuPlayer.Trackers;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Cover für die Anzeige in Discord.</summary>
public class PosterTests
{
    private sealed class Fake(Func<HttpRequestMessage, (HttpStatusCode, string, string)> answer) : HttpMessageHandler
    {
        public List<string> Asked { get; } = [];

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel)
        {
            Asked.Add(request.RequestUri!.Host);
            var (status, type, body) = answer(request);
            return Task.FromResult(new HttpResponseMessage(status) { Content = new StringContent(body, System.Text.Encoding.UTF8, type) });
        }
    }

    private static Dictionary<string, string> Ids(params (string, string)[] ids) => ids.ToDictionary(id => id.Item1, id => id.Item2);

    [Fact]
    public void AsksOnlyWhoCanKnow()
    {
        var finder = new PosterFinder("1", "schluessel");
        Assert.Equal(["trakt", "tvmaze", "metahub"], finder.Ways(false, false, Ids(("imdb", "tt1"), ("tmdb", "2"))));
        Assert.Equal(["trakt", "metahub"], finder.Ways(true, false, Ids(("imdb", "tt1"))));
        Assert.Equal(["anilist"], finder.Ways(false, true, Ids()));
        Assert.Empty(finder.Ways(true, false, Ids(("tvdb", "4"))));
        Assert.Equal(["metahub"], new PosterFinder("1").Ways(true, false, Ids(("imdb", "tt1"), ("tmdb", "2"))));
        Assert.True(PosterFinder.IsUsable("https://a.b/c.jpg"));
        Assert.False(PosterFinder.IsUsable("http://192.168.1.5:8096/Items/1/Images/Primary"));
        Assert.False(PosterFinder.IsUsable("https://a.b/" + new string('c', 300)));
    }

    [Fact]
    public async Task FallsBackToTheNext()
    {
        var fake = new Fake(request => request.RequestUri!.Host switch
        {
            "api.trakt.tv" => (HttpStatusCode.OK, "application/json", """[{"type":"show","show":{"title":"X","images":{"poster":[]}}}]"""),
            "api.tvmaze.com" => (HttpStatusCode.NotFound, "text/plain", ""),
            _ => (HttpStatusCode.OK, "image/jpeg", "bild"),
        });
        var found = await new PosterFinder("1", "k", new HttpClient(fake)).Find("X", false, false, Ids(("imdb", "tt7"), ("tmdb", "2")), TestContext.Current.CancellationToken);
        Assert.Equal("https://images.metahub.space/poster/medium/tt7/img", found);
        Assert.Equal(["api.trakt.tv", "api.tvmaze.com", "images.metahub.space"], fake.Asked);
    }

    [Fact]
    public async Task ReadsTraktAndAniList()
    {
        var fake = new Fake(request => request.RequestUri!.Host == "api.trakt.tv" ? (HttpStatusCode.OK, "application/json", """[{"type":"movie","movie":{"images":{"poster":["media.trakt.tv/p.webp"]}}}]""")
            : (HttpStatusCode.OK, "application/json", """{"data":{"Page":{"media":[{"id":3,"title":{"romaji":"Fuchsfeuer"},"coverImage":{"extraLarge":"https://s4.anilist.co/x.jpg"}}]}}}"""));
        var finder = new PosterFinder("1", "k", new HttpClient(fake));
        Assert.Equal("https://media.trakt.tv/p.webp", await finder.Find("Y", true, false, Ids(("tmdb", "5")), TestContext.Current.CancellationToken));
        Assert.Equal("https://s4.anilist.co/x.jpg", await finder.Find("Fuchsfeuer", false, true, Ids(), TestContext.Current.CancellationToken));
        Assert.Null(await finder.Find("Unbekannt", false, true, Ids(), TestContext.Current.CancellationToken));
    }
}
