namespace PluuuPlayer.JellyfinKit;

/// <summary>Auf welche Lautsprecher der Ton kommt.</summary>
public enum AudioLayout { Automatic, Stereo, Surround51, Surround71, Atmos }

/// <summary>Was der Player am Ton ändert. Dafür muss er ihn selbst umwandeln, Dolby und DTS gehen dann nicht mehr unverändert hinaus.</summary>
/// <param name="Upmixes">Verteilt Stereo auf alle Lautsprecher.</param>
/// <param name="DialogDecibels">Macht Stimmen lauter.</param>
/// <param name="IsNight">Laute Stellen leiser, leise Stellen lauter.</param>
public sealed record AudioShape(AudioLayout Layout = AudioLayout.Automatic, bool Upmixes = false, int DialogDecibels = 0, bool IsNight = false)
{
    /// <summary>Die gewünschte Tonausgabe, falls die Nachricht eines anderen Pluuu Players danach fragt.</summary>
    public static AudioLayout? Order(string text) => text.StartsWith("ton=", StringComparison.Ordinal) && Enum.TryParse<AudioLayout>(text[4..], out var layout) ? layout : null;

    /// <summary>Lautsprecher in der Sprache von mpv.</summary>
    [System.Text.Json.Serialization.JsonIgnore] public string Speakers => Layout switch { AudioLayout.Stereo => "stereo", AudioLayout.Surround51 => "5.1", AudioLayout.Surround71 => "7.1", _ => "auto-safe" };

    /// <summary>Ob der Ton dafür umgewandelt werden muss.</summary>
    public bool NeedsPcm(int channels) => IsNight || DialogDecibels > 0 || Layout is AudioLayout.Stereo or AudioLayout.Surround71 || Layout == AudioLayout.Surround51 && channels > 6 || Upmixes && channels == 2;

    /// <summary>Filter von FFmpeg für diese Tonspur, in der Reihenfolge, in der sie wirken. Leer, wenn nichts zu tun ist.</summary>
    public string Filters(int channels)
    {
        List<string> filters = [];
        static string Text(double number) => number.ToString("0.###", System.Globalization.CultureInfo.InvariantCulture);
        if (DialogDecibels > 0)
        {
            var gain = Math.Pow(10, DialogDecibels / 20.0);
            // Bei Raumklang liegen Stimmen auf dem dritten Kanal, bei Stereo in dem, was links und rechts gleich ist.
            if (channels is 6 or 8) filters.Add($"pan={(channels == 6 ? "5.1" : "7.1")}|" + string.Join("|", Enumerable.Range(0, channels).Select(channel => $"c{channel}={(channel == 2 ? Text(gain) + "*" : "")}c{channel}")));
            else if (channels == 2) filters.Add($"pan=stereo|c0={Text((gain + 1) / 2)}*c0+{Text((gain - 1) / 2)}*c1|c1={Text((gain - 1) / 2)}*c0+{Text((gain + 1) / 2)}*c1");
        }
        if (Upmixes && channels == 2 && Layout != AudioLayout.Stereo) filters.Add($"surround=chl_out={(Layout == AudioLayout.Surround71 ? "7.1" : "5.1")}:chl_in=stereo");
        // Alles über -30 dB wird viermal schwächer, danach kommt das Ganze 10 dB lauter.
        if (IsNight) filters.Add("acompressor=threshold=0.0316:ratio=4:attack=5:release=250:makeup=3.16");
        if (filters.Count > 0) filters.Add("alimiter=limit=0.95:level=disabled");
        return filters.Count == 0 ? "" : $"lavfi=[{string.Join(",", filters)}]";
    }
}

public static class AudioLayouts
{
    public static string Title(this AudioLayout layout) => layout switch
    {
        AudioLayout.Automatic => "Automatisch", AudioLayout.Stereo => "Stereo 2.0", AudioLayout.Surround51 => "5.1", AudioLayout.Surround71 => "7.1", _ => "Dolby Atmos",
    };
}
