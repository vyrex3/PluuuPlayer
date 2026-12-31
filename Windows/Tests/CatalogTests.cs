using System.Collections.Concurrent;
using System.Net;
using PluuuPlayer.Core;
using PluuuPlayer.JellyfinKit;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>„Erweiterte Suche &amp; Entdecken“ mit nachgespielter Servererweiterung.</summary>
public class CatalogTests
{
    /// <summary>Beantwortet der Reihe nach. Die letzte Antwort zu einem Weg gilt weiter.</summary>
    private sealed class Extension : HttpMessageHandler
    {
        public readonly ConcurrentQueue<string> Asked = new();
        public readonly ConcurrentDictionary<string, Queue<(string Text, HttpStatusCode Status)>> Answers = [];
        public string? Token;

        public Extension()
        {
            Answer("GET capabilities", """{"name":"pluuu-entdecken","version":1}""");
            Answer("GET discover", """{"rows":[{"id":"beliebt","title":"Aktuell beliebt"},{"id":"leer","title":"Leer"}]}""");
            Answer("GET discover/beliebt", """{"items":[{"type":"tv","tmdbId":1399,"title":"Game of Thrones","year":2011}],"hasMore":true}""");
            Answer("GET discover/leer", """{"items":[],"hasMore":false}""");
        }

        public void Answer(string key, string text, HttpStatusCode status = HttpStatusCode.OK) => Answers.GetOrAdd(key, _ => new()).Enqueue((text, status));
        public void Replace(string key, string text) => Answers[key] = new Queue<(string, HttpStatusCode)>([(text, HttpStatusCode.OK)]);
        public int Count(string start) => Asked.Count(line => line.StartsWith(start, StringComparison.Ordinal));

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel)
        {
            Token = request.Headers.GetValues("Authorization").First();
            var key = $"{request.Method} {request.RequestUri!.AbsolutePath["/api/v1/".Length..]}";
            Asked.Enqueue($"{key} {(request.Content is null ? "" : await request.Content.ReadAsStringAsync(cancel))}");
            await Task.Delay(5, cancel);
            if (!Answers.TryGetValue(key, out var answers)) return new HttpResponseMessage(HttpStatusCode.NotFound) { Content = new StringContent("""{"code":"unknown"}""") };
            lock (answers)
            {
                var (text, status) = answers.Count > 1 ? answers.Dequeue() : answers.Peek();
                return new HttpResponseMessage(status) { Content = new StringContent(text) };
            }
        }
    }

    private static readonly CatalogItem Thrones = new() { Type = "tv", TmdbId = 1399, TvdbId = 121361, Title = "Game of Thrones" };
    private readonly Extension _extension = new();
    private readonly FakeServer _server = new();
    private JellyfinClient? _client;

    private JellyfinClient Login(string user, string address = "https://server.example:8096") =>
        new(new Uri(address), new ClientInfo("Pluuu", "PC", "probe", "1"), new Credentials(user, user, $"token-{user}"), new HttpClient(_server, disposeHandler: false));

    private CatalogCenter Center() => new(() => _client, (client, address) => new CatalogClient(client, address, new HttpClient(_extension, disposeHandler: false)));

    [Theory(DisplayName = "Deutscher Ton wird an jeder Schreibweise erkannt")]
    [InlineData("de"), InlineData("deu"), InlineData("ger"), InlineData("German"), InlineData("Deutsch"), InlineData("de-DE"), InlineData("de-AT"), InlineData("de-CH")]
    public void GermanInAnySpelling(string language)
    {
        Assert.Equal("DE", VersionInfo.LanguageCode(language));
        AudioTrack[] tracks = [new(1, "eng", "eac3", null, 6, true), new(2, language, "eac3", null, 6, false, true), new(3, language, "ac3", null, 2), new(4, language, "eac3", null, 6)];
        Assert.Equal(4, AudioTrack.Better(null, "de", tracks));
    }

    [Fact(DisplayName = "Aus: keine einzige Anfrage")]
    public async Task OffMeansSilence()
    {
        _client = Login("aus" + Guid.NewGuid());
        var center = Center();
        Assert.False(center.IsOn);
        await center.Load();
        await center.Play(Thrones, 1, 1);
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => center.Search("Naruto", 1, TestContext.Current.CancellationToken));
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => center.Details(Thrones));
        Assert.Empty(_extension.Asked);
        Assert.Empty(center.Shelves);
    }

    [Fact(DisplayName = "Der Schalter gilt je Benutzer und Server und übersteht einen Neustart")]
    public async Task SwitchBelongsToTheAccount()
    {
        var user = "nela" + Guid.NewGuid();
        _client = Login(user);
        var center = Center();
        center.Set(true);
        await FakeServer.Until(() => center.Shelves.Count == 1);
        Assert.Equal(("beliebt", true), (center.Shelves[0].Id, center.IsReachable));
        Assert.Contains($"token-{user}", _extension.Token);
        Assert.True(Center().IsOn);
        _client = Login("theo" + Guid.NewGuid());
        center.Restart();
        Assert.False(center.IsOn);
        Assert.Empty(center.Shelves);
        _client = Login(user, "https://anderer.example:8096");
        Assert.False(center.IsOn);
        _client = Login(user);
        Assert.True(center.IsOn);
        center.Set(false);
        Assert.Empty(center.Shelves);
        Assert.False(Center().IsOn);
    }

    private CatalogCenter Ready()
    {
        _client = Login("spielt" + Guid.NewGuid());
        var center = Center();
        center.Set(true);
        return center;
    }

    [Fact(DisplayName = "Abspielen wartet und startet dann von selbst, ein Doppelklick ist ein Auftrag")]
    public async Task PlaysWhenReady()
    {
        var center = Ready();
        _extension.Answer("POST resolve", """{"requestId":"r1","status":"queued","retryAfter":1}""");
        _extension.Answer("GET resolve/r1", """{"requestId":"r1","status":"searching","retryAfter":1}""");
        _extension.Answer("GET resolve/r1", """{"requestId":"r1","status":"ready","itemId":"f25","isChecked":true}""");
        _server.Answer("GET /Items/f25", """{"Id":"f25","Name":"Folge 5","Type":"Episode"}""");
        List<string> texts = [];
        (CatalogItem, JellyfinItem Item, bool IsChecked)? found = null;
        center.Started += search => search.Changed += () => texts.Add(search.Text);
        center.Found += (item, playable, isChecked) => found = (item, playable, isChecked);
        var first = center.Play(Thrones, 2, 5);
        await center.Play(Thrones, 2, 5);
        await first;
        Assert.Equal(("f25", true), (found?.Item.Id, found?.IsChecked));
        Assert.Equal(1, _extension.Count("POST resolve"));
        Assert.Contains("\"season\":2,\"episode\":5", _extension.Asked.First(line => line.StartsWith("POST")));
        Assert.Contains("\"tvdbId\":121361", _extension.Asked.First(line => line.StartsWith("POST")));
        Assert.Contains("Suche passende Quelle …", texts);
        Assert.Equal(0, _extension.Count("DELETE"));

        // Danach kommt die nächste Folge, auch wenn Jellyfin sie noch nicht kennt.
        _extension.Answer("GET tv/1399/season/2", """{"episodes":[{"season":2,"episode":5},{"season":2,"episode":6}]}""");
        Assert.NotNull(await center.After("f25"));
        _extension.Replace("GET tv/1399/season/2", """{"episodes":[{"season":2,"episode":6,"date":"2999-01-01"}]}""");
        Assert.Null(await center.After("f25"));
        Assert.Null(await center.After("etwas anderes"));
    }

    [Theory(DisplayName = "Fehler sagen, woran es liegt")]
    [InlineData("noSource", "keine passende deutsche Quelle")]
    [InlineData("notAired", "noch nicht erschienen")]
    [InlineData("limit", "Zugriffslimit")]
    [InlineData("forbidden", "darf diesen Titel")]
    public async Task FailuresAreClear(string code, string text)
    {
        var center = Ready();
        _extension.Answer("POST resolve", $$"""{"status":"failed","code":"{{code}}","retryAfter":3500}""");
        var isFound = false;
        center.Found += (_, _, _) => isFound = true;
        await center.Play(Thrones, 1, 1);
        Assert.Contains(text, center.Current?.Failure);
        Assert.False(isFound);
        Assert.True(center.Current!.IsOver);
    }

    [Fact(DisplayName = "Abbrechen, Ausschalten und Kontowechsel beenden die Suche, auch auf dem Server")]
    public async Task EndsWhenNobodyWaits()
    {
        foreach (var end in new Action<CatalogCenter>[] { center => center.Current!.Cancel(), center => center.Set(false), center => center.Restart() })
        {
            var center = Ready();
            _extension.Replace("POST resolve", """{"requestId":"r9","status":"searching","retryAfter":60}""");
            _extension.Replace("DELETE resolve/r9", "{}");
            var before = _extension.Count("DELETE resolve/r9");
            var isFound = false;
            center.Found += (_, _, _) => isFound = true;
            var playing = center.Play(Thrones, 1, 2);
            var search = center.Current!;
            await FakeServer.Until(() => search.Text.StartsWith("Suche"));
            end(center);
            await playing;
            Assert.Equal((true, null, false), (search.IsOver, search.Failure, isFound));
            Assert.Equal(before + 1, _extension.Count("DELETE resolve/r9"));
        }
    }

    [Fact(DisplayName = "Ohne Erweiterung läuft alles andere weiter")]
    public async Task WorksWithoutTheExtension()
    {
        _client = Login("ohne" + Guid.NewGuid());
        _extension.Replace("GET capabilities", "<html>etwas anderes</html>");
        var center = Center();
        center.Set(true);
        await FakeServer.Until(() => center.IsReachable == false);
        Assert.Contains("Pluuu Entdecken", center.Failure);
        Assert.Empty(center.Shelves);
    }

    [Theory(DisplayName = "Das Token geht nur an den eigenen Server")]
    [InlineData("https://film.example:8096", "", "https://film.example:8790/")]
    [InlineData("http://192.168.1.5:8096", null, "http://192.168.1.5:8790/")]
    [InlineData("https://film.example", "film.example:9000", "https://film.example:9000/")]
    [InlineData("https://film.example:8096", "https://boese.example:8790", null)]
    [InlineData("https://film.example:8096", "https://film.example.boese.example", null)]
    [InlineData("https://film.example:8096", "https://film.example@boese.example", null)]
    [InlineData("https://film.example:8096", "http://film.example:8790", null)]
    public void OnlyTheSameMachine(string server, string? address, string? wanted) => Assert.Equal(wanted, CatalogClient.Locate(new Uri(server), address)?.AbsoluteUri);
}
