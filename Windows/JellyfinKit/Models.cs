using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace PluuuPlayer.JellyfinKit;

/// <summary>Jellyfin schreibt JSON-Schlüssel groß ("RunTimeTicks"), genau wie C#-Eigenschaften.</summary>
public static class JellyfinJson
{
    public static readonly JsonSerializerOptions Options = new()
    {
        PropertyNameCaseInsensitive = true,
        NumberHandling = JsonNumberHandling.AllowReadingFromString,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    };

    public static T Decode<T>(string json) => JsonSerializer.Deserialize<T>(json, Options)
        ?? throw new JsonException("Leere Antwort");
}

// Server und Anmeldung

public sealed record PublicSystemInfo(string? Id, string? ServerName, string? Version, string? ProductName);

public sealed record QuickConnectState(string Secret, string Code, bool Authenticated);

public sealed record Credentials(string UserId, string UserName, string AccessToken);

internal sealed record AuthenticationResult(AuthenticationResult.UserInfo User, string AccessToken)
{
    public sealed record UserInfo(string Id, string? Name);
}

// Mediathek

public enum ItemKind { Movie, Series, Season, Episode, Video, Channel, Collection, Other }

/// <param name="LastPlayedDate">Wann zuletzt geschaut, zum Vergleich mit dem Stand anderer Dienste.</param>
public sealed record UserData(long? PlaybackPositionTicks, double? PlayedPercentage, bool? Played, int? UnplayedItemCount, DateTimeOffset? LastPlayedDate = null, bool? IsFavorite = null);

public sealed record JellyfinItem
{
    public required string Id { get; init; }
    public string? Name { get; init; }
    public string? Type { get; init; }
    public string? CollectionType { get; init; }
    /// <summary>Bei Wiedergabelisten: „Video“ oder „Audio“.</summary>
    public string? MediaType { get; init; }
    /// <summary>Titel in der Sprache des Landes, aus dem der Film kommt.</summary>
    public string? OriginalTitle { get; init; }
    public string? Overview { get; init; }
    public List<string>? Genres { get; init; }
    public List<string>? Tags { get; init; }
    public int? ProductionYear { get; init; }
    public string? OfficialRating { get; init; }
    public double? CommunityRating { get; init; }
    public long? RunTimeTicks { get; init; }
    public int? IndexNumber { get; init; }
    public int? ParentIndexNumber { get; init; }
    public string? SeriesId { get; init; }
    public string? SeriesName { get; init; }
    public string? SeasonId { get; init; }
    public Dictionary<string, string>? ImageTags { get; init; }
    public List<string>? BackdropImageTags { get; init; }
    public string? ParentBackdropItemId { get; init; }
    public List<string>? ParentBackdropImageTags { get; init; }
    public string? SeriesPrimaryImageTag { get; init; }
    public UserData? UserData { get; init; }
    public List<JellyfinMediaSource>? MediaSources { get; init; }
    public List<JellyfinPerson>? People { get; init; }
    public List<JellyfinChapter>? Chapters { get; init; }
    /// <summary>Nur beim laufenden Titel eines anderen Geräts: die Spuren der Quelle, die dort läuft.</summary>
    public List<JellyfinStream>? MediaStreams { get; init; }
    /// <summary>Vorschaubilder zum Spulen, je Fassung und Breite.</summary>
    public Dictionary<string, Dictionary<string, TrickplayInfo>>? Trickplay { get; init; }
    /// <summary>Trailer im Internet, meistens bei YouTube.</summary>
    public List<RemoteTrailer>? RemoteTrailers { get; init; }
    /// <summary>Kennungen bei Datenbanken wie IMDb und TMDB. Der Name der Datenbank ist der Schlüssel.</summary>
    public Dictionary<string, string?>? ProviderIds { get; init; }
    /// <summary>Nur bei Sendern: Programmplatz und laufende Sendung.</summary>
    public string? ChannelNumber { get; init; }
    public LiveProgram? CurrentProgram { get; init; }

    [JsonIgnore] public string Title => Name ?? "Ohne Titel";

    [JsonIgnore]
    public ItemKind Kind => Type switch
    {
        "Movie" => ItemKind.Movie,
        "Series" => ItemKind.Series,
        "Season" => ItemKind.Season,
        "Episode" => ItemKind.Episode,
        "Video" or "MusicVideo" or "Trailer" or "Recording" => ItemKind.Video,
        "TvChannel" or "LiveTvChannel" => ItemKind.Channel,
        "CollectionFolder" or "UserView" or "Folder" or "BoxSet" or "Playlist" => ItemKind.Collection,
        _ => ItemKind.Other,
    };

    [JsonIgnore] public bool IsPlayable => Kind is ItemKind.Movie or ItemKind.Episode or ItemKind.Video or ItemKind.Channel;
    [JsonIgnore] public bool IsPlaylist => Type == "Playlist";
    /// <summary>Was sich als gesehen markieren lässt.</summary>
    [JsonIgnore] public bool CanBePlayed => Kind is ItemKind.Movie or ItemKind.Episode or ItemKind.Video or ItemKind.Series or ItemKind.Season;
    [JsonIgnore] public double? RuntimeSeconds => RunTimeTicks is { } ticks ? Ticks.Seconds(ticks) : null;
    [JsonIgnore] public double ResumeSeconds => Ticks.Seconds(UserData?.PlaybackPositionTicks ?? 0);

    /// <summary>Anime erkennt man je nach Datenbank des Servers am Genre, am Schlagwort oder an der Herkunft der Daten.</summary>
    [JsonIgnore]
    public bool IsAnime =>
        (Genres ?? []).Concat(Tags ?? []).Any(word => word.Contains("anime", StringComparison.OrdinalIgnoreCase))
        || (ProviderIds ?? []).Any(id => !string.IsNullOrEmpty(id.Value) && id.Key.ToLowerInvariant() is "anilist" or "anidb" or "myanimelist");

    /// <summary>Nichts spricht dagegen: Das Genre fehlt oder heißt nur „Animation“. Dann hilft eine Nachfrage bei AniList.</summary>
    [JsonIgnore]
    public bool CouldBeAnime => IsAnime || Kind is ItemKind.Movie or ItemKind.Series
        && (Genres is not { Count: > 0 } || Genres.Any(genre => genre.Contains("anim", StringComparison.OrdinalIgnoreCase) || genre.Contains("zeichentrick", StringComparison.OrdinalIgnoreCase)));

    /// <summary>Derselbe Titel, als Anime gekennzeichnet.</summary>
    public JellyfinItem AsAnime() => IsAnime ? this : this with { Tags = [.. Tags ?? [], "Anime"] };

    /// <summary>"S2 E5" für Episoden, sonst null.</summary>
    [JsonIgnore]
    public string? EpisodeLabel => Kind != ItemKind.Episode || IndexNumber is not { } episode ? null
        : ParentIndexNumber is { } season ? $"S{season} E{episode}" : $"E{episode}";

    /// <summary>Musik, Bücher und Live-TV zeigt die App nicht an. Gemischte Mediatheken haben keinen Typ.</summary>
    [JsonIgnore]
    public bool IsVideoLibrary => (CollectionType ?? "") is "" or "unknown" or "movies" or "tvshows" or "homevideos"
        or "musicvideos" or "boxsets" or "folders";

    internal string? ImageTag(string name) => ImageTags?.GetValueOrDefault(name);
}

public sealed record JellyfinPerson(string Id, string? Name, string? Role, string? Type, string? PrimaryImageTag)
{
    [JsonIgnore] public bool IsActor => Type is "Actor" or "GuestStar";
}

/// <summary>Eine Sendung im Fernsehprogramm.</summary>
public sealed partial record LiveProgram(
    string Id, string? Name, string? EpisodeTitle, string? Overview, string? StartDate, string? EndDate, string? ChannelId = null, Dictionary<string, string>? ImageTags = null, bool? IsSeries = null)
{
    [JsonIgnore] public string Title => Name ?? "Ohne Titel";
    [JsonIgnore] public DateTimeOffset? Start => Parse(StartDate);
    [JsonIgnore] public DateTimeOffset? End => Parse(EndDate);

    /// <summary>Wie viel der Sendung zu einem Zeitpunkt schon vorbei ist, von 0 bis 1.</summary>
    public double? Progress(DateTimeOffset now) =>
        Start is { } start && End is { } end && end > start ? Math.Clamp((now - start) / (end - start), 0, 1) : null;

    [GeneratedRegex(@"\.[0-9]+")]
    private static partial Regex Fraction();

    private static DateTimeOffset? Parse(string? text) => text is not null && DateTimeOffset.TryParse(
        Fraction().Replace(text, ""), CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var date) ? date : null;
}

public sealed record ItemsPage(List<JellyfinItem>? Items, int? TotalRecordCount)
{
    public List<JellyfinItem> Items { get; init; } = Items ?? [];
}

// Medien

public sealed record JellyfinMediaSource
{
    public string? Id { get; init; }
    public string? Name { get; init; }
    public string? Container { get; init; }
    public string? ETag { get; init; }
    public string? Path { get; init; }
    public string? Protocol { get; init; }
    public bool? IsRemote { get; init; }
    public Dictionary<string, string?>? RequiredHttpHeaders { get; init; }
    public long? RunTimeTicks { get; init; }
    public long? Size { get; init; }
    public int? Bitrate { get; init; }
    public bool? SupportsDirectPlay { get; init; }
    public bool? SupportsTranscoding { get; init; }
    public string? TranscodingUrl { get; init; }
    /// <summary>Gesetzt, wenn der Server einen Sender geöffnet hat.</summary>
    public string? LiveStreamId { get; init; }
    public bool? IsInfiniteStream { get; init; }
    public List<JellyfinStream>? MediaStreams { get; init; }
    /// <summary>Gesetzt, wenn die Datei zu einem anderen Eintrag desselben Titels gehört. Abgespielt wird dann dieser.</summary>
    [JsonIgnore] public JellyfinItem? Owner { get; init; }

    [JsonIgnore] public bool IsLive => LiveStreamId is not null || IsInfiniteStream == true;
    /// <summary>Eine Quelle im Netz, die der Server noch nie geöffnet hat. Vorschläge prüft er erst dann, und das kann dauern.</summary>
    [JsonIgnore] public bool IsUnchecked => !IsLive && VideoStream is null && (Protocol == "Http" || Path?.StartsWith("http", StringComparison.OrdinalIgnoreCase) == true);
    [JsonIgnore] public JellyfinStream? VideoStream => MediaStreams?.FirstOrDefault(stream => stream.Type == "Video");
    [JsonIgnore] public IReadOnlyList<JellyfinStream> AudioStreams => Streams("Audio");
    [JsonIgnore] public IReadOnlyList<JellyfinStream> SubtitleStreams => Streams("Subtitle");
    /// <summary>Datenrate der ganzen Datei in Bit je Sekunde. Nennt der Server sie nicht, ergibt sie sich aus Größe und Länge.</summary>
    [JsonIgnore] public double? TotalBitrate => Bitrate is > 0 ? Bitrate : Size is > 0 && RunTimeTicks is > 0 ? Size.Value * 8 / Ticks.Seconds(RunTimeTicks.Value) : null;
    [JsonIgnore] internal JellyfinStream? MainAudio => AudioStreams.FirstOrDefault(s => s.IsDefault == true) ?? AudioStreams.FirstOrDefault();

    private List<JellyfinStream> Streams(string type) => MediaStreams?.Where(stream => stream.Type == type).ToList() ?? [];
}

public sealed record JellyfinStream
{
    public int? Index { get; init; }
    public string? Type { get; init; }
    public string? Codec { get; init; }
    public string? Profile { get; init; }
    public string? Language { get; init; }
    public string? Title { get; init; }
    public string? DisplayTitle { get; init; }
    public bool? IsDefault { get; init; }
    public bool? IsForced { get; init; }
    public bool? IsHearingImpaired { get; init; }
    public bool? IsExternal { get; init; }
    public string? DeliveryMethod { get; init; }
    public string? DeliveryUrl { get; init; }
    public int? Width { get; init; }
    public int? Height { get; init; }
    public int? Channels { get; init; }
    public string? VideoRangeType { get; init; }
    public string? AudioSpatialFormat { get; init; }
    public int? BitRate { get; init; }
    public double? AverageFrameRate { get; init; }
}

internal sealed record PlaybackInfoResponse(List<JellyfinMediaSource>? MediaSources, string? PlaySessionId, string? ErrorCode);

/// <summary>Jellyfin rechnet Zeiten in Ticks zu 100 Nanosekunden.</summary>
public static class Ticks
{
    public static double Seconds(long ticks) => ticks / 10_000_000d;

    public static long From(double seconds) => double.IsFinite(seconds) && seconds > 0 ? (long)(seconds * 10_000_000) : 0;
}
