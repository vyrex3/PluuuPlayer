using System.Text.Json;
using PluuuPlayer.JellyfinKit;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Was die Fernbedienung über den Film auf dem anderen Gerät zeigt. Dieselben Prüfungen gibt es in Kotlin und Swift.</summary>
public class RemoteReportTests
{
    private const string Streams = """
        [{"Type":"Video","Codec":"hevc","Width":3840,"Height":1600,"VideoRangeType":"DOVIWithHDR10"},
        {"Type":"Audio","Index":1,"Codec":"truehd","Channels":8,"Language":"deu","IsDefault":true},{"Type":"Audio","Index":2,"Codec":"ac3","Channels":6,"Language":"eng"},
        {"Type":"Subtitle","Index":3,"Language":"deu"}]
        """;

    private static T Read<T>(string json) => JsonSerializer.Deserialize<T>(json, JellyfinJson.Options)!;

    private static RemoteDevice Device(string client = "Pluuu Player", string version = "0.15.2", string item = """{"Id":"m1","Type":"Movie"}""", string commands = """["SetAudioStreamIndex","SetSubtitleStreamIndex"]""") => Read<RemoteDevice>(
        $$$"""{"Id":"s1","DeviceId":"tv","DeviceName":"Wohnzimmer","Client":"{{{client}}}","ApplicationVersion":"{{{version}}}","SupportedCommands":{{{commands}}},"NowPlayingItem":{{{item}}},"PlayState":{"MediaSourceId":"q1","AudioStreamIndex":2,"PlayMethod":"DirectPlay"}}""");

    private static JellyfinItem Title(string sources) => Read<JellyfinItem>($$$"""{"Id":"m1","Type":"Movie","MediaSources":{{{sources}}}}""");
    private static RemoteState State(RemoteDevice device, JellyfinItem? details = null, RemoteReport? report = null) => new(device, details, report, code => code switch { "deu" => "Deutsch", "eng" => "Englisch", _ => null });

    private static readonly RemoteReport Report = new()
    {
        Device = "tv", Item = "m1", Labels = ["4K", "Dolby Vision"], Picture = "3840 × 2160", Sound = "TrueHD Atmos 7.1 → PCM 7.1", File = "Blu-ray Remux · MKV", Way = "Original, direkt",
        Audio = [new("0", "Deutsch", true), new("1", "Englisch")], Subtitles = [new("-1", "Aus", true)], Chapters = [new(0, "Vorspann"), new(95.5, "Das Signal")], Quality = "FullHdHigh", Layout = "Surround51",
        Upscaling = [new("Off", "Aus"), new("Sharp", "Scharf", true)], UpscalingStatus = "720 wird hochgerechnet",
    };

    [Fact]
    public void TheReportSurvivesTheTrip()
    {
        Assert.Equivalent(Report, RemoteReport.Read(Report.ToText()), strict: true);
        // So schreiben ihn Kotlin und Swift.
        Assert.Contains("\"item\":\"m1\"", Report.ToText());
        Assert.Contains("\"isOn\":true", Report.ToText());
        // So kommt sie von einer neueren Fassung an, die mehr erzählt.
        Assert.Equal("m2", RemoteReport.Read("""{"device":"tv","item":"m2","wetter":"schön"}""")?.Item);
        Assert.Null(RemoteReport.Read("Hallo"));
        Assert.Null(RemoteReport.Read("""{"item":"m2"}"""));
    }

    [Fact]
    public void OrdersSurviveTheTrip()
    {
        PluuuOrder[] orders = [new PluuuOrder.Layout(AudioLayout.Atmos), new PluuuOrder.Quality(StreamQuality.FullHdHigh), new PluuuOrder.Audio("s3"), new PluuuOrder.Subtitles("-1"), new PluuuOrder.Report("a=b"), new PluuuOrder.Upscaling("sharp")];
        foreach (var order in orders) Assert.Equal(order, PluuuOrder.Read(order.Text));
        Assert.Equal("qualitaet=FullHdHigh", orders[1].Text);
        foreach (var text in new[] { "ton=Quadro", "ton=1", "qualitaet=8K", "tonspur=", "Hallo", "" }) Assert.Null(PluuuOrder.Read(text));
    }

    [Fact]
    public void VersionsCompareAsNumbers()
    {
        Assert.True(RemoteDevice.IsAtLeast("0.15.10", "0.15.9"));
        Assert.True(RemoteDevice.IsAtLeast("0.16", "0.15.2"));
        Assert.True(RemoteDevice.IsAtLeast("0.15.2", "0.15.2"));
        Assert.False(RemoteDevice.IsAtLeast("0.10.0", "0.15.2"));
        Assert.False(RemoteDevice.IsAtLeast(null, "0.15.2"));
        Assert.True(Device().Reports);
        Assert.False(Device(version: "0.15.1").Reports);
        Assert.False(Device(client: "Jellyfin Web", version: "10.11").Reports);
    }

    [Fact]
    public void TheDeviceKnowsBest()
    {
        var state = State(Device(), Title($$$"""[{"Id":"q1","Container":"mkv","MediaStreams":{{{Streams}}}}]"""), Report);
        Assert.Equal(["4K", "Dolby Vision"], state.Labels);
        Assert.Equal("TrueHD Atmos 7.1 → PCM 7.1", state.Sound);
        Assert.Equal("Blu-ray Remux · MKV", state.File);
        Assert.Equal(["Deutsch", "Englisch"], state.Audio.Select(choice => choice.Name));
        Assert.Equal((StreamQuality.FullHdHigh, AudioLayout.Surround51), (state.Quality, state.Layout));
        Assert.All([state.AudioNote, state.SubtitleNote, state.LayoutNote, state.QualityNote], Assert.Null);
        Assert.Equal(["Vorspann", "Das Signal"], state.Chapters([], 7200).Select(part => part.Title));
        Assert.Equal("Vom Server", Assert.Single(state.Chapters([new Chapter(0, "Vom Server")], 7200)).Title);
    }

    [Fact]
    public void AReportAboutSomethingElseDoesNotCount()
    {
        Assert.Null(State(Device(item: """{"Id":"m2","Type":"Movie"}"""), report: Report).Report);
        Assert.Null(State(Device(), report: Report with { Device = "handy" }).Report);
    }

    [Fact]
    public void UpscalingComesFromTheDevice()
    {
        Assert.Equal("hochskalieren=Sharp", new PluuuOrder.Upscaling("Sharp").Text);
        var (able, waiting) = (State(Device(version: "0.20.0"), report: Report), State(Device(version: "0.20.0")));
        Assert.Null(able.UpscalingNote);
        Assert.Equal("Scharf", able.Upscaling.Single(choice => choice.IsOn).Name);
        Assert.Equal("Das Gerät hat noch nicht geantwortet.", waiting.UpscalingNote);
        Assert.Equal("Dieses Gerät kann nicht hochskalieren.", State(Device(version: "0.20.0"), report: Report with { Upscaling = [] }).UpscalingNote);
        Assert.Equal("Braucht dort Pluuu Player 0.20.0, es läuft 0.19.0.", State(Device(version: "0.19.0"), report: Report with { Upscaling = [] }).UpscalingNote);
    }

    [Fact]
    public void WithoutAReportTheServerHelps()
    {
        var state = State(Device(version: "0.13.0"), Title($$$"""[{"Id":"q0","MediaStreams":[]},{"Id":"q1","Name":"Film.2160p.Remux","Container":"mkv,webm","MediaStreams":{{{Streams}}}}]"""));
        Assert.Equal("q1", state.Source?.Id);
        Assert.Equal("4K · Dolby Vision · HEVC", state.Picture);
        Assert.Equal("Original", state.Way);
        Assert.Equal([("Deutsch · Dolby TrueHD · 7.1 · Lossless", false), ("Englisch · Dolby Digital · 5.1", true)], state.Audio.Select(choice => (choice.Name, choice.IsOn)));
        Assert.Equal("Englisch · Dolby Digital · 5.1", state.Sound);
        Assert.Equal([("Aus", true), ("Deutsch", false)], state.Subtitles.Select(choice => (choice.Name, choice.IsOn)));
        Assert.Null(state.AudioNote);
        Assert.Equal("Braucht dort Pluuu Player 0.15.2, es läuft 0.13.0.", state.QualityNote);
        Assert.Equal("Braucht dort Pluuu Player 0.15.0, es läuft 0.13.0.", state.LayoutNote);
    }

    [Theory]
    [InlineData("""[{"Id":"q1","Name":"Online"}]""")]
    [InlineData("[]")]
    public void TheSessionKnowsTheTracksOfOnlineSources(string sources)
    {
        // Am Titel selbst nennt der Server die Quelle ohne Spuren oder gar nicht.
        var state = State(Device(item: $$$"""{"Id":"m1","Type":"Movie","MediaStreams":{{{Streams}}}}"""), Title(sources));
        Assert.Equal(2, state.Audio.Count);
        Assert.Equal("4K · Dolby Vision · HEVC", state.Picture);
    }

    [Fact]
    public void WhatIsMissingSaysWhy()
    {
        var other = State(Device("Jellyfin Web", "10.11.1", commands: "[]"), Title($$$"""[{"Id":"q1","MediaStreams":{{{Streams}}}}]"""));
        Assert.Equal("Dieses Gerät lässt sich nicht umstellen.", other.AudioNote);
        Assert.Equal("Geht nur, wenn dort Pluuu Player läuft.", other.LayoutNote);
        Assert.Equal("Geht nur, wenn dort Pluuu Player läuft.", other.QualityNote);
        var unknown = State(Device());
        Assert.Equal("Zu diesem Titel sind keine Tonspuren bekannt.", unknown.AudioNote);
        Assert.Equal("Dieser Titel hat keine Untertitel.", unknown.SubtitleNote);
        // Zum Springen gibt es immer etwas.
        Assert.Equal("Abschnitt 1", unknown.Chapters([], 7200)[0].Title);
    }

    [Fact]
    public void ConvertedFilmsSayWhatChanged()
    {
        var state = State(Read<RemoteDevice>("""{"Id":"s1","Client":"Pluuu Player","NowPlayingItem":{"Id":"m1"},"PlayState":{"PlayMethod":"Transcode"},"TranscodingInfo":{"VideoCodec":"h264","IsVideoDirect":false,"AudioCodec":"aac","IsAudioDirect":true}}"""));
        Assert.Equal("Vom Server umgewandelt: H264", state.Way);
        Assert.Equal(["Umgewandelt: H264"], state.Labels);
    }
}
