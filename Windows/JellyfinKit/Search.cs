using System.Globalization;
using System.Text;

namespace PluuuPlayer.JellyfinKit;

/// <summary>Sortiert Suchtreffer so, wie man sie beim Tippen erwartet.</summary>
public static class SearchRanking
{
    /// <summary>
    /// Titel, die mit der Eingabe beginnen, kommen zuerst, danach Treffer am Anfang eines Wortes, dann der Rest.
    /// Derselbe Titel aus mehreren Mediatheken erscheint nur einmal.
    /// </summary>
    public static List<JellyfinItem> Ranked(IEnumerable<JellyfinItem> items, string term)
    {
        var folded = TitleText.Plain(term);
        return items.DistinctBy(item => (item.Type, TitleText.Plain(item.Title), item.ProductionYear, item.SeriesName))
            .OrderBy(item => Rank(item, folded)).ToList();
    }

    /// <summary>Titel, die sofort als Vorschlag passen: Die Eingabe steht am Anfang, an einem Wortanfang oder mittendrin.</summary>
    public static List<JellyfinItem> Matches(IEnumerable<JellyfinItem> items, string term, int limit)
    {
        var words = TitleText.Words(term);
        return words.Length == 0 ? [] : Ranked(items.Where(item => Fits(item, words)), term).Take(limit).ToList();
    }

    /// <summary>Alle Wörter kommen im Titel oder im Originaltitel vor, in beliebiger Reihenfolge.</summary>
    public static bool Fits(JellyfinItem item, IReadOnlyCollection<string> words) => Names(item).Any(name => words.All(word => name.Contains(word, StringComparison.Ordinal)));

    private static IEnumerable<string> Names(JellyfinItem item) => new[] { item.Title, item.OriginalTitle }.OfType<string>().Select(TitleText.Plain);

    /// <summary>Der ähnlichste Titel bei einem Tippfehler, zum Beispiel „Neonregen" für „Neonrgen".</summary>
    public static string? Correction(string term, IEnumerable<JellyfinItem> items)
    {
        term = Folded(term);
        if (term.Length < 4) return null;
        var allowed = term.Length >= 8 ? 2 : 1;
        string? best = null;
        var bestDistance = int.MaxValue;
        foreach (var item in items)
        {
            var title = Folded(item.Title);
            // Beim Tippen fehlt oft noch das Ende, deshalb zählt nur der Anfang des Titels.
            for (var length = term.Length - 1; length <= term.Length + 1 && length <= title.Length; length++)
            {
                if (Distance(term, title[..length], Math.Min(allowed, bestDistance - 1)) is { } found)
                    (best, bestDistance) = (item.Title, found);
            }
            if (bestDistance == 1) break;
        }
        return best;
    }

    /// <summary>Zahl der Tippfehler zwischen zwei Wörtern, null ab mehr als <paramref name="limit"/>.</summary>
    private static int? Distance(string left, string right, int limit)
    {
        if (limit < 0) return null;
        var row = Enumerable.Range(0, right.Length + 1).ToArray();
        for (var i = 0; i < left.Length; i++)
        {
            var diagonal = row[0];
            row[0] = i + 1;
            for (var j = 0; j < right.Length; j++)
            {
                var cost = Math.Min(diagonal + (left[i] == right[j] ? 0 : 1), Math.Min(row[j], row[j + 1]) + 1);
                diagonal = row[j + 1];
                row[j + 1] = cost;
            }
            if (row.Min() > limit) return null;
        }
        return row[^1] <= limit ? row[^1] : null;
    }

    private static int Rank(JellyfinItem item, string term)
    {
        var names = Names(item).ToList();
        return names.Any(name => name.StartsWith(term, StringComparison.Ordinal)) ? 0
            : names.Any(name => name.Contains(" " + term, StringComparison.Ordinal)) ? 1 : names.Any(name => name.Contains(term, StringComparison.Ordinal)) ? 2 : 3;
    }

    /// <summary>Kleinbuchstaben ohne Punkte und Akzente: "Föhn" wird "fohn".</summary>
    internal static string Folded(string text)
    {
        var result = new StringBuilder(text.Length);
        foreach (var character in text.Normalize(NormalizationForm.FormD))
            if (CharUnicodeInfo.GetUnicodeCategory(character) != UnicodeCategory.NonSpacingMark) result.Append(char.ToLowerInvariant(character));
        return result.ToString();
    }
}

public enum TitleSort { Name, Newest, Rating, Year }

/// <summary>Beschreibt eine Auswahl von Titeln über alle Mediatheken hinweg.</summary>
/// <param name="IsReversed">Umgekehrte Reihenfolge, zum Beispiel Z bis A.</param>
/// <param name="Ids">Nur diese Titel.</param>
/// <param name="IsDeep">false: nur, was direkt in diesem Ordner liegt.</param>
public sealed record TitleQuery(
    string[] Types, string? ParentId = null, string? Genre = null, string? Tag = null, TitleSort Sort = TitleSort.Name, bool IsReversed = false, TitleFilter? Filter = null,
    string[]? Ids = null, bool IsDeep = true)
{
    internal IEnumerable<(string, string?)> SortParameters
    {
        get
        {
            var key = Sort switch { TitleSort.Newest => "DateCreated", TitleSort.Rating => "CommunityRating", TitleSort.Year => "PremiereDate", _ => "SortName" };
            var order = Sort == TitleSort.Name != IsReversed ? "Ascending" : "Descending";
            // Bei Gleichstand bleibt die Reihenfolge fest, sonst kämen beim Blättern Titel doppelt.
            return [("sortBy", key), ("sortBy", "SortName"), ("sortOrder", order)];
        }
    }
}

/// <summary>Blättert durch mehrere Abfragen nacheinander und liefert jeden Titel nur einmal.</summary>
public sealed class TitlePager(IEnumerable<TitleQuery> queries, int limit = 60, Func<JellyfinItem, bool>? includes = null)
{
    private readonly Queue<TitleQuery> _queries = new(queries);
    private readonly HashSet<string> _known = [];
    /// <summary>Was die laufende Abfrage schon geliefert hat, auch Titel, die nicht passten.</summary>
    private readonly HashSet<string> _seen = [];
    private int _startIndex;

    public bool IsFinished => _queries.Count == 0;

    /// <summary>Die nächsten Titel. Leer nur dann, wenn es keine mehr gibt.</summary>
    public async Task<List<JellyfinItem>> Next(Func<TitleQuery, int, int, Task<List<JellyfinItem>>> load)
    {
        while (_queries.TryPeek(out var query))
        {
            var page = await load(query, _startIndex, limit);
            _startIndex += page.Count;
            // Manche Plugins können nicht blättern und schicken immer dieselbe Seite. Ohne etwas Neues ist hier Schluss.
            var before = _seen.Count;
            _seen.UnionWith(page.Select(item => item.Id));
            if (page.Count < limit || _seen.Count == before)
            {
                _queries.Dequeue();
                _startIndex = 0;
                _seen.Clear();
            }
            var fresh = page.Where(item => includes?.Invoke(item) != false && _known.Add(item.Id)).ToList();
            if (fresh.Count > 0) return fresh;
        }
        return [];
    }
}
