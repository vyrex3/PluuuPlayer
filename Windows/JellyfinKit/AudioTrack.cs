namespace PluuuPlayer.JellyfinKit;

/// <summary>Wählt unter den Tonspuren einer Sprache die beste. Dateien nennen oft eine einfache Spur als Standard, obwohl daneben eine verlustfreie liegt.</summary>
/// <param name="Channels">0, wenn unbekannt.</param>
/// <param name="IsSpecial">Kommentar oder Beschreibung für Blinde.</param>
public sealed record AudioTrack(int Id, string? Language, string Codec, string? Profile = null, int Channels = 0, bool IsDefault = false, bool IsSpecial = false)
{
    private static readonly string[] SpecialNames = ["comment", "kommentar", "audio description", "audiodeskription", "hörfilm"];

    public static bool IsSpecialName(string? title) => title is not null && SpecialNames.Any(name => title.Contains(name, StringComparison.OrdinalIgnoreCase));

    private string? Tongue => VersionInfo.LanguageCode(Language);

    private int Quality => Codec switch
    {
        _ when LosslessAudio.IsLossless(Codec, Profile) => Has("Atmos") ? 100 : Has("DTS:X") ? 98 : 90,
        "eac3" => Has("Atmos") ? 85 : 60,
        "dts" or "dca" => Has("DTS-HD") ? 58 : 55,
        "ac3" => 50,
        _ => 40,
        // Raumklang geht vor: ein verlustfreies Stereo ersetzt kein 5.1.
    } + (Channels is 0 or >= 6 ? 1000 : 0);

    private bool Has(string name) => Profile?.Contains(name, StringComparison.OrdinalIgnoreCase) == true;

    /// <summary>Die bessere Spur zu der, die sonst laufen würde. null, wenn es keine gibt.</summary>
    /// <param name="current">Spur, die ohne Zutun läuft. null: die Standardspur der gewünschten Sprache.</param>
    /// <param name="language">Gewünschte Sprache, leer: die der laufenden Spur.</param>
    public static int? Better(int? current, string language, IReadOnlyList<AudioTrack> tracks)
    {
        var spoken = tracks.Where(track => !track.IsSpecial).ToList();
        AudioTrack? start;
        if (current is { } id) start = tracks.FirstOrDefault(track => track.Id == id);
        else
        {
            var wanted = VersionInfo.LanguageCode(language);
            IReadOnlyList<AudioTrack> choice = spoken.Where(track => wanted is not null && track.Tongue == wanted).ToList();
            if (choice.Count == 0) choice = tracks;
            start = choice.FirstOrDefault(track => track.IsDefault) ?? choice.FirstOrDefault();
        }
        // Ohne Angabe der Sprache könnte die andere Spur eine andere Sprache sein.
        if (start?.Tongue is not { } tongue) return null;
        var best = spoken.Where(track => track.Tongue == tongue).OrderByDescending(track => track.Quality).ThenByDescending(track => track.Channels).ThenBy(track => track.Id).FirstOrDefault();
        return best is not null && best.Id != start.Id && (start.IsSpecial || best.Quality > start.Quality) ? best.Id : null;
    }
}
