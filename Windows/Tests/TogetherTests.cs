using System.Text.Json.Nodes;
using PluuuPlayer.JellyfinKit;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Watch Party, Fernsteuerung und Aufnahmen. Dieselben Prüfungen gibt es in Kotlin und Swift.</summary>
public class TogetherTests
{
    private static readonly DateTimeOffset Noon = new(2026, 12, 29, 12, 0, 0, TimeSpan.Zero);

    [Fact]
    public void CodesAreEasyToRead()
    {
        var code = PartyCode.New(new Random(7));
        Assert.Equal(PartyCode.Length, code.Length);
        Assert.DoesNotContain(code, letter => "01IO".Contains(letter));
        Assert.Equal("AB3QL", PartyCode.Clean(" ab3-o1 "));

        PartyGroup[] groups = [new("a", "Filmabend", null, null), new("b", "Pluuu K7M2P", "Idle", ["Nela"]), new("c", "Pluuu zu lang", null, null)];
        Assert.Equal("b", PartyCode.Find(groups, "k7m 2p")?.GroupId);
        Assert.Null(PartyCode.Find(groups, "Filmabend"));
        Assert.Equal((null, "K7M2P"), (PartyCode.Of(groups[0]), PartyCode.Of(groups[1])));
    }

    [Fact]
    public void ClockTrustsTheShortestWay()
    {
        var clock = new PartyClock();
        Assert.Equal(Noon, clock.ToLocal(Noon));
        DateTimeOffset At(double milliseconds) => Noon.AddMilliseconds(milliseconds);
        // Der Server geht genau zehn Sekunden vor. Die zweite Messung hing auf dem Rückweg fest.
        clock.Add(At(0), At(10_020), At(10_021), At(41));
        clock.Add(At(100), At(10_120), At(10_121), At(941));
        Assert.Equal(TimeSpan.FromSeconds(10), clock.Offset);
        Assert.Equal(TimeSpan.FromMilliseconds(20), clock.Ping);
        Assert.Equal(Noon, clock.ToLocal(Noon.AddSeconds(10)));
        Assert.Equal(Noon.AddSeconds(10), clock.ToServer(Noon));
        for (var number = 0; number < 8; number++) clock.Add(At(0), At(5_050), At(5_050), At(100));
        Assert.Equal(TimeSpan.FromSeconds(5), clock.Offset);
    }

    [Fact]
    public void StaysTogether()
    {
        Assert.IsType<PartyStep.Stay>(PartyStep.For(100, 100.1, isPaced: false));
        Assert.Equal(1.06, Assert.IsType<PartyStep.Pace>(PartyStep.For(100, 100.3, isPaced: false)).Speed, 3);
        Assert.Equal(0.92, Assert.IsType<PartyStep.Pace>(PartyStep.For(101, 100, isPaced: false)).Speed, 3);
        // Läuft er schon schneller, gleicht er es ganz aus.
        Assert.IsType<PartyStep.Pace>(PartyStep.For(100, 100.1, isPaced: true));
        Assert.IsType<PartyStep.Stay>(PartyStep.For(100, 100.03, isPaced: true));
        Assert.Equal(new PartyStep.Jump(103), PartyStep.For(100, 103, isPaced: false));
    }

    [Fact]
    public void ReadsCommands()
    {
        var command = PartyCommand.Read(JsonNode.Parse("""
            {"GroupId":"1","PlaylistItemId":"AB-12","When":"2026-12-29T12:00:01.5000000Z","PositionTicks":620000000,"Command":"Unpause","EmittedAt":"2026-12-29T12:00:00.0000000Z"}
            """))!;
        Assert.Equal(new PartyCommand(PartyAction.Unpause, "ab12", Noon.AddSeconds(1.5), 62, Noon), command);
        Assert.Null(PartyCommand.Read(JsonNode.Parse("""{"Command":"Tanzen","When":"2026-12-29T12:00:01Z"}""")));
        Assert.Null(PartyCommand.Read(null));
    }

    [Fact]
    public void ReadsNews()
    {
        PartyNews? Read(string json) => PartyNews.Read(JsonNode.Parse(json));
        var joined = Assert.IsType<PartyNews.Joined>(Read("""{"GroupId":"A-1","Type":"GroupJoined","Data":{"GroupId":"A-1","GroupName":"Pluuu K7M2P","State":"Idle","Participants":["Nela","Theo"],"LastUpdatedAt":"x"}}"""));
        Assert.Equal(("a1", "K7M2P", 2), (joined.Group.GroupId, PartyCode.Of(joined.Group), joined.Group.Participants!.Count));
        Assert.Equal(new PartyNews.UserJoined("Theo"), Read("""{"GroupId":"a","Type":"UserJoined","Data":"Theo"}"""));
        Assert.Equal(new PartyNews.StateChanged("Waiting", "Buffer"), Read("""{"Type":"StateUpdate","Data":{"State":"Waiting","Reason":"Buffer"}}"""));
        Assert.IsType<PartyNews.Gone>(Read("""{"Type":"GroupDoesNotExist","Data":""}"""));
        Assert.IsType<PartyNews.Left>(Read("""{"Type":"NotInGroup","Data":""}"""));
        Assert.Null(Read("""{"Type":"Unbekannt"}"""));

        var queue = Assert.IsType<PartyNews.QueueChanged>(Read("""
            {"Type":"PlayQueue","Data":{"Reason":"NewPlaylist","LastUpdate":"2026-12-29T12:00:00Z","Playlist":[{"ItemId":"E-1","PlaylistItemId":"P1"},{"ItemId":"e2","PlaylistItemId":"p2"}],"PlayingItemIndex":1,"StartPositionTicks":50000000,"IsPlaying":true}}
            """)).Queue;
        Assert.Equal((new PartyQueue.Entry("e2", "p2"), 5d, true), (queue.Current, queue.StartSeconds, queue.IsPlaying));
        Assert.Null((queue with { Index = -1 }).Current);
    }

    [Fact]
    public void ReadsOrders()
    {
        var play = Assert.IsType<RemoteOrder.Play>(RemoteOrder.Read("Play", JsonNode.Parse("""{"ItemIds":["m1","m2"],"StartPositionTicks":300000000,"PlayCommand":"PlayNow","ControllingUserId":"x"}""")));
        Assert.Equal(["m1", "m2"], play.ItemIds);
        Assert.Equal((30d, 0), (play.StartSeconds, play.StartIndex));
        Assert.Equal(new RemoteOrder.Playstate("Seek", 12), RemoteOrder.Read("Playstate", JsonNode.Parse("""{"Command":"Seek","SeekPositionTicks":120000000}""")));
        Assert.Equal(new RemoteOrder.Playstate("PlayPause", null), RemoteOrder.Read("Playstate", JsonNode.Parse("""{"Command":"PlayPause"}""")));
        var volume = Assert.IsType<RemoteOrder.General>(RemoteOrder.Read("GeneralCommand", JsonNode.Parse("""{"Name":"SetVolume","Arguments":{"Volume":"40"}}""")));
        Assert.Equal(("SetVolume", "40"), (volume.Name, volume.Arguments["volume"]));
        Assert.Empty(Assert.IsType<RemoteOrder.General>(RemoteOrder.Read("GeneralCommand", JsonNode.Parse("""{"Name":"MoveUp"}"""))).Arguments);
        Assert.Null(RemoteOrder.Read("Play", JsonNode.Parse("""{"ItemIds":[]}""")));
        Assert.Null(RemoteOrder.Read("LibraryChanged", JsonNode.Parse("{}")));
        Assert.Null(RemoteOrder.Read("GeneralCommand", JsonNode.Parse("""{"Name":"SetVolume","Arguments":{"Volume":"30","volume":"35"}}""")));
    }

    [Fact]
    public void ReadsDevices()
    {
        var device = JellyfinJson.Decode<RemoteDevice>("""
            {"Id":"s1","DeviceId":"d","DeviceName":"Wohnzimmer","Client":"Pluuu Player","SupportsRemoteControl":true,"SupportedCommands":["SetVolume"],
             "NowPlayingItem":{"Id":"m1","Name":"Salzwind","Type":"Movie"},"PlayState":{"PositionTicks":900000000,"IsPaused":true,"VolumeLevel":40,"CanSeek":true,"MediaSourceId":"q2"}}
            """);
        Assert.Equal(("Wohnzimmer", 90d, true, "Salzwind"), (device.Name, device.Seconds, device.IsPaused, device.NowPlayingItem!.Title));
        Assert.True(device.Can("SetVolume"));
        Assert.False(device.Can("MoveUp"));
        Assert.Equal("q2", device.PlayState!.MediaSourceId);
    }

    [Fact]
    public void DeviceWithoutIdentifierNeverSwitchesToAnother()
    {
        var target = new RemoteDevice { Id = "alt" };
        Assert.Null(target.FindIn([new RemoteDevice { Id = "fremd" }]));
        Assert.Equal("alt", target.FindIn([new RemoteDevice { Id = "fremd" }, target])?.Id);
        Assert.Equal("neu", (target with { DeviceId = "tv" }).FindIn([new RemoteDevice { Id = "neu", DeviceId = "tv" }])?.Id);
    }

    [Fact]
    public void ReadsSocketMessages()
    {
        Assert.Equal("ForceKeepAlive", ServerSocket.Read("""{"MessageType":"ForceKeepAlive","Data":60}""")?.Type);
        Assert.Null(ServerSocket.Read("Hallo"));
        Assert.Null(ServerSocket.Read("[1]"));
        Assert.Equal([2d, 4, 8, 60, 60], new[] { 0, 1, 2, 5, 40 }.Select(count => ServerSocket.Pause(count).TotalSeconds));
        Uri Socket(string server) => new JellyfinClient(new Uri(server), new ClientInfo("Pluuu", "PC", "d 1", "1")).SocketUrl;
        Assert.Equal("wss://tv.example/jelly/socket?deviceId=d%201", Socket("https://tv.example/jelly/").AbsoluteUri);
        Assert.Equal("ws://192.168.1.5:8096/socket?deviceId=d%201", Socket("http://192.168.1.5:8096").AbsoluteUri);
    }

    [Fact]
    public void ReadsTimers()
    {
        var timer = JellyfinJson.Decode<RecordingTimer>("""{"Id":"t1","Name":"Salzwind","ProgramId":"g1","ChannelId":"c1","Status":"InProgress","StartDate":"2026-12-29T12:00:00.0000000Z","EndDate":"2026-12-29T13:30:00.0000000Z"}""");
        Assert.Equal((Noon, Noon.AddMinutes(90), true, true), (timer.Start, timer.End, timer.IsRunning, timer.IsOpen));
        Assert.False((timer with { Status = "Completed" }).IsOpen);
        Assert.Equal("2026-12-29T12:00:00.0000000Z", Moments.Write(Noon.ToOffset(TimeSpan.FromHours(2))));
        Assert.Null(Moments.Read("morgen"));
    }
}
