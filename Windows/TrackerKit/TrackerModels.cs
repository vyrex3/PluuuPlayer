using System.Text.Json.Serialization;

namespace PluuuPlayer.Trackers;

public enum TrackerService { Trakt, Simkl, WeTrakr, AniList, MyAnimeList }

public static class TrackerServices
{
    public static readonly TrackerService[] All = Enum.GetValues<TrackerService>();
    public const string CallbackScheme = "pluuuplayer";

    /// <summary>
    /// Adresse, zu der die Anmeldeseite zurückkehrt. Muss genau so beim Dienst registriert sein. Trakt lässt nur https zu und
    /// kehrt nie dorthin zurück, verlangt die Adresse beim Erneuern des Tokens aber trotzdem. Simkl und WeTrakr brauchen keine.
    /// </summary>
    internal static string RedirectUrl(this TrackerService service) => service switch
    {
        TrackerService.Trakt => "https://trakt.tv",
        TrackerService.AniList or TrackerService.MyAnimeList => $"{CallbackScheme}://{service.ToString().ToLowerInvariant()}",
        _ => "",
    };

    /// <summary>Diese Dienste bestätigen einen Code auf ihrer Seite, die reinen Anime-Dienste kehren selbst zur App zurück.</summary>
    public static bool UsesDeviceCode(this TrackerService service) => !service.TracksOnlyAnime();
    public static bool TracksOnlyAnime(this TrackerService service) => service is TrackerService.AniList or TrackerService.MyAnimeList;
}

public sealed record TrackerToken(string AccessToken, string? RefreshToken = null, DateTimeOffset? ExpiresAt = null)
{
    /// <summary>Etwas früher als nötig, damit das Token nicht mitten in einer Anfrage abläuft.</summary>
    public bool NeedsRefresh(DateTimeOffset? now = null) => ExpiresAt is { } end && end - (now ?? DateTimeOffset.UtcNow) < TimeSpan.FromHours(1);
}

public sealed record DeviceCode(string Code, string UserCode, Uri VerificationUrl, int ExpiresIn, int Interval);

public enum TrackerFailure { NotRegistered, Denied, Expired, SignedOut, UnknownTitle, ListFull, AlreadyListed, Busy, Http, InvalidResponse }

public sealed class TrackerException(TrackerFailure failure, int status = 0) : Exception(failure switch
{
    TrackerFailure.NotRegistered => "Der Dienst kennt Pluuu Player nicht. Die App muss dort neu registriert werden.",
    TrackerFailure.Denied => "Du hast die Verbindung auf der Webseite abgelehnt.",
    TrackerFailure.Expired => "Der Code ist abgelaufen. Starte die Verbindung neu.",
    TrackerFailure.SignedOut => "Die Anmeldung ist abgelaufen. Verbinde den Dienst neu.",
    TrackerFailure.UnknownTitle => "Der Dienst kennt diesen Titel nicht.",
    TrackerFailure.ListFull => "Deine Liste ist beim Dienst voll. Mehr Platz gibt es dort nur mit einem bezahlten Konto.",
    TrackerFailure.AlreadyListed => "Der Titel steht dort schon auf einer anderen Liste, zum Beispiel „Schaue ich“ oder „Fertig“.",
    TrackerFailure.Busy => "Der Dienst braucht eine kurze Pause. Versuch es in einer Minute noch einmal.",
    TrackerFailure.Http => $"Der Dienst meldet einen Fehler (HTTP {status}).",
    _ => "Der Dienst hat unerwartet geantwortet.",
})
{
    public TrackerFailure Failure { get; } = failure;
}

/// <summary>Ein Film oder eine Folge mit allem, woran die Dienste den Titel erkennen.</summary>
/// <param name="Title">Titel des Films oder der Serie.</param>
/// <param name="Ids">Kennungen des Films oder der Serie, Schlüssel klein geschrieben: "imdb", "tmdb", "tvdb", "anilist" …</param>
/// <param name="Episode">null bei Filmen.</param>
public sealed record TrackedItem(string Title, int? Year, IReadOnlyDictionary<string, string> Ids, TrackedEpisode? Episode, bool IsAnime);

public sealed record TrackedEpisode(int Season, int Number, IReadOnlyDictionary<string, string> Ids);

public enum TrackingEvent { Start, Pause, Stop }

/// <summary>Ein Eintrag bei AniList. Jede Staffel ist dort ein eigener Eintrag.</summary>
internal sealed record AnimeEntry(
    int Id, int? IdMal, string? Format, int? Episodes, AnimeEntry.Names Title, List<string>? Synonyms, AnimeEntry.Links? Relations)
{
    public sealed record Names(string? Romaji, string? English, string? Native);
    public sealed record Links(List<Edge> Edges);
    public sealed record Edge(string? RelationType, Node Node);
    public sealed record Node(int Id, string? Type, string? Format);

    [JsonIgnore] public IEnumerable<string> AllNames => new[] { Title.Romaji, Title.English, Title.Native }.OfType<string>().Concat(Synonyms ?? []);

    /// <summary>Fortsetzung als Serie. Filme und Specials zählen nicht als Staffel.</summary>
    [JsonIgnore]
    public int? SequelId => Relations?.Edges.FirstOrDefault(edge =>
        edge.RelationType == "SEQUEL" && edge.Node.Type != "MANGA" && edge.Node.Format is "TV" or "TV_SHORT" or "ONA")?.Node.Id;
}
