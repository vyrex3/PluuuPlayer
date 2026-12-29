using PluuuPlayer.Core;
using PluuuPlayer.JellyfinKit;
using Xunit;

namespace PluuuPlayer.Tests;

public class RecordingCenterTests
{
    private sealed class DelayedServer : HttpMessageHandler
    {
        public readonly TaskCompletionSource FirstRequested = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public readonly TaskCompletionSource AnswerFirst = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private int _calls;

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel)
        {
            var json = """{"Items":[]}""";
            if (request.RequestUri!.AbsolutePath == "/LiveTv/Timers")
            {
                if (Interlocked.Increment(ref _calls) == 1)
                {
                    FirstRequested.SetResult();
                    await AnswerFirst.Task.WaitAsync(cancel);
                    json = """{"Items":[{"Id":"alt","Status":"New"}]}""";
                }
                else json = """{"Items":[{"Id":"neu","Status":"New"}]}""";
            }
            return new HttpResponseMessage { Content = new StringContent(json), RequestMessage = request };
        }
    }

    [Fact]
    public async Task ForcedReloadWaitsForOutstandingRequest()
    {
        using var server = new DelayedServer();
        using var http = new HttpClient(server);
        var client = new JellyfinClient(new Uri("https://server.example"), new ClientInfo("Pluuu", "PC", "d", "1"), http: http);
        var center = new RecordingCenter(client);
        var first = center.Open();
        await server.FirstRequested.Task.WaitAsync(TestContext.Current.CancellationToken);
        var forced = center.Open(isForced: true);
        try { Assert.False(forced.IsCompleted); }
        finally { server.AnswerFirst.TrySetResult(); }
        await Task.WhenAll(first, forced).WaitAsync(TestContext.Current.CancellationToken);
        Assert.Equal("neu", Assert.Single(center.Timers!).Id);
    }
}
