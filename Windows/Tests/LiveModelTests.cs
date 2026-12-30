using System.Net;
using PluuuPlayer.Core;
using PluuuPlayer.JellyfinKit;
using Xunit;

namespace PluuuPlayer.Tests;

public class LiveModelTests
{
    private sealed class Unavailable : HttpMessageHandler
    {
        public int Count;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel)
        {
            Interlocked.Increment(ref Count);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.ServiceUnavailable));
        }
    }

    [Fact]
    public async Task ProgramsRespectBackoffEvenIfViewAsksAgain()
    {
        using var service = new Unavailable();
        using var http = new HttpClient(service);
        var model = new LiveModel(new JellyfinClient(new Uri("https://server.example"), new ClientInfo("Pluuu", "PC", "d", "1"), http: http));
        var now = DateTimeOffset.UtcNow;
        var first = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        void Need() => model.Need(["sender"], now, now.AddHours(4));
        model.ProgramsChanged += () => { if (service.Count < 4) Need(); first.TrySetResult(); };
        Need();
        await first.Task.WaitAsync(TestContext.Current.CancellationToken);
        await Task.Delay(350, TestContext.Current.CancellationToken);
        Assert.Equal(1, service.Count);
    }
}
