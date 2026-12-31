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
        var folded = Folded(term);
        return items.DistinctBy(item => (item.Type, Folded(item.Title), item.ProductionYear, item.SeriesName))
            .OrderBy(item => Rank(item, folded)).ToList();
    }

    /// <summary>Titel, die sofort als Vorschlag passen: Die Eingabe steht am Anfang, an einem Wortanfang oder mittendrin.</summary>
    public static List<JellyfinItem> Matches(IEnumerable<JellyfinItem> items, string term, int limit)
    {
        var needle = Folded(term.Trim());
        return needle.Length == 0 ? []
            : Ranked(items.Where(item => Folded(item.Title).Contains(needle, StringComparison.Ordinal)), needle).Take(limit).ToList();
    }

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
        var title = Folded(item.Title);
        if (title.StartsWith(term, StringComparison.Ordinal)) return 0;
        for (var index = title.IndexOf(term, StringComparison.Ordinal); index > 0; index = title.IndexOf(term, index + 1, StringComparison.Ordinal))
            if (!char.IsLetterOrDigit(title[index - 1])) return 1;
        return title.Contains(term, StringComparison.Ordinal) ? 2 : 3;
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
public sealed record TitleQuery(string[] Types, string? ParentId = null, string? Genre = null, string? Tag = null, TitleSort Sort = TitleSort.Name)
{
    internal IEnumerable<(string, string?)> SortParameters
    {
        get
        {
            var (key, order) = Sort switch
            {
                TitleSort.Newest => ("DateCreated", "Descending"),
                TitleSort.Rating => ("CommunityRating", "Descending"),
                TitleSort.Year => ("PremiereDate", "Descending"),
                _ => ("SortName", "Ascending"),
            };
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
