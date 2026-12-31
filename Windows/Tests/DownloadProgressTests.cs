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
            center.Every.Add(new Download { Item = Film, Folder = Path.GetTempPath(), State = DownloadState.Finished });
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

    [Fact(DisplayName = "Fehler 6: Downloads gehören dem Konto, das sie geladen hat")]
    public async Task DownloadsBelongToTheirAccount()
    {
        // Antwortet nie. So bleibt stehen, was gerade lädt, und man sieht, welches Konto gefragt hat.
        var asked = new System.Collections.Concurrent.ConcurrentQueue<string>();
        HttpClient Silent(string user) => new(new Answers(_ => { asked.Enqueue(user); return new TaskCompletionSource<HttpResponseMessage>().Task; }));
        using HttpClient a = Silent("A"), b = Silent("B");
        JellyfinClient first = Client(a, "A"), second = Client(b, "B");
        var active = first;
        var folder = Directory.CreateTempSubdirectory("pluuu-konten").FullName;
        try
        {
            var index = Path.Combine(folder, "downloads.json");
            var center = new DownloadCenter(() => active, () => new PlayerSettings { DownloadFolder = folder }, index);
            // Aus einer Fassung vor 0.16.1, noch ohne Angabe.
            center.Every.Add(new Download { Item = Film with { Id = "alt" }, Folder = Path.Combine(folder, "alt"), State = DownloadState.Finished });
            center.SessionChanged();
            center.Add(Film);
            Assert.Equal(["alt", "film"], center.All.Select(download => download.Id));
            Assert.Equal(["A"], asked);

            active = second;
            center.SessionChanged();
            Assert.Empty(center.All);
            Assert.Null(center["film"]);
            Assert.False(center.IsFinished("alt"));
            Assert.Equal(0, center.ActiveCount);
            Assert.Equal(["A"], asked);

            // Dasselbe noch einmal für das andere Konto, mit eigenem Ordner.
            center.Add(Film);
            // Die hängende Frage des alten Kontos darf das neue nicht aufhalten.
            await FakeServer.Until(() => asked.Count == 2);
            Assert.Equal(["A", "B"], asked);
            Assert.Equal(2, center.Every.Where(download => download.Id == "film").Select(download => download.Folder).Distinct().Count());
            center.Remove("film");
            Assert.Empty(center.All);

            active = first;
            var again = new DownloadCenter(() => active, () => new PlayerSettings { DownloadFolder = folder }, index);
            Assert.Equal(["alt", "film"], again.All.Select(download => download.Id));
            Assert.Equal(DownloadState.Waiting, again["film"]!.State);
        }
        finally { Directory.Delete(folder, recursive: true); }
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
            center.Every.Add(new Download { Item = Film, Folder = Path.GetTempPath(), State = DownloadState.Finished });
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
