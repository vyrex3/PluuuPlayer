using System.Buffers.Binary;
using System.Net.Http.Headers;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace PluuuPlayer.Trackers;

/// <summary>Ein erkanntes Lied.</summary>
/// <param name="Link">Seite mit dem Lied bei allen Musikdiensten.</param>
public sealed record Song(string Title, string Artist, string? Album = null, int? Year = null, string? Artwork = null, string? Link = null)
{
    public string Line => $"{Artist} – {Title}";
}

public enum SongFailure { Unknown, NoSound, LimitReached, InvalidKey, Offline, Failed }

public sealed class SongException(SongFailure failure) : Exception(failure switch
{
    SongFailure.Unknown => "Kein Lied erkannt. Am besten klappt es, wenn die Musik laut ist und niemand spricht.",
    SongFailure.NoSound => "Gerade ist kein Ton zu hören, der sich prüfen lässt.",
    SongFailure.LimitReached => "Für heute sind die kostenlosen Erkennungen aufgebraucht. Mit einem eigenen Schlüssel von AudD geht es weiter.",
    SongFailure.InvalidKey => "AudD nimmt den Schlüssel nicht an. Prüfe ihn in den Einstellungen unter „Liederkennung“.",
    SongFailure.Offline => "Keine Verbindung zur Liederkennung.",
    _ => "Die Liederkennung hat unerwartet geantwortet.",
})
{
    public SongFailure Failure { get; } = failure;
}

/// <summary>
/// Erkennt Lieder über AudD. Shazam selbst gibt es für andere Apps nur auf Apple-Geräten und für Entwickler mit bezahltem Apple-Konto.
/// Verschickt wird nur ein kurzes Stück Ton, und nur, wenn jemand danach fragt.
/// </summary>
public sealed class SongFinder(string key, HttpClient? http = null)
{
    /// <summary>So viele Sekunden Ton gehen an den Dienst.</summary>
    public const int Seconds = 10;
    /// <summary>Öffentlicher Schlüssel zum Ausprobieren, zehn Erkennungen am Tag. Steht so in der Anleitung von AudD.</summary>
    private const string TrialKey = "test";

    private static readonly HttpClient Shared = new() { Timeout = TimeSpan.FromSeconds(30) };
    private readonly HttpClient _http = http ?? Shared;

    /// <param name="sound">Eine kurze WAV-Datei.</param>
    public async Task<Song> Find(byte[] sound, CancellationToken cancel = default)
    {
        if (!HasSound(sound)) throw new SongException(SongFailure.NoSound);
        var file = new ByteArrayContent(sound);
        file.Headers.ContentType = new MediaTypeHeaderValue("audio/wav");
        using var body = new MultipartFormDataContent
        {
            { new StringContent(key.Trim() is { Length: > 0 } own ? own : TrialKey), "api_token" }, { new StringContent("apple_music,spotify"), "return" }, { file, "file", "ton.wav" },
        };
        try
        {
            using var response = await _http.PostAsync("https://api.audd.io/", body, cancel);
            return Read(await response.Content.ReadAsStringAsync(cancel));
        }
        catch (Exception error) when (error is HttpRequestException || error is OperationCanceledException && !cancel.IsCancellationRequested) { throw new SongException(SongFailure.Offline); }
    }

    internal static Song Read(string json)
    {
        JsonNode? answer;
        try { answer = JsonNode.Parse(json); }
        catch (JsonException) { throw new SongException(SongFailure.Failed); }
        if (Text(answer, "status") != "success")
        {
            var code = answer is JsonObject && answer["error"] is JsonObject error && error["error_code"] is JsonValue value && value.TryGetValue<int>(out var number) ? number : 0;
            // 300 und 700: Der Ton war zu kurz oder leer.
            throw new SongException(code switch { 900 => SongFailure.InvalidKey, 901 or 902 => SongFailure.LimitReached, 300 or 700 => SongFailure.NoSound, _ => SongFailure.Failed });
        }
        if (answer!["result"] is not JsonObject result || Text(result, "title") is not { Length: > 0 } title) throw new SongException(SongFailure.Unknown);
        var (apple, spotify) = (result["apple_music"], result["spotify"]);
        var artwork = Text(apple is JsonObject ? apple["artwork"] : null, "url")?.Replace("{w}", "300").Replace("{h}", "300")
            ?? (spotify is JsonObject && spotify["album"] is JsonObject album && album["images"] is JsonArray images ? images.Select(image => Text(image, "url")).FirstOrDefault(url => url is not null) : null);
        var year = Text(result, "release_date") is { Length: >= 4 } date && int.TryParse(date[..4], out var parsed) && parsed > 1000 ? parsed : (int?)null;
        return new Song(title, Text(result, "artist") ?? "Unbekannt", Text(result, "album"), year, Secure(artwork), Secure(Text(result, "song_link")) ?? Secure(Text(apple, "url")));
    }

    private static string? Text(JsonNode? node, string name) => node is JsonObject && node[name] is JsonValue value && value.TryGetValue<string>(out var text) && text.Length > 0 ? text : null;
    private static string? Secure(string? url) => Uri.TryCreate(url, UriKind.Absolute, out var address) && address.Scheme == Uri.UriSchemeHttps ? url : null;

    /// <summary>Macht aus Tonwerten eine WAV-Datei mit einem Kanal und 16 Bit.</summary>
    public static byte[] Wav(ReadOnlySpan<short> samples, int rate)
    {
        var data = new byte[44 + samples.Length * 2];
        var view = data.AsSpan();
        "RIFF"u8.CopyTo(view);
        BinaryPrimitives.WriteInt32LittleEndian(view[4..], data.Length - 8);
        "WAVEfmt "u8.CopyTo(view[8..]);
        BinaryPrimitives.WriteInt32LittleEndian(view[16..], 16);
        BinaryPrimitives.WriteInt16LittleEndian(view[20..], 1);
        BinaryPrimitives.WriteInt16LittleEndian(view[22..], 1);
        BinaryPrimitives.WriteInt32LittleEndian(view[24..], rate);
        BinaryPrimitives.WriteInt32LittleEndian(view[28..], rate * 2);
        BinaryPrimitives.WriteInt16LittleEndian(view[32..], 2);
        BinaryPrimitives.WriteInt16LittleEndian(view[34..], 16);
        "data"u8.CopyTo(view[36..]);
        BinaryPrimitives.WriteInt32LittleEndian(view[40..], samples.Length * 2);
        for (var index = 0; index < samples.Length; index++) BinaryPrimitives.WriteInt16LittleEndian(view[(44 + index * 2)..], samples[index]);
        return data;
    }

    /// <summary>Stille oder ein leerer Ausschnitt muss niemand verschicken.</summary>
    internal static bool HasSound(ReadOnlySpan<byte> wav)
    {
        if (wav.Length < 44 + 8000) return false;
        for (var index = 44; index + 1 < wav.Length; index += 2)
            if (Math.Abs((int)BinaryPrimitives.ReadInt16LittleEndian(wav[index..])) > 200) return true;
        return false;
    }
}
