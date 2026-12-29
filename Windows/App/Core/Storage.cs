using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Core;

/// <summary>Orte auf der Festplatte. <c>PLUUU_DATEN</c> legt für Tests einen anderen Ordner fest.</summary>
public static class Folders
{
    private static readonly string? Test = Environment.GetEnvironmentVariable("PLUUU_DATEN");
    public static bool IsTest => Test is not null;

    /// <summary>Einstellungen und Anmeldung.</summary>
    public static string Settings { get; } = Create(Test ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Pluuu Player"));
    /// <summary>Gemerkte Listen und Bilder. Darf jederzeit gelöscht werden.</summary>
    public static string Cache { get; } = Create(Test is null
        ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Pluuu Player Speicher") : Path.Combine(Test, "Speicher"));
    public static string DefaultDownloads => Test is null
        ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyVideos), "Pluuu Player") : Path.Combine(Test, "Downloads");

    public static string Create(string path) => Directory.CreateDirectory(path).FullName;
}

public static class Json
{
    public static readonly JsonSerializerOptions Options = new(JellyfinJson.Options)
    {
        WriteIndented = true,
        Converters = { new JsonStringEnumConverter() },
    };

    public static T? Read<T>(string file)
    {
        try { return JsonSerializer.Deserialize<T>(File.ReadAllBytes(file), Options); }
        catch (Exception error) when (error is IOException or JsonException or UnauthorizedAccessException) { return default; }
    }

    /// <summary>Schreibt erst eine zweite Datei. Bricht der Strom ab, bleibt so die alte erhalten.</summary>
    public static void Write<T>(string file, T value) => Write(file, JsonSerializer.SerializeToUtf8Bytes(value, Options));

    public static void Write(string file, byte[] data)
    {
        try
        {
            var next = file + ".neu";
            File.WriteAllBytes(next, data);
            File.Move(next, file, overwrite: true);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { Console.Error.WriteLine(error.Message); }
    }
}

/// <summary>Einstellungen. Fehlen gespeicherten Werten neue Felder, gelten deren Vorgaben. So überstehen sie jedes Update.</summary>
public static class Preferences
{
    private static string File(string key) => Path.Combine(Folders.Settings, key + ".json");

    public static T Load<T>(string key) where T : new() => Json.Read<T>(File(key)) ?? new T();
    public static void Save<T>(string key, T value) => Json.Write(File(key), value);
}

/// <summary>Speichert Anmeldungen so verschlüsselt, dass nur dieses Windows-Konto auf diesem PC sie lesen kann.</summary>
public static class Vault
{
    private static string File(string account) => Path.Combine(Folders.Settings, account + ".geheim");

    public static T? Load<T>(string account) where T : class
    {
        try
        {
            var data = ProtectedData.Unprotect(System.IO.File.ReadAllBytes(File(account)), null, DataProtectionScope.CurrentUser);
            return JsonSerializer.Deserialize<T>(data, Json.Options);
        }
        catch (Exception error) when (error is IOException or CryptographicException or JsonException or UnauthorizedAccessException) { return null; }
    }

    public static void Save<T>(string account, T value) => Json.Write(
        File(account), ProtectedData.Protect(JsonSerializer.SerializeToUtf8Bytes(value, Json.Options), null, DataProtectionScope.CurrentUser));

    public static void Delete(string account) => System.IO.File.Delete(File(account));
}

/// <summary>Merkt sich geladene Listen. Beim nächsten Öffnen stehen sie sofort da, bis der Server antwortet.</summary>
public static class DiskCache
{
    private static readonly string Folder = Folders.Create(Path.Combine(Folders.Cache, "Listen"));

    private static string File(string key) => Path.Combine(Folder, string.Concat(key.Where(letter => char.IsLetterOrDigit(letter) || letter == '-')) + ".json");

    public static Task<T?> Load<T>(string key) => Task.Run(() => Json.Read<T>(File(key)));
    public static void Save<T>(string key, T value) => Task.Run(() => Json.Write(File(key), value));

    public static TimeSpan Age(string key) =>
        System.IO.File.Exists(File(key)) ? DateTime.UtcNow - System.IO.File.GetLastWriteTimeUtc(File(key)) : TimeSpan.MaxValue;

    public static void Clear()
    {
        foreach (var file in Directory.EnumerateFiles(Folder))
        {
            try { System.IO.File.Delete(file); }
            // Wird die Liste gerade geschrieben, überschreibt sie der nächste Benutzer.
            catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
        }
    }

    /// <summary>Trennt die gemerkten Listen verschiedener Server und Benutzer.</summary>
    public static string CacheKey(this JellyfinClient client, string name) => $"{name}-{client.BaseUrl.Host}-{client.Credentials?.UserId}";
}

public static class Formats
{
    /// <summary>Spielzeit als "4:05" oder "1:23:45".</summary>
    public static string PlaybackTime(double seconds)
    {
        if (!double.IsFinite(seconds) || seconds < 0) return "–:––";
        var time = TimeSpan.FromSeconds(Math.Floor(seconds));
        return time.TotalHours >= 1 ? $"{(int)time.TotalHours}:{time:mm\\:ss}" : $"{time.Minutes}:{time:ss}";
    }

    /// <summary>Spieldauer als "1h 42m".</summary>
    public static string ShortDuration(double seconds)
    {
        var minutes = (int)Math.Round(seconds / 60);
        return minutes < 60 ? $"{minutes} Min." : minutes % 60 == 0 ? $"{minutes / 60} Std." : $"{minutes / 60} Std. {minutes % 60} Min.";
    }

    public static string FileSize(long bytes) => bytes switch
    {
        >= 1_000_000_000 => $"{bytes / 1e9:0.##} GB",
        >= 1_000_000 => $"{bytes / 1e6:0.#} MB",
        _ => $"{bytes / 1000} KB",
    };

    /// <summary>„Heute, 20:00", „Morgen, 20:00", „Mi., 20:00" oder „14. Jan.".</summary>
    public static string Upcoming(DateTimeOffset time, DateTimeOffset? now = null)
    {
        var (local, today) = (time.ToLocalTime(), (now ?? DateTimeOffset.Now).ToLocalTime().Date);
        return (local.Date - today).Days switch
        {
            0 => $"Heute, {local:HH:mm}", 1 => $"Morgen, {local:HH:mm}", > 1 and < 7 => $"{local:ddd}, {local:HH:mm}", _ => $"{local:d. MMM}",
        };
    }

    /// <summary>„Heute", „Morgen" oder „Mi., 31. Dez.".</summary>
    public static string Day(DateTimeOffset? time, DateTimeOffset? now = null) => time?.ToLocalTime() is not { } local ? "–"
        : (local.Date - (now ?? DateTimeOffset.Now).ToLocalTime().Date).Days switch { 0 => "Heute", 1 => "Morgen", -1 => "Gestern", _ => local.ToString("ddd, d. MMM") };

    public static string TrackerError(Exception? error) => error is PluuuPlayer.Trackers.TrackerException ? error.Message : "Keine Verbindung zum Dienst.";

    public static string Clock(DateTimeOffset? time) => time?.ToLocalTime().ToString("HH:mm") ?? "–";

    /// <summary>"Deutsch" für "de" oder "ger".</summary>
    public static string? Language(string? code)
    {
        if (VersionInfo.LanguageCode(code) is not { } known) return null;
        try
        {
            var culture = System.Globalization.CultureInfo.GetCultureInfo(known.ToLowerInvariant(), predefinedOnly: true);
            return culture.DisplayName.Length > 0 ? culture.DisplayName : code;
        }
        catch (System.Globalization.CultureNotFoundException) { return code; }
    }

    /// <summary>Nie eine rohe technische Meldung zeigen.</summary>
    public static string ErrorText(Exception error) => error switch
    {
        JellyfinException => error.Message,
        HttpRequestException => "Keine Verbindung zum Server.",
        OperationCanceledException => "Der Server antwortet nicht.",
        JsonException => "Der Server hat unerwartet geantwortet.",
        IOException => "Die Datei lässt sich nicht lesen oder schreiben. " + error.Message,
        _ => error.Message,
    };
}
