using System.Collections.Concurrent;
using PluuuPlayer.Core;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Player;
using Xunit;

namespace PluuuPlayer.Tests;

public class PartyCenterTests
{
    private sealed class DelayedServer : HttpMessageHandler
    {
        public readonly TaskCompletionSource PermissionRequested = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public readonly TaskCompletionSource Allow = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public readonly ConcurrentQueue<string> Requests = new();

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel)
        {
            var path = request.RequestUri!.AbsolutePath;
            Requests.Enqueue(path);
            if (path == "/Users/Me") await Wait();
            return new HttpResponseMessage { Content = new StringContent("""{"Policy":{"SyncPlayAccess":"CreateAndJoinGroups"}}"""), RequestMessage = request };

            async Task Wait()
            {
                PermissionRequested.SetResult();
                await Allow.Task.WaitAsync(cancel);
            }
        }
    }

    [Fact]
    public async Task LeaveDuringJoinDoesNotStartNewParty()
    {
        using var server = new DelayedServer();
        using var http = new HttpClient(server);
        var client = new JellyfinClient(new Uri("https://server.example"), new ClientInfo("Pluuu", "PC", "d", "1"), http: http);
        var center = new PartyCenter(new PlaybackController());
        var joining = center.Start(client);
        await server.PermissionRequested.Task.WaitAsync(TestContext.Current.CancellationToken);
        var leaving = center.Leave();
        try { Assert.False(leaving.IsCompleted); }
        finally { server.Allow.TrySetResult(); }
        await Task.WhenAll(joining, leaving).WaitAsync(TestContext.Current.CancellationToken);
        Assert.Equal(PartyPhase.None, center.Phase);
        Assert.DoesNotContain("/SyncPlay/New", server.Requests);
        Assert.Equal(["/Users/Me", "/SyncPlay/Leave"], server.Requests);
    }
}
