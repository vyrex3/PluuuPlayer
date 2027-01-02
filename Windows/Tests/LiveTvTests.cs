using System.Net;
using System.Text.Json;
using PluuuPlayer.JellyfinKit;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Sender, Programmübersicht und Qualitätsstufen. Dieselben Prüfungen gibt es für iPhone und Android.</summary>
public class LiveTvTests
{
    private static readonly DateTimeOffset Noon = new(2026, 12, 28, 12, 0, 0, TimeSpan.Zero);

    /// <summary>Merkt sich die Adressen und antwortet der Reihe nach.</summary>
    private sealed class Recorder(params (HttpStatusCode Status, string Text)[] answers) : HttpMessageHandler
    {
        public List<string> Requests { get; } = [];
        public List<string> Bodies { get; } = [];

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel)
        {
            var (status, text) = answers[Math.Min(Requests.Count, answers.Length - 1)];
            Requests.Add($"{request.Method} {request.RequestUri!.PathAndQuery}");
            Bodies.Add(request.Content is null ? "" : await request.Content.ReadAsStringAsync(cancel));
            return new HttpResponseMessage(status) { Content = new StringContent(text), RequestMessage = request };
        }
    }

    private static JellyfinClient Client(Recorder recorder) => new(
        new Uri("https://media.example"), new ClientInfo("Pluuu Player", "PC", "abc", "0.9.0"), new Credentials("u1", "test", "token"), new HttpClient(recorder));

    private static LiveProgram Program(string id, int start, int end) => new(
        id, id, null, null, Noon.AddMinutes(start).ToString("yyyy-MM-ddTHH:mm:ss.0000000Z"), Noon.AddMinutes(end).ToString("yyyy-MM-ddTHH:mm:ss.0000000Z"), "c");

    private static (string?, double, double)[] Cells(TimeSpan span, params LiveProgram[] programs) =>
        [.. Guide.Cells(programs, Noon, span).Select(cell => (cell.Program?.Id, Math.Round(cell.Start, 3), Math.Round(cell.Width, 3)))];

    // Sender

    [Fact]
    public async Task ChannelsComeInPagesAndWithoutPrograms()
    {
        var recorder = new Recorder((HttpStatusCode.OK, """{"Items":[{"Id":"1","Name":"A","Type":"TvChannel","ChannelNumber":"7","UserData":{"IsFavorite":true}}],"TotalRecordCount":900}"""));
        var page = await Client(recorder).Channels(200);
        Assert.Equal((900, "7", true), (page.TotalRecordCount, page.Items[0].ChannelNumber, page.Items[0].UserData?.IsFavorite));
        Assert.Equal("GET /LiveTv/Channels?userId=u1&addCurrentProgram=false&enableImageTypes=Primary&imageTypeLimit=1&startIndex=200&limit=200", recorder.Requests[0]);
    }

    [Fact]
    public async Task ProgramsOfManyChannelsInOneRequest()
    {
        var recorder = new Recorder((HttpStatusCode.OK, """{"Items":[{"Id":"p","Name":"X","ChannelId":"b","StartDate":"2026-12-28T12:00:00Z","EndDate":"2026-12-28T13:00:00Z"}]}"""));
        var programs = await Client(recorder).Programs(["a", "b"], Noon, Noon.AddHours(3));
        Assert.Equal("b", programs[0].ChannelId);
        Assert.Contains("channelIds=a%2Cb&minEndDate=2026-12-28T12%3A00%3A00Z&maxStartDate=2026-12-28T15%3A00%3A00Z", recorder.Requests[0]);
    }

    [Fact]
    public async Task ChannelIsReleased()
    {
        var recorder = new Recorder((HttpStatusCode.NoContent, ""));
        await Client(recorder).CloseLiveStream("abc_1");
        Assert.Equal("POST /LiveStreams/Close?liveStreamId=abc_1", recorder.Requests[0]);
    }

    [Fact]
    public async Task MissingPermissionIsExplained()
    {
        var error = await Assert.ThrowsAsync<JellyfinException>(() => Client(new Recorder((HttpStatusCode.Forbidden, ""))).Channels(0));
        Assert.Equal(403, error.Status);
        Assert.Contains("freischalten", error.Message);
    }

    // Programmübersicht

    [Fact]
    public void CellsAreClippedToTheWindow() => Assert.Equal(
        [("a", 0, 0.25), ("b", 0.25, 0.5), ("c", 0.75, 0.25)], Cells(TimeSpan.FromHours(2), Program("a", -40, 30), Program("b", 30, 90), Program("c", 90, 300)));

    [Fact]
    public void GapsAreShown() => Assert.Equal(
        [(null, 0, 0.25), ("a", 0.25, 0.25), (null, 0.5, 0.5)], Cells(TimeSpan.FromHours(2), Program("a", 30, 60)));

    [Fact]
    public void OverlapsAndOldProgramsAreSkipped() => Assert.Equal(
        [("a", 0, 0.5), ("b", 0.5, 0.5)], Cells(TimeSpan.FromHours(2), Program("b", 45, 120), Program("a", 0, 60), Program("alt", -90, 0), Program("leer", 20, 20), Program("innen", 10, 50)));

    [Fact]
    public void ChannelWithoutProgramIsOneEmptyCell() => Assert.Equal([(null, 0, 1)], Cells(TimeSpan.FromHours(2)));

    [Fact]
    public void NowAndNext()
    {
        LiveProgram[] programs = [Program("c", 60, 120), Program("a", -30, 10), Program("b", 10, 60)];
        Assert.Equal("a", Guide.Current(programs, Noon)?.Id);
        // Genau zum Wechsel läuft schon die neue Sendung.
        Assert.Equal("b", Guide.Current(programs, Noon.AddMinutes(10))?.Id);
        Assert.Null(Guide.Current(programs, Noon.AddHours(5)));
        Assert.Equal(["b", "c"], Guide.Upcoming(programs, Noon, 5).Select(program => program.Id));
    }

    [Fact]
    public void FreshProgramsReplaceOldOnes()
    {
        var merged = Guide.Merged([Program("a", 0, 30), Program("b", 30, 60)], [Program("b", 40, 60), Program("c", 60, 90)]);
        Assert.Equal(["a", "b", "c"], merged.Select(program => program.Id));
        Assert.Equal(Noon.AddMinutes(40), merged[1].Start);
    }

    [Fact]
    public void WindowTimes()
    {
        var zone = TimeSpan.FromHours(1);
        var fixedZone = TimeZoneInfo.CreateCustomTimeZone("Test", zone, "Test", "Test");
        Assert.Equal(new DateTimeOffset(2026, 12, 28, 19, 30, 0, zone), Guide.HalfHour(new DateTimeOffset(2026, 12, 28, 19, 59, 59, zone)));
        Assert.Equal(new DateTimeOffset(2026, 12, 28, 20, 15, 0, zone), Guide.Evening(new DateTimeOffset(2026, 12, 28, 8, 0, 0, zone), fixedZone));
        Assert.Equal(new DateTimeOffset(2026, 12, 28, 20, 15, 0, zone), Guide.Evening(new DateTimeOffset(2026, 12, 28, 21, 0, 0, zone), fixedZone));
        Assert.Equal(new DateTimeOffset(2026, 12, 29, 20, 15, 0, zone), Guide.Evening(new DateTimeOffset(2026, 12, 28, 23, 0, 0, zone), fixedZone));
    }

    [Fact]
    public void GuideUsesTheOffsetOfTheRequestedDay()
    {
        var zone = TimeZoneInfo.FindSystemTimeZoneById("Europe/Berlin");
        var before = new DateTimeOffset(2027, 3, 27, 23, 0, 0, TimeSpan.FromHours(1));
        Assert.Equal(new DateTimeOffset(2027, 3, 28, 20, 15, 0, TimeSpan.FromHours(2)), Guide.Evening(before, zone));
        Assert.Equal(new DateTimeOffset(2027, 3, 28, 3, 0, 0, TimeSpan.FromHours(2)), Guide.AtLocal(new DateTime(2027, 3, 28, 2, 30, 0), zone));
        Assert.Equal(new DateTimeOffset(2027, 10, 31, 20, 15, 0, TimeSpan.FromHours(1)), Guide.Evening(new DateTimeOffset(2027, 10, 30, 23, 0, 0, TimeSpan.FromHours(2)), zone));
    }

    [Theory]
    [InlineData("", true)]
    [InlineData("kuste", true)]
    [InlineData("12", true)]
    [InlineData("1", false)]
    [InlineData("KRIMI", true)]
    [InlineData("sport", false)]
    public void ChannelSearch(string term, bool expected) => Assert.Equal(expected, Guide.Matches(
        new JellyfinItem { Id = "1", Name = "Küste TV", ChannelNumber = "12" }, Program("Krimi am Abend", 0, 30), term));

    // Abspielen

    private static PlaybackPlan Plan(string source, StreamOptions? options = null) => Client(new Recorder((HttpStatusCode.OK, "{}"))).Plan(
        "c", JellyfinJson.Decode<PlaybackInfoResponse>($$"""{"PlaySessionId":"s","MediaSources":[{"Id":"c",{{source}}}]}"""), options: options);

    private static StreamMethod[] Ways(PlaybackPlan plan) => [.. plan.Ordered(plan.Candidates.ToDictionary(way => way, _ => RangeSupport.Supported)).Select(way => way.Method)];

    [Fact]
    public void PlaylistFallsBackToTranscodeBeforeServer() => Assert.Equal([StreamMethod.Remote, StreamMethod.Transcode, StreamMethod.Server],
        Ways(Plan(""" "Protocol":"Http","Path":"https://tv.example/1.m3u8","LiveStreamId":"l","TranscodingUrl":"/videos/c/live.m3u8" """)));

    [Fact]
    public void SharedStreamIsNeverOpenedUnderItsInnerAddress() => Assert.Equal([StreamMethod.Server],
        Ways(Plan(""" "Protocol":"Http","Path":"http://10.0.0.5:8096/LiveTv/LiveStreamFiles/9f/stream.ts","LiveStreamId":"l" """)));

    // Qualität

    private const string Large = """ "Protocol":"File","Bitrate":25000000,"TranscodingUrl":"/videos/c/master.m3u8","MediaStreams":[{"Type":"Video","Height":2160},{"Type":"Audio","Codec":"dts"}] """;
    private const string Small = """ "Protocol":"File","Bitrate":4000000,"TranscodingUrl":"/videos/c/master.m3u8","MediaStreams":[{"Type":"Video","Height":720}] """;

    [Fact]
    public void OriginalPlaysDirectly()
    {
        var plan = Plan(Large);
        Assert.Equal([StreamMethod.Server, StreamMethod.Transcode], Ways(plan));
        Assert.False(plan.PrefersTranscode || plan.LacksTranscode);
    }

    [Fact]
    public void SmallerQualityLetsTheServerConvert() => Assert.Equal([StreamMethod.Transcode, StreamMethod.Server], Ways(Plan(Large, new StreamOptions(StreamQuality.FullHd))));

    [Fact]
    public void SmallFilesStayOriginal() => Assert.Equal([StreamMethod.Server, StreamMethod.Transcode], Ways(Plan(Small, new StreamOptions(StreamQuality.Hd))));

    [Fact]
    public void MissingConversionIsNoticed()
    {
        var plan = Plan(""" "Protocol":"File" """, new StreamOptions(StreamQuality.Sd));
        Assert.True(plan.LacksTranscode);
        Assert.Equal([StreamMethod.Server], Ways(plan));
    }

    [Fact]
    public void DtsIsConvertedOnlyWhenAsked()
    {
        Assert.Equal(StreamMethod.Transcode, Ways(Plan(Large, new StreamOptions(ServerConvertsDts: true)))[0]);
        Assert.Equal(StreamMethod.Server, Ways(Plan(Small, new StreamOptions(ServerConvertsDts: true)))[0]);
    }

    [Theory]
    [InlineData(null, 3_600_000_000L, 36_000_000_000L, 1080, true)]
    [InlineData(null, 9_000_000_000L, 36_000_000_000L, 1080, false)]
    [InlineData(8_000_000, null, null, 1088, true)]
    [InlineData(8_000_000, null, null, 2160, false)]
    [InlineData(null, null, null, 1080, false)]
    public void QualityKnowsWhatFits(int? bitrate, long? size, long? ticks, int height, bool expected) => Assert.Equal(expected, StreamQuality.FullHd.Fits(new JellyfinMediaSource
    {
        Bitrate = bitrate, Size = size, RunTimeTicks = ticks, MediaStreams = [new JellyfinStream { Type = "Video", Height = height }],
    }));

    [Fact]
    public async Task RequestAsksForTheWantedQuality()
    {
        var recorder = new Recorder((HttpStatusCode.OK, """{"MediaSources":[{"Id":"c"}]}"""));
        await Client(recorder).PlaybackPlan("1", cancel: TestContext.Current.CancellationToken);
        await Client(recorder).PlaybackPlan("1", options: new StreamOptions(StreamQuality.Hd, ServerConvertsDts: true), cancel: TestContext.Current.CancellationToken);
        await Client(recorder).PlaybackPlan("1", options: new StreamOptions(ForcesTranscode: true), cancel: TestContext.Current.CancellationToken);
        var (original, small, forced) = (JsonDocument.Parse(recorder.Bodies[0]).RootElement, JsonDocument.Parse(recorder.Bodies[1]).RootElement, JsonDocument.Parse(recorder.Bodies[2]).RootElement);
        Assert.True(original.GetProperty("EnableDirectPlay").GetBoolean());
        Assert.Equal(0, original.GetProperty("DeviceProfile").GetProperty("CodecProfiles").GetArrayLength());
        Assert.False(small.GetProperty("EnableDirectPlay").GetBoolean());
        Assert.Equal(5_000_000, small.GetProperty("MaxStreamingBitrate").GetInt32());
        Assert.Equal("720", small.GetProperty("DeviceProfile").GetProperty("CodecProfiles")[0].GetProperty("Conditions")[0].GetProperty("Value").GetString());
        Assert.DoesNotContain("dts", small.GetProperty("DeviceProfile").GetProperty("DirectPlayProfiles")[0].GetProperty("AudioCodec").GetString());
        Assert.Equal("ts", forced.GetProperty("DeviceProfile").GetProperty("TranscodingProfiles")[0].GetProperty("Container").GetString());
        Assert.False(forced.GetProperty("EnableDirectStream").GetBoolean());
    }

    [Fact]
    public void QualityTellsWhatArrives()
    {
        var uhd = new JellyfinMediaSource { MediaStreams = [new JellyfinStream { Type = "Video", Width = 3840, Height = 1606 }] };
        Assert.Equal([(3840, 1606), (3840, 1606), (2582, 1080), (1720, 720)], new[] { StreamQuality.Original, StreamQuality.Uhd, StreamQuality.FullHd, StreamQuality.Hd }.Select(quality => quality.Size(uhd)!.Value));
        Assert.Null(StreamQuality.Hd.Size(null));
        var smaller = Plan(Large.Replace("25000000", "60000000"), new StreamOptions(StreamQuality.Uhd));
        Assert.Equal(StreamMethod.Transcode, Ways(smaller)[0]);
        Assert.Equal("Dein Server verkleinert jetzt auf 4K · 25 Mbit/s.", smaller.QualityNote(StreamQuality.Uhd, StreamMethod.Transcode, true));
        Assert.Null(smaller.QualityNote(StreamQuality.Uhd, StreamMethod.Transcode, false));
        Assert.Equal("Der Server konnte gerade nicht verkleinern. Es läuft das Original.", smaller.QualityNote(StreamQuality.Uhd, StreamMethod.Server, false));
        Assert.Equal("Es läuft das Original.", Plan(Large).QualityNote(StreamQuality.Original, StreamMethod.Server, true));
    }

    [Fact]
    public void QualityNames()
    {
        Assert.Equal("4K · 40 Mbit/s", StreamQuality.UhdHigh.Title());
        Assert.Equal("Original (Direct Play)", StreamQuality.Original.Title());
        Assert.Equal("720p · 5 Mbit/s", StreamQuality.Hd.Title());
        Assert.Equal(4.5, StreamQuality.FullHd.GigabytesPerHour());
    }
}
