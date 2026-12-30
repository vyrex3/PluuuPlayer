using System.Collections.Concurrent;
using System.Net;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Tests;

/// <summary>Nachgespielter Jellyfin. Antworten lassen sich zurückhalten, um zu sehen, was eine verspätete anrichtet.</summary>
internal sealed class FakeServer : HttpMessageHandler
{
    private readonly ConcurrentDictionary<string, (string Text, HttpStatusCode Status)> _answers = [];
    private readonly ConcurrentDictionary<string, TaskCompletionSource> _gates = [];
    private readonly ConcurrentQueue<string> _requests = new();

    /// <summary>Antwort zu „GET /Sessions“.</summary>
    public void Answer(string key, string text, HttpStatusCode status = HttpStatusCode.OK) => _answers[key] = (text, status);
    /// <summary>Antwort, die erst gilt, nachdem nach <paramref name="trigger"/> gefragt wurde.</summary>
    public void AnswerAfter(string trigger, string key, string text) => _later[trigger] = (key, text);
    private readonly ConcurrentDictionary<string, (string Key, string Text)> _later = [];
    /// <summary>Anfragen kommen an, die Antwort von jetzt geht aber erst mit <see cref="Release"/> hinaus.</summary>
    public void Hold(string key) => _gates[key] = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
    public void Release(string key) { if (_gates.TryRemove(key, out var gate)) gate.SetResult(); }
    /// <summary>Anfragen, zu denen alle Teile passen. Darin stehen Weg, Angaben und Inhalt.</summary>
    public int Count(params string[] parts) => _requests.Count(request => parts.All(part => request.Contains(part, StringComparison.Ordinal)));

    public JellyfinClient Client() => new(new Uri("https://server.example"), new ClientInfo("Pluuu", "PC", "probe", "1"), http: new HttpClient(this, disposeHandler: false));

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel)
    {
        var key = $"{request.Method} {request.RequestUri!.AbsolutePath}";
        if (_later.TryRemove(key, out var next)) Answer(next.Key, next.Text);
        var body = request.Content is null ? "" : await request.Content.ReadAsStringAsync(cancel);
        var (text, status) = _answers.GetValueOrDefault(key, ("{}", HttpStatusCode.OK));
        var gate = _gates.GetValueOrDefault(key);
        _requests.Enqueue($"{key} {request.RequestUri.Query} {body}");
        if (gate is not null) await gate.Task.WaitAsync(cancel);
        return new HttpResponseMessage(status) { Content = new StringContent(text), RequestMessage = request };
    }

    public static async Task Until(Func<bool> isDone)
    {
        for (var tries = 0; tries < 250 && !isDone(); tries++) await Task.Delay(20);
        Xunit.Assert.True(isDone(), "Das ist nicht eingetreten.");
    }

    /// <summary>Zeit für alles, was noch unterwegs ist.</summary>
    public static Task Settle() => Task.Delay(300);
}
