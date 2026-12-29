using PluuuPlayer.Core;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Player;
using Xunit;

namespace PluuuPlayer.Tests;

public class ConnectCenterTests
{
    private sealed class DelayedDevices : HttpMessageHandler
    {
        public readonly TaskCompletionSource<HttpResponseMessage> Response = new(TaskCreationOptions.RunContinuationsAsynchronously);
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel) => Response.Task;
    }

    [Fact]
    public async Task DeviceListDoesNotReappearAfterSignOut()
    {
        using var server = new DelayedDevices();
        using var http = new HttpClient(server);
        var client = new JellyfinClient(new Uri("https://server.example"), new ClientInfo("Pluuu", "PC", "d", "1"), http: http);
        var center = new ConnectCenter(new PartyCenter(new PlaybackController()));
        // Nur den Test-Client setzen, keine Netzwerkverbindung per WebSocket starten.
        typeof(ConnectCenter).GetField("_client", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance)!.SetValue(center, client);
        var loading = center.Look();
        center.Open(null, false);
        server.Response.SetResult(new HttpResponseMessage { Content = new StringContent("""[{"Id":"alt","SupportsRemoteControl":true}]""") });
        await loading.WaitAsync(TestContext.Current.CancellationToken);
        Assert.Null(center.Devices);
        Assert.Null(center.Target);
    }
}
