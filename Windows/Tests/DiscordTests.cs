using System.Buffers.Binary;
using System.IO.Pipes;
using System.Text;
using System.Text.Json.Nodes;
using PluuuPlayer.Trackers;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Prüft die Anzeige in Discord gegen eine nachgebaute Gegenstelle, ohne echtes Discord.</summary>
public class DiscordTests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000);
    private static CancellationToken Cancel => TestContext.Current.CancellationToken;

    // Inhalt

    [Fact]
    public void RunningTitleHasTimeBar()
    {
        var json = DiscordActivity.Playing("Orbit Neun", "S2 E3 · Funkstille", 600, 3000, 1, false, Now, "https://image.tmdb.org/t/p/w500/a.jpg").Json();
        Assert.True(JsonNode.DeepEquals(JsonNode.Parse("""
            {"type":3,"status_display_type":2,"details":"Orbit Neun","state":"S2 E3 · Funkstille",
             "timestamps":{"start":1799999400000,"end":1800002400000},
             "assets":{"large_image":"https://image.tmdb.org/t/p/w500/a.jpg","large_text":"Orbit Neun"}}
            """), json), json.ToJsonString());
    }

    [Fact]
    public void FasterPlaybackEndsEarlier()
    {
        var activity = DiscordActivity.Playing("Nordlicht", null, 600, 3000, 2, false, Now);
        Assert.Equal(Now.AddSeconds(-300), activity.Start);
        Assert.Equal(Now.AddSeconds(1200), activity.End);
    }

    [Fact]
    public void PausedTitleHasNoClock()
    {
        var activity = DiscordActivity.Playing("Nordlicht", "2025", 600, 3000, 1, true, Now);
        Assert.Equal("Pausiert · 2025", activity.Subtitle);
        Assert.False(activity.Json().ContainsKey("timestamps"));
        Assert.Equal("Pausiert", DiscordActivity.Playing("Nordlicht", null, 600, 3000, 1, true, Now).Subtitle);
    }

    [Fact]
    public void UnknownLengthCountsUp()
    {
        var activity = DiscordActivity.Playing("Nordlicht", null, 60, 0, 1, false, Now);
        Assert.Equal((Now.AddSeconds(-60), null), (activity.Start, activity.End));
    }

    [Fact]
    public void AppOnlyNamesNoTitle()
    {
        var json = new DiscordActivity(null, null, Now).Json();
        Assert.False(json.ContainsKey("details"));
        Assert.Equal(0, (int)json["status_display_type"]!);
    }

    [Fact]
    public void OnlySeekingCountsAsChange()
    {
        DiscordActivity At(double position, double later) => DiscordActivity.Playing("Nordlicht", "2025", position, 3000, 1, false, Now.AddSeconds(later));
        Assert.True(At(610.4, 10).LooksLike(At(600, 0)));
        Assert.False(At(900, 10).LooksLike(At(600, 0)));
        Assert.False(At(600, 0).LooksLike(null));
        Assert.False(At(600, 0).LooksLike(At(600, 0) with { Title = "Neonregen" }));
        Assert.False(DiscordActivity.Playing("Nordlicht", "2025", 600, 3000, 1, true, Now).LooksLike(At(600, 0)));
    }

    [Fact]
    public void TextsFitDiscord()
    {
        Assert.Equal(2, DiscordActivity.Fit("M").Length);
        Assert.Equal("It", DiscordActivity.Fit("It"));
        Assert.Equal(128, DiscordActivity.Fit(new string('a', 300)).Length);
        var cut = DiscordActivity.Fit(new string('a', 126) + "🎬🎬");
        Assert.Equal(new string('a', 126) + "…", cut);
    }

    // Leitung

    /// <summary>Spielt das Discord-Programm: eine Verbindung nach der anderen.</summary>
    private sealed class FakeDiscord : IAsyncDisposable
    {
        public string Prefix { get; } = $"pluuu-test-{Guid.NewGuid():N}-";
        private NamedPipeServerStream? _pipe;

        public async Task Accept(int number = 0)
        {
            _pipe = new NamedPipeServerStream(Prefix + number, PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous);
            await _pipe.WaitForConnectionAsync(Cancel);
        }

        public async Task<(int Operation, JsonNode Message)> Read()
        {
            var header = new byte[8];
            await _pipe!.ReadExactlyAsync(header, Cancel).AsTask().WaitAsync(TimeSpan.FromSeconds(10), Cancel);
            var text = new byte[BinaryPrimitives.ReadInt32LittleEndian(header.AsSpan(4))];
            await _pipe.ReadExactlyAsync(text, Cancel);
            return (BinaryPrimitives.ReadInt32LittleEndian(header), JsonNode.Parse(text)!);
        }

        public async Task Write(int operation, string json)
        {
            var text = Encoding.UTF8.GetBytes(json);
            var header = new byte[8];
            BinaryPrimitives.WriteInt32LittleEndian(header, operation);
            BinaryPrimitives.WriteInt32LittleEndian(header.AsSpan(4), text.Length);
            // Absichtlich in zwei Teilen, wie es bei einer Leitung vorkommen darf.
            await _pipe!.WriteAsync(header, Cancel);
            await _pipe.WriteAsync(text, Cancel);
        }

        public async Task Greet()
        {
            var (operation, hello) = await Read();
            Assert.Equal(0, operation);
            Assert.True(JsonNode.DeepEquals(JsonNode.Parse("""{"v":1,"client_id":"42"}"""), hello), hello.ToJsonString());
            await Write(1, """{"cmd":"DISPATCH","evt":"READY","data":{"v":1}}""");
        }

        /// <summary>Titel der nächsten Anzeige, null beim Wegnehmen.</summary>
        public async Task<string?> Shown()
        {
            var (operation, message) = await Read();
            Assert.Equal(1, operation);
            Assert.Equal("SET_ACTIVITY", (string?)message["cmd"]);
            Assert.Equal(Environment.ProcessId, (int)message["args"]!["pid"]!);
            return (string?)message["args"]!["activity"]?["details"];
        }

        public ValueTask DisposeAsync() => _pipe?.DisposeAsync() ?? ValueTask.CompletedTask;
    }

    private static DiscordLink Link(FakeDiscord discord, double pause = 0.05) =>
        new("42", discord.Prefix, TimeSpan.FromSeconds(pause), TimeSpan.FromSeconds(0.1));

    private static async Task Reaches(DiscordLink link, DiscordState state)
    {
        for (var i = 0; link.State != state && i < 200; i++) await Task.Delay(25, Cancel);
        Assert.Equal(state, link.State);
    }

    [Fact]
    public async Task ShowsAndClears()
    {
        await using var discord = new FakeDiscord();
        using var link = Link(discord);
        link.Show(new DiscordActivity("Nordlicht"));
        await discord.Accept();
        await discord.Greet();
        Assert.Equal("Nordlicht", await discord.Shown());
        Assert.Equal(DiscordState.Connected, link.State);
        link.Show(null);
        Assert.Null(await discord.Shown());
    }

    [Fact]
    public async Task OnlyNewestChangeIsSent()
    {
        await using var discord = new FakeDiscord();
        using var link = Link(discord, pause: 0.6);
        link.Show(new DiscordActivity("Eins"));
        await discord.Accept();
        await discord.Greet();
        Assert.Equal("Eins", await discord.Shown());
        foreach (var title in new[] { "Zwei", "Drei", "Vier" }) link.Show(new DiscordActivity(title));
        Assert.Equal("Vier", await discord.Shown());
    }

    [Fact]
    public async Task AnswersPing()
    {
        await using var discord = new FakeDiscord();
        using var link = Link(discord);
        await discord.Accept();
        await discord.Greet();
        await discord.Write(3, """{"a":1}""");
        var (operation, message) = await discord.Read();
        Assert.Equal((4, 1), (operation, (int)message["a"]!));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task ReconnectsAndShowsAgain(bool saysGoodbye)
    {
        await using var discord = new FakeDiscord();
        using var link = Link(discord);
        link.Show(new DiscordActivity("Nordlicht"));
        await discord.Accept();
        await discord.Greet();
        Assert.Equal("Nordlicht", await discord.Shown());
        if (saysGoodbye) await discord.Write(2, """{"code":1000,"message":""}""");
        if (saysGoodbye) await Reaches(link, DiscordState.Searching);
        await discord.DisposeAsync();
        await discord.Accept(number: 1);
        await discord.Greet();
        Assert.Equal("Nordlicht", await discord.Shown());
    }

    [Fact]
    public async Task UnknownAppIsReported()
    {
        await using var discord = new FakeDiscord();
        using var link = Link(discord);
        await discord.Accept();
        await discord.Read();
        await discord.Write(2, """{"code":4000,"message":"Invalid Client ID"}""");
        await Reaches(link, DiscordState.Rejected);
    }

    [Fact]
    public async Task TurningOffClearsAtOnce()
    {
        await using var discord = new FakeDiscord();
        var link = Link(discord, pause: 30);
        link.Show(new DiscordActivity("Nordlicht"));
        await discord.Accept();
        await discord.Greet();
        Assert.Equal("Nordlicht", await discord.Shown());
        link.Dispose();
        Assert.Null(await discord.Shown());
        await link.Ended.WaitAsync(TimeSpan.FromSeconds(5), Cancel);
    }
}
