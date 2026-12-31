using System.Net;
using System.Text.Json.Nodes;
using PluuuPlayer.Core;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Player;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Verspätete Antworten, Ausfälle und schnelle Tastendrücke. Die Nummern gehören zum Fehlerbericht vom 29.12.2026.</summary>
public class LateAnswerTests
{
    private readonly FakeServer _server = new();
    private static readonly JellyfinItem Film = new() { Id = "b1", Name = "Film", Type = "Movie" }, Episode = new() { Id = "a1", Name = "Folge", Type = "Episode", SeriesId = "s1" },
        Channel = new() { Id = "c1", Name = "Eins", Type = "TvChannel" };

    // Fernbedienung

    private async Task<ConnectCenter> Connected()
    {
        _server.Answer("GET /Sessions", """[{"Id":"a","DeviceId":"a","DeviceName":"A","SupportsRemoteControl":true},{"Id":"b","DeviceId":"b","DeviceName":"B","SupportsRemoteControl":true}]""");
        var center = new ConnectCenter(new PartyCenter(new PlaybackController()));
        // Nur den Test-Client setzen, keine Netzwerkverbindung per WebSocket starten.
        typeof(ConnectCenter).GetField("_client", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance)!.SetValue(center, _server.Client());
        await center.Look();
        center.Choose(center.Devices![0]);
        return center;
    }

    [Fact(DisplayName = "19: Eine späte Folge startet nicht auf einem neuen Gerät")]
    public async Task LateEpisodeDoesNotStartOnANewDevice()
    {
        var center = await Connected();
        var found = new TaskCompletionSource<JellyfinItem?>();
        List<string?> results = [];
        var pick = center.Pick(() => found.Task, (title, failure) => results.Add(failure ?? title?.Id));
        center.Choose(center.Devices![1]);
        found.SetResult(Episode);
        await pick;
        await FakeServer.Settle();
        Assert.Empty(results);
        Assert.Equal(0, _server.Count("POST /Sessions/", "/Playing"));
        center.Release();
    }

    [Fact(DisplayName = "19: Die jüngste Auswahl gewinnt, und ein Netzfehler ist nicht „keine Folgen“")]
    public async Task LatestPickWins()
    {
        var center = await Connected();
        var found = new TaskCompletionSource<JellyfinItem?>();
        List<string?> results = [];
        void Done(JellyfinItem? title, string? failure) => results.Add(failure is not null ? "Fehler" : title?.Id);
        var first = center.Pick(() => found.Task, Done);
        await center.Pick(() => Task.FromResult<JellyfinItem?>(Film), Done);
        found.SetResult(Episode);
        await first;
        await FakeServer.Until(() => _server.Count("POST /Sessions/a/Playing") == 1);
        await FakeServer.Settle();
        Assert.Equal(1, _server.Count("POST /Sessions/a/Playing", "itemIds=b1"));
        Assert.Equal(1, _server.Count("POST /Sessions/", "/Playing"));
        await center.Pick(() => throw new JellyfinException("Aus"), Done);
        await center.Pick(() => Task.FromResult<JellyfinItem?>(null), Done);
        Assert.Equal(["b1", "Fehler", null], results);
        center.Release();
    }

    [Fact(DisplayName = "32: Ein fehlgeschlagener Befehl bleibt lesbar, aber nicht beim nächsten Gerät")]
    public async Task FailureStaysReadable()
    {
        var center = await Connected();
        _server.Answer("POST /Sessions/a/Command", "", HttpStatusCode.InternalServerError);
        var told = false;
        center.Changed += () => told |= center.Failure is not null;
        center.Do((client, device) => client.Command(device, "SetVolume", ("Volume", "20")));
        await FakeServer.Until(() => told);
        var asked = _server.Count("GET /Sessions");
        await FakeServer.Until(() => _server.Count("GET /Sessions") > asked);
        await FakeServer.Settle();
        Assert.NotNull(center.Failure);
        center.Choose(center.Devices![1]);
        Assert.Null(center.Failure);
        center.Release();
    }

    // Watch Party

    [Fact(DisplayName = "11: Der zuletzt gewählte Film gewinnt, auch wenn die Folgen später ankommen")]
    public async Task LatestWishWins()
    {
        _server.Answer("GET /SyncPlay/List", """[{"GroupId":"g","GroupName":"Pluuu ABCDE"}]""");
        _server.Answer("GET /Shows/s1/Episodes", """{"Items":[{"Id":"a2","Type":"Episode"}]}""");
        var party = new PartyCenter(new PlaybackController());
        List<string> said = [];
        party.Said += said.Add;
        await party.Join(_server.Client(), "ABCDE");
        Assert.True(party.IsActive);
        _server.Hold("GET /Shows/s1/Episodes");
        party.Play(Episode, 0);
        await FakeServer.Until(() => _server.Count("GET /Shows/s1/Episodes") == 1);
        party.Play(Film, 0);
        await FakeServer.Until(() => _server.Count("POST /SyncPlay/SetNewQueue") == 1);
        _server.Release("GET /Shows/s1/Episodes");
        await FakeServer.Settle();
        Assert.Equal(1, _server.Count("POST /SyncPlay/SetNewQueue"));
        Assert.Equal(1, _server.Count("POST /SyncPlay/SetNewQueue", "b1"));

        _server.Hold("GET /Shows/s1/Episodes");
        party.Play(Episode, 0);
        await FakeServer.Until(() => _server.Count("GET /Shows/s1/Episodes") == 2);
        await party.Leave();
        _server.Release("GET /Shows/s1/Episodes");
        await FakeServer.Settle();
        Assert.Equal(1, _server.Count("POST /SyncPlay/SetNewQueue"));
        Assert.Empty(said);
    }

    [Fact(DisplayName = "Fehler 3: Lädt der Titel hier nicht, wartet die Gruppe nicht auf dieses Gerät")]
    public async Task GroupDoesNotWaitForMissingTitle()
    {
        _server.Answer("GET /SyncPlay/List", """[{"GroupId":"g","GroupName":"Pluuu ABCDE"}]""");
        _server.Answer("GET /Items/f1", "", System.Net.HttpStatusCode.NotFound);
        _server.Answer("GET /Items/f2", """{"Id":"f2","Type":"Movie"}""");
        static JsonNode? Queue(string item, string time) => JsonNode.Parse($$$"""
            {"Type":"PlayQueue","Data":{"Reason":"NewPlaylist","LastUpdate":"{{{time}}}","PlayingItemIndex":0,"Playlist":[{"ItemId":"{{{item}}}","PlaylistItemId":"e-{{{item}}}"}]}}
            """);
        const string ignore = "POST /SyncPlay/SetIgnoreWait";
        var party = new PartyCenter(new PlaybackController());
        List<string> said = [], opened = [];
        party.Said += said.Add;
        party.Opened += request => opened.Add(request.Item.Id);
        await party.Join(_server.Client(), "ABCDE");
        party.Receive("SyncPlayGroupUpdate", Queue("f1", "2026-12-31T12:00:00Z"));
        await FakeServer.Until(() => _server.Count(ignore, "true") == 1);
        await FakeServer.Settle();
        Assert.Single(said);
        Assert.Empty(opened);
        Assert.Equal(0, _server.Count("POST /SyncPlay/Ready"));

        party.Receive("SyncPlayGroupUpdate", Queue("f2", "2026-12-31T12:00:05Z"));
        await FakeServer.Until(() => _server.Count(ignore, "false") == 1);
        Assert.Equal(["f2"], opened);
        Assert.Equal(1, _server.Count(ignore, "true"));
        await party.Leave();
    }

    // Anmeldung

    [Fact(DisplayName = "Fehler 4: Nur ein überall abgelehntes Token beendet die Anmeldung")]
    public async Task RevokedTokenIsNoticed()
    {
        var refusals = 0;
        var client = _server.Client().SignedIn(new Credentials("u", "Nela", "token"));
        client.Refused = () => refusals++;
        _server.Answer("GET /Items/f1", "", System.Net.HttpStatusCode.Unauthorized);
        await Assert.ThrowsAsync<JellyfinException>(async () => await client.Item("f1"));
        Assert.Equal(1, refusals);
        Assert.False(await client.IsSignedOut());
        _server.Answer("GET /Users/Me", "", System.Net.HttpStatusCode.ServiceUnavailable);
        Assert.False(await client.IsSignedOut());
        _server.Answer("GET /Users/Me", "", System.Net.HttpStatusCode.Unauthorized);
        Assert.True(await client.IsSignedOut());
        Assert.Equal(1, refusals);

        // Ein falsches Passwort ist keine abgelaufene Anmeldung.
        var guest = _server.Client();
        guest.Refused = () => refusals++;
        _server.Answer("POST /Users/AuthenticateByName", "", System.Net.HttpStatusCode.Unauthorized);
        await Assert.ThrowsAsync<JellyfinException>(() => guest.SignIn("Nela", "falsch", TestContext.Current.CancellationToken));
        Assert.Equal(1, refusals);
    }

    // Aufnahmen

    private const string Timers = "GET /LiveTv/Timers", Running = """{"Items":[{"Id":"t1","Name":"Eins","ChannelId":"c1","Status":"InProgress"}]}""";

    private RecordingCenter Recordings(string timers)
    {
        _server.Answer("GET /LiveTv/Recordings", """{"Items":[]}""");
        _server.Answer(Timers, timers);
        return new RecordingCenter(_server.Client());
    }

    [Fact(DisplayName = "17: Gestrichen ist gestrichen, auch wenn sich die Liste danach nicht laden lässt")]
    public async Task CancelledTimerStaysAway()
    {
        var center = Recordings(Running);
        await center.Open();
        _server.Answer(Timers, "", HttpStatusCode.ServiceUnavailable);
        Assert.Null(await center.Cancel(center.Timers![0]));
        Assert.Empty(center.Timers!);
        _server.Answer(Timers, """{"Items":[]}""");
        var asked = _server.Count(Timers);
        await center.Open();
        Assert.Equal(asked + 1, _server.Count(Timers));
        Assert.Null(center.Failure);
    }

    [Fact(DisplayName = "07: Ein gesperrter Ordner blockiert keine weiteren Aufnahmen")]
    public async Task BrokenFolderDoesNotBlock()
    {
        var center = Recordings("""{"Items":[]}""");
        _server.Answer("POST /LiveTv/Timers", "", HttpStatusCode.Forbidden);
        // Wo der Ordner „Aufnahmen“ hin soll, liegt schon eine Datei.
        var place = Path.Combine(Directory.CreateTempSubdirectory("pluuu").FullName, "Aufnahmen");
        await File.WriteAllTextAsync(place, "", TestContext.Current.CancellationToken);
        var recorder = new ChannelRecorder(center, () => "c1", _ => Directory.CreateDirectory(place).Exists);
        Assert.Equal(ChannelRecorder.FolderFailure, await recorder.Toggle(Channel));
        Assert.Equal(ChannelRecorder.FolderFailure, recorder.RecordHere(Channel));
        File.Delete(place);
        Assert.Contains("Dieser PC schneidet mit", await recorder.Toggle(Channel));
    }

    [Fact(DisplayName = "07: Nach dem Umschalten oder Schließen schneidet der PC nicht den falschen Sender mit")]
    public async Task NeverRecordsAnotherChannel()
    {
        foreach (var later in new[] { "c2", null })
        {
            var center = Recordings("""{"Items":[]}""");
            _server.Answer("POST /LiveTv/Timers", "", HttpStatusCode.Forbidden);
            _server.Hold("POST /LiveTv/Timers");
            var before = _server.Count("POST /LiveTv/Timers");
            var (playing, isRecording) = ("c1", false);
            var recorder = new ChannelRecorder(center, () => playing, _ => isRecording = true);
            var first = recorder.Toggle(Channel);
            await FakeServer.Until(() => _server.Count("POST /LiveTv/Timers") == before + 1);
            Assert.Null(await recorder.Toggle(Channel));
            playing = later!;
            _server.Release("POST /LiveTv/Timers");
            Assert.Contains("darf auf diesem Server nicht aufnehmen", await first);
            Assert.False(isRecording);
            Assert.Equal(before + 1, _server.Count("POST /LiveTv/Timers"));
        }
    }

    [Fact(DisplayName = "17: Ohne bekannte Liste beginnt keine zweite Aufnahme")]
    public async Task UnknownListStartsNothing()
    {
        var center = Recordings("");
        _server.Answer(Timers, "", HttpStatusCode.ServiceUnavailable);
        var isRecording = false;
        var recorder = new ChannelRecorder(center, () => "c1", _ => isRecording = true);
        Assert.NotNull(await recorder.Toggle(Channel));
        Assert.Equal(0, _server.Count("POST /LiveTv/Timers"));
        Assert.False(isRecording);
        // Sobald sie da ist, beendet der Knopf die laufende Aufnahme.
        _server.Answer(Timers, Running);
        Assert.Contains("beendet", await recorder.Toggle(Channel));
        Assert.Equal(1, _server.Count("DELETE /LiveTv/Timers/t1"));
    }

    // Live-TV

    [Fact(DisplayName = "20: Umschalten wartet auf die Senderliste")]
    public async Task ZapWaitsForTheList()
    {
        _server.Answer("GET /LiveTv/Channels", """{"Items":[{"Id":"c1","ChannelNumber":"1","Type":"TvChannel"},{"Id":"c2","ChannelNumber":"2","Type":"TvChannel"}],"TotalRecordCount":2}""");
        _server.Hold("GET /LiveTv/Channels");
        var model = new LiveModel(_server.Client());
        var waiting = model.WaitFor("c1");
        await FakeServer.Settle();
        Assert.False(waiting.IsCompleted);
        _server.Release("GET /LiveTv/Channels");
        Assert.True(await waiting);
        Assert.Equal("c2", model.Neighbor("c1", 1)?.Id);
        Assert.Equal(1, _server.Count("GET /LiveTv/Channels"));
        Assert.False(await model.WaitFor("fehlt"));
    }

    [Fact(DisplayName = "22: Ein Tag reicht bis 5 Uhr und nicht weiter")]
    public void ADayEndsAtFive()
    {
        var berlin = TimeZoneInfo.FindSystemTimeZoneById("Europe/Berlin");
        LiveProgram At(string id, string local) => JellyfinJson.Decode<LiveProgram>($$"""{"Id":"{{id}}","StartDate":"{{Guide.AtLocal(DateTime.Parse(local), berlin):O}}"}""");
        LiveProgram[] programs = [At("so", "2026-02-01 23:30"), At("mo", "2026-02-02 20:15"), At("di0015", "2026-02-03 00:15"), At("di0459", "2026-02-03 04:59"), At("di0500", "2026-02-03 05:00"), At("di2000", "2026-02-03 20:00"), At("mi0100", "2026-02-04 01:00")];
        string[] Ids(DateTime day, bool withRunning = false) => [.. Guide.OfDay(programs, day, withRunning, berlin).Select(program => program.Id)];
        Assert.Equal(["mo", "di0015", "di0459"], Ids(new DateTime(2026, 2, 2)));
        Assert.Equal(["so", "mo", "di0015", "di0459"], Ids(new DateTime(2026, 2, 2), withRunning: true));
        Assert.Equal(["di0015", "di0459", "di0500", "di2000", "mi0100"], Ids(new DateTime(2026, 2, 3)));
    }

    private sealed class PagedPrograms(int count, bool knowsPages) : HttpMessageHandler
    {
        public int Asked;

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel)
        {
            Asked++;
            var query = System.Web.HttpUtility.ParseQueryString(request.RequestUri!.Query);
            var from = knowsPages && int.TryParse(query["startIndex"], out var start) ? start : 0;
            var items = Enumerable.Range(from, Math.Max(0, Math.Min(int.Parse(query["limit"]!), count - from))).Select(number => $$"""{"Id":"p{{number}}"}""");
            return Task.FromResult(new HttpResponseMessage { Content = new StringContent($$"""{"Items":[{{string.Join(',', items)}}]}"""), RequestMessage = request });
        }
    }

    [Theory(DisplayName = "31: Auch bei mehr als 600 Sendungen ist der letzte Tag da")]
    [InlineData(599)]
    [InlineData(600)]
    [InlineData(601)]
    [InlineData(672)]
    public async Task LoadsEveryProgram(int count)
    {
        foreach (var knowsPages in new[] { true, false })
        {
            using var pages = new PagedPrograms(count, knowsPages);
            var client = new JellyfinClient(new Uri("https://server.example"), new ClientInfo("Pluuu", "PC", "d", "1"), http: new HttpClient(pages));
            var found = await client.Programs("c1");
            Assert.Equal(knowsPages ? count : Math.Min(count, 600), found.Count);
            Assert.Equal(found.Count, found.DistinctBy(program => program.Id).Count());
            Assert.InRange(pages.Asked, 1, 2);
            pages.Asked = 0;
            Assert.Single(await client.Programs("c1", limit: 1));
            Assert.Equal(1, pages.Asked);
        }
    }

    // Quellen

    [Fact(DisplayName = "Nennt der Server beim Abspielen nur eine Quelle, stehen trotzdem alle zur Wahl")]
    public async Task ListsEverySource()
    {
        const string item = "GET /Items/a1", play = "POST /Items/a1/PlaybackInfo";
        _server.Answer(item, """{"Id":"a1","Type":"Episode","MediaSources":[{"Id":"a1","Name":"1080p"},{"Id":"b","Name":"4K"},{"Id":"c","Name":"720p"}]}""");
        _server.Answer(play, """{"MediaSources":[{"Id":"a1","Name":"1080p"}]}""");
        Assert.Equal(["a1", "b", "c"], (await _server.Client().Versions("a1")).Select(source => source.Id));
        // Der Server soll die eine Quelle nicht schon vorbereiten, bevor eine gewählt ist.
        Assert.Equal(0, _server.Count(play));
        // Andere Plugins nennen ihre Quellen erst beim Abspielen.
        _server.Answer(item, """{"Id":"a1","Type":"Episode","MediaSources":[{"Id":"a1"}]}""");
        _server.Answer(play, """{"MediaSources":[{"Id":"x"},{"Id":"y"}]}""");
        Assert.Equal(["x", "y"], (await _server.Client().Versions("a1")).Select(source => source.Id));
        _server.Answer(item, "", HttpStatusCode.InternalServerError);
        Assert.Equal(2, (await _server.Client().Versions("a1")).Count);
        // So war es bei manchen Anime: Die Suche des Servers klappt erst beim Abspielen, dort nennt er aber nur eine Quelle.
        _server.Answer(item, """{"Id":"a1","Type":"Episode","MediaSources":[{"Id":"a1","Protocol":"Http"}]}""");
        _server.Answer(play, """{"MediaSources":[{"Id":"a1","Protocol":"Http"}]}""");
        _server.AnswerAfter(play, item, """{"Id":"a1","Type":"Episode","MediaSources":[{"Id":"a1"},{"Id":"b"}]}""");
        Assert.Equal(["a1", "b"], (await _server.Client().Versions("a1")).Select(source => source.Id));
        // Eine Datei auf dem Server ist nur eine, da reicht eine Frage.
        var asked = _server.Count(item);
        _server.Answer(item, """{"Id":"a1","Type":"Episode","MediaSources":[{"Id":"a1","Protocol":"File"}]}""");
        _server.Answer(play, """{"MediaSources":[{"Id":"a1","Protocol":"File"}]}""");
        Assert.Single(await _server.Client().Versions("a1"));
        Assert.Equal(asked + 1, _server.Count(item));
    }

    // Meldungen über die Wiedergabe

    [Fact(DisplayName = "27: Ein altes „läuft“ überholt kein neues „pausiert“")]
    public async Task ReportsKeepTheirOrder()
    {
        var line = new ReportLine();
        List<string> arrived = [];
        var state = "läuft";
        var slow = new TaskCompletionSource();
        _ = line.Send(() => Arrive("Start"));
        // Diese Meldung hängt unterwegs. Der Server bekommt sie erst, wenn sie durch ist.
        line.Update(async () =>
        {
            var sent = state;
            await slow.Task;
            arrived.Add(sent);
        });
        state = "pausiert";
        for (var tries = 0; tries < 5; tries++) line.Update(() => Arrive(state));
        var end = line.Send(() => Arrive("Ende"));
        var failed = line.Send(() => throw new JellyfinException("Server weg"));
        Assert.Equal(["Start"], arrived);
        slow.SetResult();
        Assert.True(await end);
        Assert.Equal(["Start", "läuft", "pausiert", "Ende"], arrived);
        Assert.False(await failed);
        Assert.True(await line.Send(() => Arrive("Neuer Film")));

        Task Arrive(string report)
        {
            arrived.Add(report);
            return Task.CompletedTask;
        }
    }

    // Ton

    [Fact(DisplayName = "26: Von Dolby Digital Plus zu TrueHD bekommt libmpv das neue Format")]
    public void AtmosFollowsTheTrack()
    {
        static Track Track(string codec, string? profile) => new(1, "audio", null, null, codec, profile, 8, true, false, false);
        var both = new AudioOutput.Support(true, true);
        Assert.Equal("eac3", both.Atmos(Track("eac3", "Dolby Digital Plus + Dolby Atmos")));
        Assert.Equal("truehd", both.Atmos(Track("truehd", "Dolby TrueHD + Dolby Atmos")));
        Assert.Null(both.Atmos(Track("truehd", null)));
        Assert.Null(new AudioOutput.Support(true, false).Atmos(Track("truehd", "Dolby Atmos")));
        Assert.Null(both.Atmos(null));
    }
}
