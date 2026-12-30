using System.Net;
using System.Text;
using System.Text.Json.Nodes;
using PluuuPlayer.Core;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Trackers;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Intro überspringen, Tonfilter, Formatangaben und Trakt-Bibliothek. Dieselben Prüfungen gibt es in Kotlin und Swift.</summary>
public class PlayerExtrasTests
{
    [Fact]
    public void ReadsSkipParts()
    {
        static List<SkipPart> Read(string text) => SkipParts.Read(JsonNode.Parse(text));
        Assert.Equal([new(SkipKind.Intro, 60, 150), new(SkipKind.Outro, 1300, 1400)], Read("""{"Items":[{"Type":"Outro","StartTicks":13000000000,"EndTicks":14000000000},{"Type":"Intro","StartTicks":600000000,"EndTicks":1500000000},{"Type":"Unknown","StartTicks":0,"EndTicks":900000000},{"Type":"Recap","StartTicks":0,"EndTicks":10000000},{"Type":"Intro"}]}"""));
        Assert.Equal([new(SkipKind.Intro, 12.5, 100), new(SkipKind.Outro, 1200, 1290)], Read("""{"Introduction":{"Start":12.5,"End":100},"Credits":{"IntroStart":1200,"IntroEnd":1290}}"""));
        Assert.Empty(Read("[]").Concat(Read("{}")).Concat(Read("""{"Items":[1,null]}""")));
    }

    [Fact]
    public void FindsPartsInChapterNames()
    {
        static List<SkipPart> Parts(params (double, string)[] chapters) => SkipParts.FromChapters([.. chapters.Select(entry => new Chapter(entry.Item1, entry.Item2, null))], 1440);
        Assert.Equal([new(SkipKind.Recap, 0, 30), new(SkipKind.Intro, 90, 180), new(SkipKind.Outro, 1300, 1390), new(SkipKind.Preview, 1390, 1440)],
            Parts((0, "Rückblick"), (30, "Teil A"), (90, "Opening"), (180, "Teil B"), (1300, "Ending"), (1390, "Vorschau")));
        Assert.Equal([SkipKind.Intro, SkipKind.Outro], Parts((0, "OP"), (90, "Kapitel 2"), (1350, "Abspann")).Select(part => part.Kind));
        // „Edda“ oder „Operation“ sind Namen, kein Abspann und kein Intro.
        Assert.Empty(Parts((0, "Edda"), (300, "Operation Nordlicht"), (600, "Das Ende der Reise")));
    }

    [Fact]
    public void OffersThePartThatIsPlaying()
    {
        List<SkipPart> parts = [new(SkipKind.Intro, 60, 150)];
        Assert.Equal([null, parts[0], null], new double[] { 59, 60, 148.5 }.Select(position => SkipParts.Current(parts, position)));
    }

    [Fact]
    public void BuildsFilters()
    {
        Assert.Equal("", new AudioShape(AudioLayout.Surround51).Filters(8));
        Assert.Equal("lavfi=[surround=chl_out=5.1:chl_in=stereo,alimiter=limit=0.95:level=disabled]", new AudioShape(Upmixes: true).Filters(2));
        Assert.StartsWith("lavfi=[surround=chl_out=7.1", new AudioShape(AudioLayout.Surround71, true).Filters(2));
        Assert.Equal("", new AudioShape(AudioLayout.Stereo, true).Filters(2));
        Assert.Equal("", new AudioShape(Upmixes: true).Filters(6));
        Assert.StartsWith("lavfi=[pan=5.1|c0=c0|c1=c1|c2=1.995*c2|c3=c3|c4=c4|c5=c5,", new AudioShape(DialogDecibels: 6).Filters(6));
        Assert.StartsWith("lavfi=[pan=stereo|c0=1.498*c0+0.498*c1|c1=0.498*c0+1.498*c1,", new AudioShape(DialogDecibels: 6).Filters(2));
        Assert.Contains("acompressor=", new AudioShape(IsNight: true).Filters(2));
        Assert.Equal([false, true, false, true, true, false], new[] { new AudioShape(), new AudioShape(AudioLayout.Stereo), new AudioShape(AudioLayout.Surround51), new AudioShape(IsNight: true), new AudioShape(Upmixes: true), new AudioShape(AudioLayout.Atmos) }.Select(shape => shape.NeedsPcm(2)));
        Assert.False(new AudioShape(Upmixes: true).NeedsPcm(6));
    }

    [Fact]
    public void NamesTheRelease()
    {
        static string? Release(string name, string? path = null, string? container = null) => new VersionInfo(new JellyfinMediaSource { Name = name, Path = path, Container = container }).Release;
        Assert.Equal("Blu-ray Remux", Release("Film 2160p UHD BluRay REMUX HDR HEVC TrueHD 7.1 Atmos"));
        Assert.Equal("Blu-ray Remux", Release("2160p", "/filme/Film (2020)/Film.2020.BDRemux.mkv"));
        Assert.Equal(["Blu-ray", "Blu-ray", "WEB-DL", "WEB-DL", "WEBRip", "HDTV", "DVD", null], new[] { "Film.1080p.BluRay.x264", "BDRip", "Film WEB-DL 1080p", "Film.2160p.WEB.H265", "WEBRip", "HDTV 720p", "DVDRip", "Spiderweb und Webster" }.Select(name => Release(name)));
        Assert.Equal(["Blu-ray", "Blu-ray"], [Release("Original", @"D:\Filme\00800.m2ts"), Release("Original", container: "m2ts")]);
    }

    [Fact]
    public void SaysEverythingInOneLine()
    {
        var source = JellyfinJson.Decode<JellyfinMediaSource>("""{"Name":"Film BluRay REMUX","Bitrate":62400000,"MediaStreams":[{"Type":"Video","Width":3840,"Height":1600,"VideoRangeType":"DOVIWithHDR10"},{"Index":1,"Type":"Audio","Codec":"truehd","Profile":"Dolby TrueHD + Dolby Atmos","Channels":8,"IsDefault":true},{"Index":2,"Type":"Audio","Codec":"ac3","Channels":6}]}""");
        Assert.Equal(["4K", "Dolby Vision", "Blu-ray Remux", "TrueHD Atmos 7.1", "Lossless", "62 MBit/s"], MediaBadges.Line(source));
        Assert.Equal("Dolby Digital 5.1", MediaBadges.Line(source, 2)[3]);
        Assert.Equal(["4,8 MBit/s", "10 MBit/s", null, null], new double?[] { 4_800_000, 9_990_000, 0, null }.Select(MediaBadges.Megabits));
        Assert.Equal(8_000_000, new JellyfinMediaSource { Size = 1_000_000_000, RunTimeTicks = 10_000_000_000 }.TotalBitrate!.Value, 1.0);
    }

    [Fact]
    public void UnderstandsOrdersFromTheRemote()
    {
        Assert.Equal(new PluuuOrder.Layout(AudioLayout.Surround51), PluuuOrder.Read("ton=Surround51"));
        Assert.Null(PluuuOrder.Read("Hallo"));
        Assert.True(new RemoteDevice { Id = "", Client = "Pluuu Player" }.IsPluuu && !new RemoteDevice { Id = "", Client = "Jellyfin Web" }.IsPluuu);
    }

    [Fact]
    public void KnowsATitleByItsIds()
    {
        static JellyfinItem Item(string type, params (string, string?)[] ids) => new() { Id = "1", Name = "Titel", Type = type, ProviderIds = ids.ToDictionary(id => id.Item1, id => id.Item2) };
        var movie = Item("Movie", ("Tmdb", "603"), ("Imdb", "")).AsDiscoverItem(TrackerService.Trakt)!;
        Assert.Equal((DiscoverKind.Movie, "603", 1), (movie.Kind, movie.Ids["tmdb"], movie.Ids.Count));
        Assert.Equal("https://api.trakt.tv/sync/collection", new TrackerClient(TrackerService.Trakt, "id", "1").CollectionRequest(movie, true, new TrackerToken("t")).RequestUri!.ToString());
        Assert.Null(Item("Movie", ("AniDB", "5")).AsDiscoverItem(TrackerService.Trakt));
        // Bei AniList zählt nur dessen eigene Nummer.
        Assert.Null(Item("Series", ("Tmdb", "603")).AsDiscoverItem(TrackerService.AniList));
        Assert.Equal((DiscoverKind.Anime, "21"), Item("Series", ("AniList", "21")).AsDiscoverItem(TrackerService.AniList) is { } anime ? (anime.Kind, anime.Id) : default);
    }

    [Fact]
    public void KeepsTheNewSettings()
    {
        var settings = new PlayerSettings { Shape = new AudioShape(AudioLayout.Surround71, true, 6, true), Intro = SkipMode.Automatic, Stats = StatsMode.Full, Upscaling = Upscaling.Nvidia };
        var text = System.Text.Json.JsonSerializer.Serialize(settings, Json.Options);
        Assert.Equal(settings, System.Text.Json.JsonSerializer.Deserialize<PlayerSettings>(text, Json.Options));
        // Einstellungen von früher kennen die neuen Angaben nicht.
        Assert.Equal(new AudioShape(), System.Text.Json.JsonSerializer.Deserialize<PlayerSettings>("{}", Json.Options)!.Shape);
    }

    private sealed class Fake(Dictionary<string, string> answers) : HttpMessageHandler
    {
        public List<string> Asked { get; } = [];

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel)
        {
            Asked.Add(request.RequestUri!.PathAndQuery);
            var text = answers.GetValueOrDefault(request.RequestUri.AbsolutePath);
            return Task.FromResult(new HttpResponseMessage(text is null ? HttpStatusCode.NotFound : HttpStatusCode.OK) { Content = new StringContent(text ?? "", Encoding.UTF8, "application/json") });
        }
    }

    [Fact]
    public async Task LoadsTheOwnLibrary()
    {
        var fake = new Fake(new()
        {
            ["/sync/collection/movies"] = """[{"collected_at":"2026-01-01T00:00:00Z","movie":{"title":"Alt","year":2001,"ids":{"trakt":1}}},{"collected_at":"2026-05-01T00:00:00Z","movie":{"title":"Neu","ids":{"trakt":2}}}]""",
            ["/sync/watched/movies"] = """[{"plays":3,"last_watched_at":"2026-05-01T00:00:00Z","movie":{"title":"Neu","ids":{"trakt":2}}},{"plays":1,"movie":{"title":"Alt","ids":{"trakt":1}}}]""",
            ["/sync/ratings/shows"] = """[{"rated_at":"2026-05-01T00:00:00Z","rating":9,"show":{"title":"Serie","ids":{"trakt":7,"tvdb":70}}}]""",
            ["/users/me/lists"] = """[{"name":"Winterabende","item_count":2,"ids":{"trakt":55}},{"name":"Leer","item_count":0,"ids":{"trakt":56}}]""",
            ["/users/me/lists/55/items"] = """[{"type":"show","listed_at":"2026-01-01T00:00:00Z","show":{"title":"Serie","ids":{"trakt":7}}},{"type":"movie","listed_at":"2026-03-01T00:00:00Z","movie":{"title":"Neu","ids":{"trakt":2}}}]""",
        });
        var client = new TrackerClient(TrackerService.Trakt, "id", "1", new HttpClient(fake));
        var token = new TrackerToken("t");
        var cancel = TestContext.Current.CancellationToken;
        async Task<List<DiscoverItem>> Load(string id) => (await client.Load(TrackerClient.Library(TrackerService.Trakt).First(row => row.Id == id), 1, token, cancel)).Items.ToList();
        Assert.Equal(["Neu", "Alt"], (await Load("sammlung-filme")).Select(item => item.Title));
        Assert.Equal(["3-mal gesehen", null], (await Load("gesehen-filme")).Select(item => item.Note));
        var rated = Assert.Single(await Load("bewertet-serien"));
        Assert.Equal((DiscoverKind.Show, "Deine Wertung: 9"), (rated.Kind, rated.Note));
        var list = Assert.Single(await client.OwnLists(token, cancel));
        Assert.Equal("Winterabende", list.Title);
        Assert.Equal([DiscoverKind.Movie, DiscoverKind.Show], (await client.Load(list, 1, token, cancel)).Items.Select(item => item.Kind));
        Assert.Contains(fake.Asked, path => path.StartsWith("/users/me/lists/55/items?extended=full,images", StringComparison.Ordinal));
        Assert.Equal("/sync/collection/remove", client.CollectionRequest(rated, false, token).RequestUri!.AbsolutePath);
    }
}
