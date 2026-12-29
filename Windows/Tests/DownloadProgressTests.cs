using PluuuPlayer.Core;
using PluuuPlayer.JellyfinKit;
using Xunit;

namespace PluuuPlayer.Tests;

public class DownloadProgressTests
{
    private sealed class Answers(Func<HttpRequestMessage, Task<HttpResponseMessage>> send) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel) => send(request);
    }

    private static JellyfinClient Client(HttpClient http, string user) =>
        new(new Uri("https://server.example"), new ClientInfo("Pluuu", "PC", "d", "1"), new Credentials(user, user, "test"), http);
    private static JellyfinItem Film => JellyfinJson.Decode<JellyfinItem>("""{"Type":"Movie","Id":"film"}""");
    private static HttpResponseMessage Reply() => new() { Content = new StringContent("{}") };

    [Fact]
    public async Task OfflineProgressBelongsOnlyToItsAccount()
    {
        using var a = new HttpClient(new Answers(_ => Task.FromResult(Reply())));
        var calls = 0;
        using var b = new HttpClient(new Answers(_ => { calls++; return Task.FromResult(Reply()); }));
        var first = Client(a, "A");
        var active = first;
        var index = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N") + ".json");
        try
        {
            var center = new DownloadCenter(() => active, () => new PlayerSettings(), index);
            center.All.Add(new Download { Item = Film, Folder = Path.GetTempPath(), State = DownloadState.Finished });
            center.Remember(45, 600, Film);
            active = Client(b, "B");
            Assert.Null(center.Position(Film));
            await center.SyncPositions();
            Assert.Equal(0, calls);
            center.Remember(90, 600, Film);
            Assert.Equal(90, center.Position(Film));
            active = first;
            Assert.Equal(45, center.Position(Film));
        }
        finally { File.Delete(index); }
    }

    [Fact]
    public async Task OldAcknowledgementKeepsNewerPosition()
    {
        var request = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
        var called = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        using var http = new HttpClient(new Answers(_ => { called.TrySetResult(); return request.Task; }));
        var client = Client(http, "A");
        var index = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N") + ".json");
        try
        {
            var center = new DownloadCenter(() => client, () => new PlayerSettings(), index);
            center.All.Add(new Download { Item = Film, Folder = Path.GetTempPath(), State = DownloadState.Finished });
            center.Remember(45, 600, Film);
            var saving = center.SyncPositions();
            await called.Task.WaitAsync(TestContext.Current.CancellationToken);
            center.Remember(90, 600, Film);
            request.SetResult(Reply());
            await saving.WaitAsync(TestContext.Current.CancellationToken);
            Assert.Equal(90, center.Position(Film));
        }
        finally { File.Delete(index); }
    }
}
