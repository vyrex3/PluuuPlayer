using System.Security.Cryptography;
using System.Text;
using PluuuPlayer.JellyfinKit;
using PluuuPlayer.Trackers;

namespace PluuuPlayer.Core;

/// <summary>Figuren eines Anime samt deutscher Übersetzung. Einmal geladen, bleiben sie eine Woche gemerkt.</summary>
public sealed class CharacterCenter
{
    /// <summary>MyMemory erlaubt 5000 Zeichen am Tag. Ein Rest bleibt für Figuren, die man selbst öffnet.</summary>
    private const int AutomaticPerDay = 3000;

    private sealed record Usage { public DateTime Day { get; init; } public int Letters { get; init; } }

    private readonly CharacterService _service = new(AppInfo.Version, TrackerCenter.Rerouted);
    private readonly Translator _translator = new(TrackerCenter.Rerouted);
    private readonly Dictionary<string, List<AnimeCharacter>> _known = [];
    private readonly Dictionary<string, string> _german = Preferences.Load<Dictionary<string, string>>("uebersetzungen");
    private readonly HashSet<string> _asking = [];

    /// <summary>Eine Übersetzung ist da.</summary>
    public event Action? Translated;

    private readonly Dictionary<string, bool> _isAnime = [];

    /// <summary>Kennzeichnet den Titel, falls er ein Anime ist: am Titel selbst, an seiner Mediathek oder, ohne brauchbares Genre, über AniList.</summary>
    public async Task<JellyfinItem> Recognize(JellyfinItem item, JellyfinClient client)
    {
        if (item.IsAnime || item.Kind is not (ItemKind.Movie or ItemKind.Series)) return item;
        if (!_isAnime.TryGetValue(item.Id, out var isAnime))
        {
            isAnime = (await client.Recognized(item)).IsAnime;
            if (!isAnime && item.CouldBeAnime)
            {
                try { isAnime = (await Load(item, isCertain: false)).Count > 0; }
                catch (Exception error) when (error is TrackerException or HttpRequestException or OperationCanceledException) { return item; }
            }
            _isAnime[item.Id] = isAnime;
        }
        return isAnime ? item.AsAnime() : item;
    }

    public async Task<List<AnimeCharacter>> Load(JellyfinItem item, bool isCertain = true)
    {
        if (_known.TryGetValue(item.Id, out var known)) return known;
        var key = "figuren2-" + item.Id;
        if (DiskCache.Age(key) < TimeSpan.FromDays(7) && await DiskCache.Load<List<AnimeCharacter>>(key) is { Count: > 0 } saved) return _known[item.Id] = saved;
        var ids = (item.ProviderIds ?? []).Where(id => !string.IsNullOrEmpty(id.Value)).GroupBy(id => id.Key.ToLowerInvariant()).ToDictionary(group => group.Key, group => group.First().Value!);
        var found = await _service.Load(TitleMatcher<JellyfinItem>.SeriesTitle(item.Title), item.OriginalTitle, item.ProductionYear, item.Kind == ItemKind.Movie, ids, isCertain: isCertain);
        if (found.Count > 0) DiskCache.Save(key, found);
        // Ein leeres Ergebnis der vorsichtigen Suche gilt nicht für die genaue.
        if (found.Count > 0 || isCertain) _known[item.Id] = found;
        return found;
    }

    /// <summary>Deutsch, wenn die Übersetzung schon da ist, sonst der englische Text.</summary>
    public string Text(string english) => _german.GetValueOrDefault(Key(english), english);
    public bool IsGerman(string english) => _german.ContainsKey(Key(english));

    /// <param name="isAutomatic">Von der App selbst angestoßen. Dafür gibt es am Tag nur einen Teil des Kontingents.</param>
    public async Task Translate(string? english, bool isAutomatic)
    {
        if (english is null || IsGerman(english) || !_asking.Add(english)) return;
        try
        {
            var usage = Preferences.Load<Usage>("uebersetzt");
            if (usage.Day != DateTime.Today) usage = new Usage { Day = DateTime.Today };
            if (!isAutomatic || usage.Letters + english.Length <= AutomaticPerDay)
            {
                Preferences.Save("uebersetzt", usage with { Letters = usage.Letters + english.Length });
                if (await _translator.German(english) is { } german)
                {
                    _german[Key(english)] = german;
                    Preferences.Save("uebersetzungen", _german);
                    Translated?.Invoke();
                }
            }
        }
        finally { _asking.Remove(english); }
    }

    private static string Key(string text) => Convert.ToHexString(SHA1.HashData(Encoding.UTF8.GetBytes(text)))[..16];
}
