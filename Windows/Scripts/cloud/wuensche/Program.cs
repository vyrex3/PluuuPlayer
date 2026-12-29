// Prüft die Wünsche gegen ein echtes Seerr, ein echtes Radarr und einen echten Jellyfin. Läuft nur bei GitHub (windows.yml), nie gegen Server des Nutzers.
// Vorher richtet es Seerr und Radarr über deren Schnittstelle ein. Der Schlüssel für Radarr gilt nur auf dem Rechner der Prüfung.
using System.Net.Http.Json;
using System.Text.Json.Nodes;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Trackers;

const string radarrKey = "0123456789abcdef0123456789abcdef";
var failures = 0;
var http = new HttpClient { Timeout = TimeSpan.FromSeconds(60) };

void That(string what, bool isTrue, object? found = null)
{
    Console.WriteLine($"{(isTrue ? "OK     " : "FEHLER ")} {what}{(isTrue ? "" : $", gefunden: {found}")}");
    if (!isTrue) failures++;
}

async Task Part(string name, Func<Task> run)
{
    try { await run(); }
    catch (Exception error) { That(name, false, error.Message); Console.WriteLine(error.StackTrace); }
}

async Task<JsonNode?> Ask(HttpMethod method, string url, object? body = null, string? key = null)
{
    var request = new HttpRequestMessage(method, url) { Content = body == null ? null : JsonContent.Create(body) };
    if (key != null) request.Headers.Add("X-Api-Key", key);
    var answer = await http.SendAsync(request);
    var text = await answer.Content.ReadAsStringAsync();
    if (!answer.IsSuccessStatusCode) throw new InvalidOperationException($"{method} {url}: {(int)answer.StatusCode} {text[..Math.Min(text.Length, 300)]}");
    return text.Length == 0 ? null : JsonNode.Parse(text);
}

async Task Until(string what, string url)
{
    for (var i = 0; i < 120; i++)
    {
        try { if ((await http.GetAsync(url)).IsSuccessStatusCode) return; } catch (HttpRequestException) { }
        await Task.Delay(1000);
    }
    throw new TimeoutException($"{what} startet nicht.");
}

async Task<WishItem> Wait(Func<Task<WishItem>> load, Func<WishItem, bool> isRight)
{
    var item = await load();
    for (var i = 0; i < 20 && !isRight(item); i++) { await Task.Delay(1000); item = await load(); }
    return item;
}

const string seerrUrl = "http://127.0.0.1:5055/api/v1", radarrUrl = "http://127.0.0.1:7878/api/v3";
await Until("Seerr", $"{seerrUrl}/settings/public");
await Until("Radarr", "http://127.0.0.1:7878/ping");
await Ask(HttpMethod.Post, $"{radarrUrl}/rootfolder", new { path = "/filme" }, radarrKey);
// serverType 2 ist Jellyfin. Wer sich hier zuerst anmeldet, wird Verwalter. Der Merker für die Anmeldung bleibt im HttpClient.
await Ask(HttpMethod.Post, $"{seerrUrl}/auth/jellyfin", new { username = "nela", password = "test", hostname = "127.0.0.1", port = 8096, useSsl = false, urlBase = "", email = "nela@example.org", serverType = 2 });
var choice = (await Ask(HttpMethod.Get, $"{radarrUrl}/qualityprofile", key: radarrKey))![0]!;
await Ask(HttpMethod.Post, $"{seerrUrl}/settings/radarr", new
{
    name = "Radarr", hostname = "127.0.0.1", port = 7878, apiKey = radarrKey, useSsl = false, baseUrl = "", activeProfileId = (int)choice["id"]!, activeProfileName = (string)choice["name"]!,
    activeDirectory = "/filme", is4k = false, minimumAvailability = "released", tags = Array.Empty<int>(), isDefault = true, syncEnabled = false, preventSearch = true, tagRequests = false,
});
await Ask(HttpMethod.Post, $"{seerrUrl}/settings/initialize");
var seerrKey = (string)(await Ask(HttpMethod.Get, $"{seerrUrl}/settings/main"))!["apiKey"]!;
Console.WriteLine("Seerr und Radarr sind eingerichtet.\n");

SeerrClient? seerr = null;
WishItem? movie = null;
await Part("Seerr mit Jellyfin verbinden", async () =>
{
    seerr = await SeerrClient.Find("127.0.0.1");
    That("Die Adresse ohne Anschluss reicht", seerr.Address.Port == 5055, seerr.Address);
    var jellyfin = await new JellyfinClient(new Uri("http://127.0.0.1:8096"), new ClientInfo("Pruefung", "Wuensche", "wuensche", "1")).SignIn("nela", "test");
    var (code, secret) = await seerr.StartQuickConnect();
    That("Seerr nennt einen Code von Jellyfin", code.Length == 6, code.Length);
    await jellyfin.ApproveQuickConnect(code);
    await seerr.FinishQuickConnect(secret);
    var name = await seerr.Account();
    That("Angemeldet als Benutzer von Jellyfin", name == "nela", name);
    var again = new SeerrClient(seerr.Address, null, seerr.Cookie);
    That("Die gemerkte Sitzung gilt weiter", await again.Account() == "nela");
});
await Part("Seerr mit Schlüssel", async () =>
{
    var other = await SeerrClient.Find("http://127.0.0.1:5055/discover/movies", seerrKey);
    That("Der Schlüssel aus Seerr funktioniert", (await other.Account()).Length > 0);
    try { await (await SeerrClient.Find("127.0.0.1", "falsch")).Account(); That("Ein falscher Schlüssel fällt auf", false, "keine Meldung"); }
    catch (WishException error) { That("Ein falscher Schlüssel fällt auf", error.NeedsLogin || error.Message.Contains("Schlüssel"), error.Message); }
});
await Part("Listen", async () =>
{
    foreach (var (name, load) in new (string, Func<int, CancellationToken, Task<WishPage>>)[] { ("Angesagt", seerr!.Trending), ("Filme", seerr.Movies), ("Serien", seerr.Shows), ("Demnächst", seerr.Upcoming) })
    {
        var page = await load(1, default);
        That($"{name}: {page.Items.Count} Titel mit Plakat", page.Items.Count >= 10 && page.Items.Count(item => item.Poster != null) >= 8, page.Items.Count);
    }
    var second = await seerr!.Movies(2);
    That("Es lässt sich weiterblättern", second.Items.Count >= 10 && second.HasMore);
});
await Part("Film wünschen", async () =>
{
    var found = await seerr!.Search("Metropolis: 1927 & Söhne?");
    Console.WriteLine($"        Sonderzeichen in der Suche: {found.Items.Count} Treffer");
    found = await seerr.Search("Metropolis");
    movie = found.Items.First(item => item is { IsMovie: true, TmdbId: 19 });
    That("Die Suche kennt Metropolis von 1927", movie.Year == 1927, movie.Year);
    movie = await seerr.Details(movie);
    That("Beschreibung auf Deutsch, Bewertung und Bild", movie is { Overview.Length: > 40, Rating: > 5, Backdrop: not null }, movie);
    That("Noch nicht gewünscht", movie.IsOpen, movie.State);
    Console.WriteLine($"        Antwort auf den Wunsch: {await seerr.Request(movie)}");
    movie = await Wait(() => seerr.Details(movie!), item => item.State is WishState.Searching);
    That("Danach sucht Seerr den Film", movie is { State: WishState.Searching or WishState.Pending, RequestId: not null }, movie.State);
    var wishes = await seerr.Requests();
    That("Er steht unter den Wünschen, mit Titel und Name", wishes.Any(item => item is { TmdbId: 19, IsMovie: true, Title.Length: > 0, By: "nela" }), string.Join("; ", wishes.Select(item => $"{item.Key} {item.Title} von {item.By}")));
    try { await seerr.Request(movie); That("Doppelt wünschen meldet sich verständlich oder schadet nicht", true); }
    catch (WishException error) { That("Doppelt wünschen meldet sich verständlich oder schadet nicht", error.Message.Length > 10, error.Message); Console.WriteLine($"        {error.Message}"); }
});
await Part("Serie wünschen", async () =>
{
    var show = (await seerr!.Search("Dark")).Items.First(item => item is { IsMovie: false, TmdbId: 70523 });
    show = await seerr.Details(show);
    That("Dark hat drei Staffeln", show.Seasons.Count(season => season.Number > 0) == 3, string.Join(", ", show.Seasons));
    try
    {
        await seerr.Request(show, [2]);
        show = await seerr.Details(show);
        That("Nur Staffel 2 ist gewünscht", show.Seasons.Where(season => season.State != WishState.None).Select(season => season.Number).SequenceEqual([2]), string.Join(", ", show.Seasons));
        await seerr.Withdraw(show.RequestId!.Value);
        show = await seerr.Details(show);
        That("Zurückgenommen lässt sie sich wieder wünschen", show.IsOpen, show.State);
    }
    // Ohne Sonarr dahinter darf Seerr Serien ablehnen. Die Meldung muss dann verständlich sein.
    catch (WishException error) { That("Seerr lehnt mit einer Meldung ab", error.Message.Length > 10, error.Message); Console.WriteLine($"        {error.Message}"); }
});
await Part("Radarr", async () =>
{
    var radarr = await RadarrClient.Find("127.0.0.1:7878/settings/general", radarrKey);
    Console.WriteLine($"        Radarr {await radarr.Version()}");
    var (profiles, folders) = (await radarr.Profiles(), await radarr.Folders());
    That("Qualitäten und Ordner", profiles.Count >= 3 && folders is [{ Path: "/filme", FreeGigabytes: > 0 }], string.Join(", ", folders));
    // Seerr gibt den Film erst nach der Antwort weiter.
    var passed = await radarr.Movie(19);
    for (var i = 0; i < 20 && passed == null; i++) { await Task.Delay(1000); passed = await radarr.Movie(19); }
    That("Seerr hat den Film an Radarr gegeben", passed != null, "nichts");
    var found = (await radarr.Search("Nosferatu")).First(item => item.TmdbId == 653);
    That("Radarr findet Nosferatu von 1922", found is { Year: 1922, Poster: not null }, found);
    await radarr.Add(found.TmdbId, profiles[1].Id, folders[0].Path);
    var added = await radarr.Movie(found.TmdbId);
    That("Er steht danach in Radarr und wird gesucht", added is { State: WishState.Searching or WishState.Pending }, added?.State);
    That("Die Warteschlange lässt sich lesen", (await radarr.Queue()).Count == 0);
    try { await (await RadarrClient.Find("127.0.0.1", "falsch")).Version(); That("Ein falscher Schlüssel fällt auf", false, "keine Meldung"); }
    catch (WishException error) { That("Ein falscher Schlüssel fällt auf", error.Message.Contains("Schlüssel"), error.Message); }
});
Console.WriteLine(failures == 0 ? "\nAlles in Ordnung" : $"\n{failures} Fehler");
return failures == 0 ? 0 : 1;
