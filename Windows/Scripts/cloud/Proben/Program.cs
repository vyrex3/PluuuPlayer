// Beobachtungen an der unveränderten App. Alle Serverantworten werden hier nachgestellt.
using System.Net;
using System.Text.Json.Nodes;
using PluuuPlayer.Core;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Player;
using PluuuPlayer.Trackers;

static async Task Probe(string name, Func<Task<string>> run)
{
    try { Console.WriteLine($"PROBE {name} | {await run()}"); }
    catch (Exception error) { Console.WriteLine($"PROBE {name} | {error.GetType().Name} in {error.TargetSite?.Name}"); }
}

static JellyfinClient Client(HttpClient http) => new(new UriBuilder().Uri, new("Probe", "PC", "Probe", "0"), http: http);
static HttpResponseMessage Reply(string text, HttpStatusCode status = HttpStatusCode.OK) => new(status) { Content = new StringContent(text) };

await Probe("Watch Party nach Fehler beim Wiedereinstieg", async () =>
{
    var lists = 0;
    using var http = new HttpClient(new Answers(path => Task.FromResult(path switch
    {
        "/SyncPlay/List" when ++lists == 1 => Reply("""[{"GroupId":"g","GroupName":"Pluuu ABCDE"}]"""),
        "/SyncPlay/List" => Reply("{}", HttpStatusCode.ServiceUnavailable),
        "/Items/film" => Reply("""{"Id":"film","Type":"Movie"}"""),
        _ => Reply("{}"),
    })));
    var party = new PartyCenter(new PlaybackController());
    await party.Join(Client(http), "ABCDE");
    party.Receive("SyncPlayGroupUpdate", JsonNode.Parse("""{"Type":"PlayQueue","Data":{"PlayingItemIndex":0,"Playlist":[{"ItemId":"film","PlaylistItemId":"s"}]}}"""));
    var before = party.CanReturn;
    party.Return();
    var report = $"Listen={lists}, Knopf vorher={before}, nach 503={party.CanReturn}, aktiv={party.IsActive}, Fehler sichtbar={party.Failure != null}";
    await party.Leave();
    return report;
});
await Probe("Fernbedienung ohne Geraetekennung", async () =>
{
    using var http = new HttpClient(new Answers(_ => Task.FromResult(Reply("""[{"Id":"B","SupportsRemoteControl":true}]"""))));
    var center = new ConnectCenter(new PartyCenter(new PlaybackController()));
    // Nur den Test-Client einsetzen. Es wird keine WebSocket-Verbindung geöffnet.
    typeof(ConnectCenter).GetField("_client", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance)!.SetValue(center, Client(http));
    center.Choose(new RemoteDevice { Id = "A" });
    await center.Look();
    var next = center.Target?.Id;
    center.Open(null, false);
    return $"Ziel vorher=A, jetzt={next}, Geraete nach Abmelden={center.Devices?.Count}";
});
await Probe("Verspaetete Folgen nach Verlassen", async () =>
{
    var writes = 0;
    var pending = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
    var requested = false;
    using var http = new HttpClient(new Answers(path =>
    {
        if (path == "/SyncPlay/List") return Task.FromResult(Reply("""[{"GroupId":"g","GroupName":"Pluuu ABCDE"}]"""));
        if (path == "/Shows/serie/Episodes") { requested = true; return pending.Task; }
        if (path == "/SyncPlay/SetNewQueue") Interlocked.Increment(ref writes);
        return Task.FromResult(Reply("{}"));
    }));
    var party = new PartyCenter(new PlaybackController());
    await party.Join(Client(http), "ABCDE");
    party.Play(JellyfinJson.Decode<JellyfinItem>("""{"Type":"Episode","Id":"folge","SeriesId":"serie"}"""), 0);
    await party.Leave();
    pending.SetResult(Reply("""{"Items":[]}"""));
    await Task.Delay(750);
    return $"Folgen angefordert={requested}, Party aktiv={party.IsActive}, gesendete Warteschlangen nach Verlassen={writes}";
});
await Probe("Leere Trefferseite", () => Task.FromResult($"Treffer={JellyfinJson.Decode<ItemsPage>("{}").Items.Count}"));
await Probe("Fernsteuerung mit Volume und volume", () =>
{
    var order = RemoteOrder.Read("GeneralCommand", JsonNode.Parse("""{"Name":"SetVolume","Arguments":{"Volume":"30","volume":"35"}}"""));
    return Task.FromResult($"Gelesen={order is not null}");
});
await Probe("AniList mit unpassender Antwort", async () =>
{
    using var http = new HttpClient(new Answers(_ => Task.FromResult(Reply("""{"data":[]}"""))));
    var found = await new CharacterService("0", http).Load("Probe", null, null, false, new Dictionary<string, string> { ["anilist"] = "1" });
    return $"Figuren={found.Count}";
});
await Probe("Discord-Cover mit zu grosser Kennung", async () =>
{
    using var http = new HttpClient(new Answers(_ => Task.FromResult(Reply("""{"data":{"Page":{"media":[{"id":3000000000,"title":{"romaji":"Probe"}}]}}}"""))));
    var result = await new PosterFinder("0", http: http).Find("Probe", false, true, new Dictionary<string, string>());
    return $"Bild vorhanden={result is not null}";
});
await Probe("Ungueltige Bildadresse", async () =>
{
    var result = await ImageStore.Take(Uri.UriSchemeHttps + Uri.SchemeDelimiter + "[", 160);
    return $"Bild vorhanden={result is not null}";
});
await Probe("Programm bei HTTP 503", async () =>
{
    var count = 0;
    using var http = new HttpClient(new Answers(_ =>
    {
        count++;
        return Task.FromResult(Reply("{}", HttpStatusCode.ServiceUnavailable));
    }));
    var model = new LiveModel(Client(http));
    var now = DateTimeOffset.UtcNow;
    void Need() => model.Need(["sender"], now, now.AddHours(4));
    // Wie ChannelGrid.Update, aber auf vier Versuche begrenzt.
    model.ProgramsChanged += () => { if (count < 4) Need(); };
    Need();
    await Task.Delay(1500);
    return $"{count} Aufrufe in 1,5 s bei vorgesehener Pause von 30 s";
});
await Probe("Aufnahme waehrend alter Listenabfrage", async () =>
{
    var count = 0;
    var pending = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
    using var http = new HttpClient(new Answers(path =>
    {
        if (path == "/LiveTv/Recordings") return Task.FromResult(Reply("""{"Items":[]}"""));
        if (path == "/LiveTv/Timers" && ++count == 1) return pending.Task;
        return Task.FromResult(Reply("""{"Items":[{"Id":"neu","Status":"New"}]}"""));
    }));
    var center = new RecordingCenter(Client(http));
    var loading = center.Open();
    var error = await center.Cancel(new RecordingTimer { Id = "alt" });
    pending.SetResult(Reply("""{"Items":[{"Id":"alt","Status":"New"}]}"""));
    await loading;
    await center.Open();
    return $"Streichen gemeldet={error is null}, noch in Liste={center.Timers?.Any(t => t.Id == "alt")}, Listenabfragen={count}";
});

sealed class Answers(Func<string, Task<HttpResponseMessage>> send) : HttpMessageHandler
{
    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel) => send(request.RequestUri!.AbsolutePath);
}
