using System.Text.Json;
using PluuuPlayer.JellyfinKit;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Dieselben Prüfungen wie in JellyfinKit/Tests für iPhone und Apple TV.</summary>
public class JellyfinKitTests
{
    private static JellyfinClient MakeClient(string address = "https://media.example/jellyfin") => new(
        new Uri(address), new ClientInfo("Pluuu Player", "Jürgens PC", "abc", "0.1.0"), new Credentials("u1", "test", "token"));

    private static T Decode<T>(string json) => JellyfinJson.Decode<T>(json);

    private static JellyfinItem Movie(string id, string name, string extra = "") =>
        Decode<JellyfinItem>($$"""{"Id":"{{id}}","Name":"{{name}}","Type":"Movie"{{extra}}}""");

    private static string[] Candidates(string input) => [.. JellyfinClient.CandidateUrls(input).Select(url => url.AbsoluteUri.TrimEnd('/'))];

    // Serveradresse

    [Fact]
    public void AddressesAreTriedInOrder()
    {
        Assert.Equal(["https://media.example", "http://media.example", "http://media.example:8096"], Candidates(" media.example "));
        Assert.Equal(["http://192.168.1.5:8096", "https://192.168.1.5:8096"], Candidates("192.168.1.5:8096/"));
        Assert.Equal(["https://media.example/jellyfin"], Candidates("https://media.example/jellyfin/web/#/home"));
        Assert.Equal(["https://web.example"], Candidates("https://web.example"));
        Assert.Equal(["https://web"], Candidates("https://web"));
        Assert.Empty(Candidates("  "));
        Assert.Empty(Candidates("file:///C:/film.mkv"));
    }

    [Fact]
    public void BaseUrlAfterRedirect() => Assert.Equal(
        "https://media.example/jellyfin",
        JellyfinClient.BaseUrlFromPublicInfo(new Uri("https://media.example/jellyfin/System/Info/Public"))?.AbsoluteUri);

    // Anfragen

    [Fact]
    public void UrlKeepsBasePathAndEncodesPlus() => Assert.Equal(
        "https://media.example/jellyfin/Items?searchTerm=a%2Bb%20c", MakeClient().Url("/Items", [("searchTerm", "a+b c")]));

    [Fact]
    public void AuthorizationHeaderIsAscii() => Assert.Equal(
        "MediaBrowser Client=\"Pluuu%20Player\", Device=\"J%C3%BCrgens%20PC\", DeviceId=\"abc\", Version=\"0.1.0\", Token=\"token\"",
        MakeClient().AuthorizationHeader);

    [Fact]
    public void DeviceProfileUsesServerSpelling()
    {
        var json = JsonSerializer.SerializeToElement(DeviceProfile.For(new StreamOptions()), JellyfinJson.Options);
        var direct = json.GetProperty("DirectPlayProfiles")[0];
        Assert.Equal("Video", direct.GetProperty("Type").GetString());
        Assert.Contains("truehd", direct.GetProperty("AudioCodec").GetString());
        Assert.Equal("hls", json.GetProperty("TranscodingProfiles")[0].GetProperty("Protocol").GetString());
    }

    private sealed class Answer(string text) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel) =>
            Task.FromResult(new HttpResponseMessage { Content = new StringContent(text), RequestMessage = request });
    }

    [Fact]
    public async Task UnexpectedAnswersAreReported()
    {
        var client = new JellyfinClient(new Uri("https://media.example"), MakeClient().Info, http: new HttpClient(new Answer("<html>Anmelden</html>")));
        await Assert.ThrowsAsync<JellyfinException>(() => client.Item("1"));
        await Assert.ThrowsAsync<JellyfinException>(() => JellyfinClient.Discover(
            "https://media.example", MakeClient().Info, new HttpClient(new Answer("<html>Anmelden</html>")), TestContext.Current.CancellationToken));
    }

    [Theory]
    [InlineData("""{"Url":"https://image.tmdb.org/t/p/original/a.jpg","ThumbnailUrl":"https://image.tmdb.org/t/p/w500/a.jpg"}""", "https://image.tmdb.org/t/p/w500/a.jpg")]
    [InlineData("""{"Url":"https://artworks.thetvdb.com/b.jpg","ThumbnailUrl":null}""", "https://artworks.thetvdb.com/b.jpg")]
    // Nichts davon darf bei anderen landen: eigener Server, Zugangsdaten, unverschlüsselt, unbekannte Adressen.
    [InlineData("""{"Url":"https://media.example/Items/1/Images/Primary"}""", null)]
    [InlineData("""{"Url":"https://img.omdbapi.com/?i=tt1&apikey=geheim"}""", null)]
    [InlineData("""{"Url":"https://image.tmdb.org/a.jpg?api_key=geheim"}""", null)]
    [InlineData("""{"Url":"https://name:geheim@image.tmdb.org/a.jpg"}""", null)]
    [InlineData("""{"Url":"http://image.tmdb.org/a.jpg"}""", null)]
    [InlineData("""{"Url":"/a.jpg"}""", null)]
    public async Task PublicPosterNeverRevealsTheServer(string image, string? expected)
    {
        var client = new JellyfinClient(new Uri("https://media.example"), MakeClient().Info, http: new HttpClient(new Answer($$"""{"Images":[{{image}}]}""")));
        Assert.Equal(expected, await client.PublicPoster("1"));
    }

    // Modelle

    [Theory]
    [InlineData("{}")]
    [InlineData("{\"Items\":null}")]
    public void MissingPageItemsAreEmpty(string json) => Assert.Empty(Decode<ItemsPage>(json).Items);


    [Fact]
    public void ItemDecoding()
    {
        var item = Decode<JellyfinItem>("""
            {"Id":"e1","Name":"Pilot","Type":"Episode","IndexNumber":5,"ParentIndexNumber":2,"SeriesId":"s1",
             "RunTimeTicks":36000000000,"ImageTags":{"Primary":"tag1"},"UserData":{"PlaybackPositionTicks":6000000000}}
            """);
        Assert.Equal(ItemKind.Episode, item.Kind);
        Assert.Equal("S2 E5", item.EpisodeLabel);
        Assert.Equal(3600, item.RuntimeSeconds);
        Assert.Equal(600, item.ResumeSeconds);
        Assert.Equal("tag1", item.ImageTag("Primary"));
    }

    [Fact]
    public void ItemsSurviveSaving()
    {
        var item = Movie("1", "A", ""","ImageTags":{"Primary":"t"},"RunTimeTicks":10,"UserData":{"Played":true}""");
        var copy = Decode<JellyfinItem>(JsonSerializer.Serialize(item, JellyfinJson.Options));
        Assert.Equal(("1", "A", "t", 10L, true), (copy.Id, copy.Name, copy.ImageTag("Primary"), copy.RunTimeTicks, copy.UserData?.Played));
    }

    [Fact]
    public void SearchRankingOrder()
    {
        var page = Decode<ItemsPage>("""
            {"Items":[{"Id":"1","Name":"Der Ninja","Type":"Movie"},{"Id":"2","Name":"Kaninjagd","Type":"Movie"},
             {"Id":"3","Name":"Ninjago","Type":"Series"},{"Id":"4","Name":"NINJAGO","Type":"Series"},
             {"Id":"5","Name":"Ünderdog","Type":"Movie"}]}
            """);
        Assert.Equal(["3", "1", "2", "5"], SearchRanking.Ranked(page.Items, "ninja").Select(item => item.Id));
        Assert.Equal("5", SearchRanking.Ranked(page.Items, "under")[0].Id);
    }

    [Fact]
    public void PeopleAndProviderIds()
    {
        var item = Decode<JellyfinItem>("""
            {"Id":"m","ProviderIds":{"Tmdb":"274862","Imdb":null},
             "People":[{"Id":"p","Name":"A","Role":"Lloyd","Type":"Actor","PrimaryImageTag":"t"},{"Id":"q","Type":"Director"}]}
            """);
        Assert.Equal(["p"], item.People!.Where(person => person.IsActor).Select(person => person.Id));
        Assert.Equal("274862", item.ProviderIds!["Tmdb"]);
        Assert.StartsWith("https://media.example/jellyfin/Items/p/Images/Primary?", MakeClient().ImageUrl(item.People![0], 100));
    }

    // Wiedergabe

    [Fact]
    public void PlanForServerFile()
    {
        var plan = MakeClient().Plan("i1", Decode<PlaybackInfoResponse>("""
            {"PlaySessionId":"p1","MediaSources":[{"Id":"m1","ETag":"e1","Protocol":"File","Path":"/filme/a.mkv",
             "SupportsDirectPlay":true,"TranscodingUrl":"/videos/x/master.m3u8?a=1","MediaStreams":[
              {"Index":0,"Type":"Video","Codec":"hevc"},
              {"Index":2,"Type":"Subtitle","Codec":"ass","IsExternal":false},
              {"Index":3,"Type":"Subtitle","Codec":"subrip","Language":"ger","IsExternal":true,
               "DeliveryUrl":"/Videos/i1/m1/Subtitles/3/0/Stream.srt"}]}]}
            """));
        Assert.Equal([StreamMethod.Server, StreamMethod.Transcode], plan.Candidates.Select(candidate => candidate.Method));
        Assert.Equal(
            [
                "https://media.example/jellyfin/Videos/i1/stream?static=true&mediaSourceId=m1&playSessionId=p1&deviceId=abc&tag=e1",
                "https://media.example/jellyfin/videos/x/master.m3u8?a=1",
            ],
            plan.Candidates.Select(candidate => candidate.Url));
        Assert.DoesNotContain("token", plan.Candidates[0].Url);
        Assert.Equal(["https://media.example/jellyfin/Videos/i1/m1/Subtitles/3/0/Stream.srt"], plan.ExternalSubtitles.Select(subtitle => subtitle.Url));
    }

    [Fact]
    public void RemoteSourceIsOpenedDirectlyWithoutToken()
    {
        var plan = MakeClient().Plan("i1", Decode<PlaybackInfoResponse>("""
            {"MediaSources":[{"Id":"m1","Protocol":"Http","IsRemote":true,"Path":"https://cdn.example/film.mkv?k=1",
             "RequiredHttpHeaders":{"User-Agent":"x"}}]}
            """));
        Assert.Equal([StreamMethod.Remote, StreamMethod.Server], plan.Candidates.Select(candidate => candidate.Method));
        Assert.Equal("https://cdn.example/film.mkv?k=1", plan.Candidates[0].Url);
        Assert.Equal(new Dictionary<string, string> { ["User-Agent"] = "x" }, plan.Candidates[0].Headers);
    }

    [Fact]
    public void LoopbackSourceIsLeftToTheServer() => Assert.Equal(
        [StreamMethod.Server],
        MakeClient().Plan("i1", Decode<PlaybackInfoResponse>(
            """{"MediaSources":[{"Id":"m1","Protocol":"Http","IsRemote":true,"Path":"http://127.0.0.1:11470/a.mkv"}]}"""))
            .Candidates.Select(candidate => candidate.Method));

    [Fact]
    public void OrderPrefersSeekableOriginal()
    {
        var plan = MakeClient().Plan("i1", Decode<PlaybackInfoResponse>(
            """{"MediaSources":[{"Id":"m1","Protocol":"Http","Path":"https://cdn.example/a.mkv","TranscodingUrl":"/t.m3u8"}]}"""));
        IEnumerable<StreamMethod> Order(RangeSupport remote, RangeSupport server) => plan.Ordered(
            new Dictionary<StreamCandidate, RangeSupport> { [plan.Candidates[0]] = remote, [plan.Candidates[1]] = server })
            .Select(candidate => candidate.Method);
        Assert.Equal([StreamMethod.Remote, StreamMethod.Server, StreamMethod.Transcode], Order(RangeSupport.Supported, RangeSupport.Supported));
        Assert.Equal([StreamMethod.Server, StreamMethod.Transcode, StreamMethod.Remote], Order(RangeSupport.Unreachable, RangeSupport.Supported));
        Assert.Equal([StreamMethod.Transcode, StreamMethod.Server, StreamMethod.Remote], Order(RangeSupport.Unreachable, RangeSupport.Unsupported));
    }

    [Fact]
    public void PlanUsesChosenVersion()
    {
        var response = Decode<PlaybackInfoResponse>(
            """{"MediaSources":[{"Id":"a","SupportsDirectPlay":true},{"Id":"b","SupportsDirectPlay":false}]}""");
        Assert.Equal("a", MakeClient().Plan("i1", response).Source.Id);
        Assert.Equal("b", MakeClient().Plan("i1", response, "b").Source.Id);
    }

    [Fact]
    public void PlanWithoutSourceFails() => Assert.Contains("NotAllowed", Assert.Throws<JellyfinException>(
        () => MakeClient().Plan("i1", Decode<PlaybackInfoResponse>("""{"MediaSources":[],"ErrorCode":"NotAllowed"}"""))).Message);

    // Fassungen

    [Fact]
    public void VersionInfoFromName()
    {
        var info = new VersionInfo(Decode<JellyfinMediaSource>(
            """{"Id":"a","Size":4110000000,"Name":"🔥 4K UHD\n🎬 Orbit.Neun.S01E01.German.DL.DV.HEVC\n🗣️ 🇩🇪 🇬🇧\n📦 4.11 GB"}"""));
        Assert.Equal("🔥 4K UHD", info.Title);
        Assert.Equal(3, info.Details.Count);
        Assert.Equal("4K", info.Resolution);
        Assert.Equal(["Dolby Vision"], info.DynamicRange);
        Assert.Equal(["DE", "EN"], info.Languages);
        Assert.Equal("HEVC", info.Codec);
        Assert.Equal(4.11, info.SizeInGigabytes!.Value, 0.001);
    }

    [Fact]
    public void VersionInfoWithSymbolsAndFlags() => Assert.Equal(
        ["4K", "Dolby Vision", "HDR", "Dolby Atmos", "EN", "FR", "DE"],
        new VersionInfo(Decode<JellyfinMediaSource>(
            """{"Id":"a","Name":"🔥4K UHD\n🎬 Orbit (2021)\n🎥 Bluray Remux 📺 DV | HDR 🎞️ HEVC\n🎧 Atmos 🗣️ 🇬🇧 / 🇫🇷 / 🇩🇪"}""")).Badges);

    [Fact]
    public void VersionInfoPrefersStreams()
    {
        var info = new VersionInfo(Decode<JellyfinMediaSource>("""
            {"Id":"a","Name":"Film 720p","MediaStreams":[
             {"Type":"Video","Codec":"h264","Width":1920,"Height":1080,"VideoRangeType":"SDR"},
             {"Type":"Audio","Codec":"ac3","Channels":6,"Language":"ger"},{"Type":"Audio","Codec":"aac","Language":"eng"},
             {"Type":"Audio","Codec":"aac","Language":"und"}]}
            """));
        Assert.Equal(["1080p", "Dolby Digital", "5.1", "DE", "EN"], info.Badges);
        Assert.Equal("H.264", info.Codec);
    }

    [Theory]
    [InlineData("Film.HDR10+.HEVC", "HDR10+")]
    [InlineData("Film.HDR10.x265", "HDR10")]
    [InlineData("Film DV HDR", "Dolby Vision", "HDR")]
    [InlineData("Film DVD")]
    public void HdrNamesAreToldApart(string name, params string[] expected) =>
        Assert.Equal(expected, new VersionInfo(new JellyfinMediaSource { Name = name }).DynamicRange);

    [Fact]
    public void NextEpisodeKeepsQualityAndLanguage()
    {
        var versions = Decode<List<JellyfinMediaSource>>(
            """[{"Id":"1","Name":"2160p English DV"},{"Id":"2","Name":"1080p German"},{"Id":"3","Name":"2160p German HDR"}]""");
        var previous = new JellyfinMediaSource { Id = "x", Name = "2160p German HDR HEVC" };
        var response = new PlaybackInfoResponse(versions, null, null);
        Assert.Equal("3", VersionInfo.Closest(previous, versions)?.Id);
        Assert.Equal("3", MakeClient().Plan("i", response, like: previous).Source.Id);
        Assert.Equal("2", MakeClient().Plan("i", response, "2", previous).Source.Id);
    }

    // Qualitätsangaben

    [Theory]
    [InlineData(""" "Width":3840,"Height":1600,"VideoRangeType":"DOVIWithHDR10Plus" """,
        """ "Codec":"truehd","Profile":"Dolby TrueHD + Dolby Atmos","Channels":8 """, "4K", "Dolby Vision", "HDR10+", "TrueHD Atmos", "7.1", "Lossless")]
    [InlineData(""" "Width":1920,"Height":800,"VideoRangeType":"SDR" """,
        """ "Codec":"dts","Profile":"DTS-HD MA + DTS:X","Channels":8 """, "1080p", "DTS:X", "7.1", "Lossless")]
    [InlineData(""" "Width":3840,"Height":2160,"VideoRangeType":"HDR10" """,
        """ "Codec":"dts","Profile":"DTS-HD MA","Channels":6 """, "4K", "HDR10", "DTS-HD MA", "5.1", "Lossless")]
    [InlineData(""" "Width":720,"Height":576 """,
        """ "Codec":"eac3","AudioSpatialFormat":"DolbyAtmos","Channels":6 """, "SD", "Dolby Atmos", "5.1")]
    public void Badges(string video, string audio, params string[] expected) => Assert.Equal(
        expected, MediaBadges.For(Decode<JellyfinMediaSource>($$"""{"MediaStreams":[{"Type":"Video",{{video}}},{"Type":"Audio",{{audio}}}]}""")));

    [Theory]
    [InlineData("Film.2023.German.DL.2160p.UHD.BluRay.TrueHD.7.1.Atmos.HEVC", "TrueHD Atmos", "Lossless")]
    [InlineData("Film.TrueHD7.1.x265", "Dolby TrueHD", "Lossless")]
    [InlineData("Film.DTS-HD.MA.5.1.x265", "DTS-HD MA", "Lossless")]
    [InlineData("Film.DTS-HDMA7.1", "DTS-HD MA", "Lossless")]
    [InlineData("Film.DTS-X.7.1", "DTS:X", "Lossless")]
    [InlineData("Anime.FLAC2.0.x265", "FLAC", "Lossless")]
    [InlineData("Film.DTS-HD.HRA", "DTS-HD")]
    [InlineData("Film.DTS.x264", "DTS")]
    [InlineData("Film.DDP5.1.Atmos.H.265", "Dolby Atmos")]
    [InlineData("Film.DDPA5.1.H.265", "Dolby Atmos")]
    [InlineData("Film.DDP5.1.H.265", "Dolby Digital+")]
    [InlineData("Film.EAC3.DL", "Dolby Digital+")]
    [InlineData("Film.AC3.5.1.x264", "Dolby Digital")]
    [InlineData("Film.DD5.1.x264", "Dolby Digital")]
    [InlineData("Addendum.2160p.AAC")]
    public void SoundFromTheName(string name, params string[] expected) =>
        Assert.Equal(expected, new VersionInfo(Decode<JellyfinMediaSource>($$"""{"Id":"b","Name":"{{name}}"}""")).Audio);

    /// <summary>Online-Quellen kennt der Server vor dem Abspielen oft nicht genau. Dann hilft ihr Name.</summary>
    [Fact]
    public void BadgesFromTheName() => Assert.Equal(
        ["4K", "HDR10", "Dolby Atmos"], MediaBadges.For(Decode<JellyfinMediaSource>("""{"Id":"b","Name":"4K kompakt\nNordlicht.2025.2160p.HDR10.HEVC.Atmos"}""")).Take(3));

    [Theory]
    [InlineData("truehd", null, true)]
    [InlineData("dts", "DTS-HD MA + DTS:X", true)]
    [InlineData("pcm_s24le", null, true)]
    [InlineData("dts", "DTS-HD HRA", false)]
    [InlineData("dts", null, false)]
    [InlineData("eac3", "Dolby Digital Plus + Dolby Atmos", false)]
    [InlineData("pcm_alaw", null, false)]
    public void LosslessCodecs(string codec, string? profile, bool expected) => Assert.Equal(expected, LosslessAudio.IsLossless(codec, profile));

    [Fact]
    public void TicksIgnoreInvalidTimes()
    {
        Assert.Equal(15_000_000, Ticks.From(1.5));
        Assert.Equal(0, Ticks.From(double.NaN));
        Assert.Equal(0, Ticks.From(-3));
    }

    // Kategorien

    [Fact]
    public void AnimeIsRecognised()
    {
        Assert.True(Movie("1", "A", ""","Genres":["Drama","Anime"]""").IsAnime);
        Assert.True(Movie("2", "B", ""","Tags":["based on anime"]""").IsAnime);
        Assert.True(Movie("3", "C", ""","ProviderIds":{"AniList":"7"}""").IsAnime);
        Assert.False(Movie("4", "D", ""","Genres":["Animation"],"ProviderIds":{"Imdb":"tt1"}""").IsAnime);
    }

    [Fact]
    public async Task PagerWalksThroughAllQueriesWithoutDuplicates()
    {
        TitleQuery first = new(["Movie"], Genre: "Anime"), second = new(["Movie"], Tag: "anime");
        var pages = new Dictionary<TitleQuery, JellyfinItem[]>
        {
            [first] = [Movie("1", "A"), Movie("2", "B"), Movie("3", "C")],
            [second] = [Movie("2", "B"), Movie("4", "D")],
        };
        var pager = new TitlePager([first, second], limit: 2);
        List<string> found = [];
        while (await pager.Next((query, start, limit) => Task.FromResult(pages[query].Skip(start).Take(limit).ToList())) is { Count: > 0 } page)
            found.AddRange(page.Select(item => item.Id));
        Assert.Equal(["1", "2", "3", "4"], found);
        Assert.True(pager.IsFinished);
    }

    [Fact]
    public async Task PagerSkipsPagesWithoutMatches()
    {
        var all = Enumerable.Range(0, 6).Select(index => Movie($"{index}", $"T{index}")).ToList();
        var pager = new TitlePager([new TitleQuery(["Movie"])], limit: 2, item => item.Id == "5");
        var page = await pager.Next((_, start, limit) => Task.FromResult(all.Skip(start).Take(limit).ToList()));
        Assert.Equal(["5"], page.Select(item => item.Id));
    }

    [Fact(DisplayName = "Fehler 8: Kann ein Plugin nicht blättern, hört das Laden trotzdem auf")]
    public async Task PagerEndsWhenTheServerCannotPage()
    {
        var all = Enumerable.Range(0, 4).Select(index => Movie($"{index}", $"T{index}")).ToList();
        TitleQuery first = new(["Movie"]), second = new(["Series"]);
        var asked = 0;
        Task<List<JellyfinItem>> Load(TitleQuery query)
        {
            Assert.True(++asked <= 20, "Es fragt endlos weiter.");
            // Die zweite Abfrage beginnt mit lauter Bekanntem und darf deshalb nicht enden.
            return Task.FromResult(query == first || asked == 3 ? all.Take(2).ToList() : all.Skip(2).ToList());
        }
        var pager = new TitlePager([first, second], limit: 2);
        List<string> found = [];
        while (await pager.Next((query, _, _) => Load(query)) is { Count: > 0 } page) found.AddRange(page.Select(item => item.Id));
        Assert.Equal(["0", "1", "2", "3"], found);
        Assert.True(pager.IsFinished);

        asked = 0;
        Assert.Empty(await new TitlePager([first], limit: 2, _ => false).Next((query, _, _) => Load(query)));
    }

    // Live-TV

    [Fact]
    public void ProgramTimes()
    {
        var program = Decode<LiveProgram>(
            """{"Id":"p","Name":"Tagesschau","StartDate":"2026-12-27T19:00:00.0000000Z","EndDate":"2026-12-27T19:15:00.0000000Z"}""");
        var start = program.Start!.Value;
        Assert.Equal(900, (program.End!.Value - start).TotalSeconds);
        Assert.Equal(0.5, program.Progress(start.AddSeconds(450))!.Value, 0.001);
        Assert.Equal(1, program.Progress(start.AddSeconds(9000)));
    }

    [Fact]
    public void ChannelGoesThroughServerFirst()
    {
        var plan = MakeClient().Plan("c", Decode<PlaybackInfoResponse>("""
            {"PlaySessionId":"s","MediaSources":[{"Id":"c","Protocol":"Http","Path":"http://tv.example/1.ts","LiveStreamId":"live1",
             "TranscodingUrl":"/videos/c/master.m3u8"}]}
            """));
        Assert.True(plan.Source.IsLive);
        Assert.Equal([StreamMethod.Server, StreamMethod.Transcode, StreamMethod.Remote],
            plan.Ordered(new Dictionary<StreamCandidate, RangeSupport>()).Select(candidate => candidate.Method));
        Assert.Contains("liveStreamId=live1", plan.Candidates[0].Url);
    }

    [Fact]
    public void ChannelPlaylistOpensDirectly() => Assert.Equal(StreamMethod.Remote, MakeClient().Plan("c", Decode<PlaybackInfoResponse>(
        """{"MediaSources":[{"Id":"c","Protocol":"Http","Path":"https://tv.example/1/index.m3u8","IsInfiniteStream":true}]}"""))
        .Ordered(new Dictionary<StreamCandidate, RangeSupport>())[0].Method);

    // Suchvorschläge

    [Fact]
    public void SuggestionsPreferTitleStart()
    {
        JellyfinItem[] items = [Movie("1", "Der Neonregen"), Movie("2", "Neonregen"), Movie("3", "Salzwind")];
        Assert.Equal(["2", "1"], SearchRanking.Matches(items, "neo", 5).Select(item => item.Id));
        Assert.Empty(SearchRanking.Matches(items, " ", 5));
    }

    [Fact]
    public void CorrectionFindsTypos()
    {
        JellyfinItem[] items = [Movie("1", "Neonregen"), Movie("2", "Föhnsturm")];
        Assert.Equal("Neonregen", SearchRanking.Correction("Neonrgen", items));
        Assert.Equal("Föhnsturm", SearchRanking.Correction("fohnstrum", items));
        Assert.Null(SearchRanking.Correction("Kometenjahr", items));
        Assert.Null(SearchRanking.Correction("Neo", items));
    }
}
