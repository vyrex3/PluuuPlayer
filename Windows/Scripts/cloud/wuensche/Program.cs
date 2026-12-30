// Prüft die Wünsche gegen echtes Seerr, Radarr, Sonarr und Jellyfin. Läuft nur bei GitHub (windows.yml), nie gegen Server des Nutzers.
// Vorher richtet es die drei über deren Schnittstelle ein. Der Schlüssel für Radarr und Sonarr gilt nur auf dem Rechner der Prüfung.
using System.Net.Http.Json;
using System.Text.Json.Nodes;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Trackers;

const string arrKey = "0123456789abcdef0123456789abcdef";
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

const string seerrUrl = "http://127.0.0.1:5055/api/v1", radarrUrl = "http://127.0.0.1:7878/api/v3", sonarrUrl = "http://127.0.0.1:8989/api/v3";
string States(WishItem show) => string.Join(", ", show.Seasons.Select(season => $"{season.Number} {season.State}"));

async Task<List<JsonNode>> Episodes(int tvdb)
{
    var id = (int)(await Ask(HttpMethod.Get, $"{sonarrUrl}/series?tvdbId={tvdb}", key: arrKey))![0]!["id"]!;
    return [.. (await Ask(HttpMethod.Get, $"{sonarrUrl}/episode?seriesId={id}", key: arrKey))!.AsArray().OfType<JsonNode>()];
}

// Staffeln, in denen Sonarr alle Folgen überwacht.
async Task<string> Watched(int tvdb) => string.Join(" ", (await Episodes(tvdb)).GroupBy(episode => (int)episode["seasonNumber"]!).Where(season => season.Key > 0 && season.All(episode => (bool)episode["monitored"]!)).Select(season => season.Key).Order());

await Until("Seerr", $"{seerrUrl}/settings/public");
await Until("Radarr", "http://127.0.0.1:7878/ping");
await Until("Sonarr", "http://127.0.0.1:8989/ping");
await Ask(HttpMethod.Post, $"{radarrUrl}/rootfolder", new { path = "/filme" }, arrKey);
foreach (var path in new[] { "/serien", "/anime" }) await Ask(HttpMethod.Post, $"{sonarrUrl}/rootfolder", new { path }, arrKey);
// serverType 2 ist Jellyfin. Wer sich hier zuerst anmeldet, wird Verwalter. Der Merker für die Anmeldung bleibt im HttpClient.
await Ask(HttpMethod.Post, $"{seerrUrl}/auth/jellyfin", new { username = "nela", password = "test", hostname = "127.0.0.1", port = 8096, useSsl = false, urlBase = "", email = "nela@example.org", serverType = 2 });
var choice = (await Ask(HttpMethod.Get, $"{radarrUrl}/qualityprofile", key: arrKey))![0]!;
await Ask(HttpMethod.Post, $"{seerrUrl}/settings/radarr", new
{
    name = "Radarr", hostname = "127.0.0.1", port = 7878, apiKey = arrKey, useSsl = false, baseUrl = "", activeProfileId = (int)choice["id"]!, activeProfileName = (string)choice["name"]!,
    activeDirectory = "/filme", is4k = false, minimumAvailability = "released", tags = Array.Empty<int>(), isDefault = true, syncEnabled = false, preventSearch = true, tagRequests = false,
});
choice = (await Ask(HttpMethod.Get, $"{sonarrUrl}/qualityprofile", key: arrKey))![0]!;
await Ask(HttpMethod.Post, $"{seerrUrl}/settings/sonarr", new
{
    name = "Sonarr", hostname = "127.0.0.1", port = 8989, apiKey = arrKey, useSsl = false, baseUrl = "", activeProfileId = (int)choice["id"]!, activeProfileName = (string)choice["name"]!,
    activeDirectory = "/serien", seriesType = "standard", animeSeriesType = "anime", is4k = false, enableSeasonFolders = true, tags = Array.Empty<int>(), animeTags = Array.Empty<int>(), isDefault = true, syncEnabled = false,
    preventSearch = true, tagRequests = false,
});
await Ask(HttpMethod.Post, $"{seerrUrl}/settings/initialize");
var seerrKey = (string)(await Ask(HttpMethod.Get, $"{seerrUrl}/settings/main"))!["apiKey"]!;
Console.WriteLine("Seerr, Radarr und Sonarr sind eingerichtet.\n");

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
    That("Seerr nennt die Nummer bei TheTVDB", show.TvdbId == 334824, show.TvdbId);
    await seerr.Request(show, [2]);
    show = await seerr.Details(show);
    That("Nur Staffel 2 ist gewünscht", show.Seasons.Where(season => season.State != WishState.None).Select(season => season.Number).SequenceEqual([2]), string.Join(", ", show.Seasons));
    That("Die anderen Staffeln lassen sich noch wünschen", show.IsOpen, show.State);
    // Seerr gibt die Serie erst nach der Antwort weiter.
    var sonarr = new SonarrClient(new Uri("http://127.0.0.1:8989"), arrKey);
    var passed = await Wait(async () => await sonarr.Show(show) ?? show, item => item.State == WishState.Searching);
    That("Seerr hat nur Staffel 2 an Sonarr gegeben", States(passed) == "1 None, 2 Searching, 3 None", States(passed));
    await seerr.Withdraw(show.RequestId!.Value);
    show = await seerr.Details(show);
    That("Zurückgenommen lässt sie sich wieder wünschen", show.IsOpen, show.State);
});
await Part("Radarr", async () =>
{
    var radarr = await RadarrClient.Find("127.0.0.1:7878/settings/general", arrKey);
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
await Part("Sonarr", async () =>
{
    var sonarr = await SonarrClient.Find("127.0.0.1:8989/series/dark", arrKey);
    Console.WriteLine($"        Sonarr {await sonarr.Version()}");
    var (profiles, folders) = (await sonarr.Profiles(), await sonarr.Folders());
    That("Qualitäten und beide Ordner", profiles.Count >= 3 && folders.Count == 2 && folders.All(folder => folder.FreeGigabytes > 0), string.Join(", ", folders));
    var found = await sonarr.Search("Sherlock");
    That("Die Suche findet Sherlock mit Bild und Staffeln", found.Any(item => item is { TvdbId: 176941, Year: 2010, Poster: not null, Seasons.Count: >= 4, State: WishState.None }), string.Join("; ", found.Take(5).Select(item => $"{item.TvdbId} {item.Title} {item.Year} {item.Seasons.Count}")));
    found = await sonarr.Search("Dark");
    That("Was schon in Sonarr steht, zeigt die Suche mit seinem Stand", found.Any(item => item is { TvdbId: 334824, State: WishState.Searching }), string.Join("; ", found.Take(5).Select(item => $"{item.TvdbId} {item.Title} {item.State}")));

    // Eine Serie aus Seerr oder „Erkunden“ kommt nur mit der Nummer bei TMDB.
    var item = new WishItem { TmdbId = 19885, Title = "Sherlock", Year = 2010 };
    var show = await sonarr.Show(item);
    That("Auch die Nummer bei TMDB führt zu Sherlock", show?.TvdbId == 176941, $"{show?.TvdbId} {show?.Title}");
    await sonarr.Add(item, [2], profiles[1].Id, "/serien", "/anime");
    show = await Wait(async () => await sonarr.Show(item) ?? item, now => now.Seasons.All(season => season.Episodes > 0 || season.Number > 4));
    That("Nur Staffel 2 wird gesucht", States(show).StartsWith("1 None, 2 Searching, 3 None, 4 None"), States(show));
    That("Auch bei den Folgen", await Watched(show.TvdbId!.Value) is "2", await Watched(show.TvdbId!.Value));
    await sonarr.Add(item, [3], profiles[1].Id, "/serien", "/anime");
    show = (await sonarr.Show(item))!;
    That("Staffel 3 kommt dazu, der Rest bleibt", States(show).StartsWith("1 None, 2 Searching, 3 Searching, 4 None"), States(show));
    // Wie nach dem Löschen: Die Staffel wird überwacht, ihre Folgen nicht.
    var ids = (await Episodes(show.TvdbId!.Value)).Where(episode => (int)episode["seasonNumber"]! == 3).Select(episode => (int)episode["id"]!).ToArray();
    await Ask(HttpMethod.Put, $"{sonarrUrl}/episode/monitor", new { episodeIds = ids, monitored = false }, arrKey);
    That("Die Folgen von Staffel 3 sind abgeschaltet", await Watched(show.TvdbId!.Value) is "2", await Watched(show.TvdbId!.Value));
    await sonarr.Add(item, [3], profiles[1].Id, "/serien", "/anime");
    That("Ein neuer Wunsch schaltet sie wieder an", await Watched(show.TvdbId!.Value) is "2 3", await Watched(show.TvdbId!.Value));
    await sonarr.Add(item, null, profiles[1].Id, "/serien", "/anime");
    That("Ohne Auswahl kommen alle fehlenden dazu", (await Watched(show.TvdbId!.Value)).StartsWith("1 2 3 4"), await Watched(show.TvdbId!.Value));

    var anime = new WishItem { TmdbId = 209867, Title = "Frieren: Nach dem Ende der Reise", OtherTitle = "葬送のフリーレン", Year = 2023 };
    await sonarr.Add(anime, null, profiles[0].Id, "/serien", "/anime");
    var raw = (await Ask(HttpMethod.Get, $"{sonarrUrl}/series?tvdbId={(await sonarr.Show(anime))!.TvdbId}", key: arrKey))![0]!;
    That("Anime landet in seinem Ordner und zählt die Folgen durch", ((string)raw["path"]!).StartsWith("/anime/") && (string)raw["seriesType"]! == "anime", $"{raw["path"]} {raw["seriesType"]}");
    That("Die Warteschlange lässt sich lesen", (await sonarr.Queue()).Count == 0);
    try { await (await SonarrClient.Find("127.0.0.1", "falsch")).Version(); That("Ein falscher Schlüssel fällt auf", false, "keine Meldung"); }
    catch (WishException error) { That("Ein falscher Schlüssel fällt auf", error.Message.Contains("Schlüssel"), error.Message); }
    try { await (await SonarrClient.Find("127.0.0.1:7878", arrKey)).Version(); That("Radarr statt Sonarr fällt auf", false, "keine Meldung"); }
    catch (WishException error) { That("Radarr statt Sonarr fällt auf", error.Message.Contains("läuft Radarr"), error.Message); }
});
Console.WriteLine(failures == 0 ? "\nAlles in Ordnung" : $"\n{failures} Fehler");
return failures == 0 ? 0 : 1;
