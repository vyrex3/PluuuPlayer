using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Core;

/// <summary>Staffeln und Folgen einer Serie für die Auswahl im Player. Geladenes bleibt da, solange der Player offen ist.</summary>
public sealed class EpisodeBook(JellyfinClient client, string seriesId)
{
    /// <param name="Id">null: Der Server kennt keine Staffeln, die Folgen sind nach ihrer Nummer geordnet.</param>
    public sealed record Season(string? Id, int? Number, string Name)
    {
        public string Title => Number switch { 0 => "Extras", { } number => $"Staffel {number}", null => Name };
    }

    private readonly Dictionary<Season, List<JellyfinItem>> _episodes = [];

    public string SeriesId => seriesId;
    public List<Season> Seasons { get; private set; } = [];

    public async Task Open()
    {
        if (Seasons.Count > 0) return;
        Seasons = (await client.Seasons(seriesId)).Select(season => new Season(season.Id, season.IndexNumber, season.Title)).ToList();
        if (Seasons.Count == 0) await LoadAll();
    }

    /// <summary>Manche Plugins liefern keine Staffeln.</summary>
    private async Task LoadAll()
    {
        var groups = (await client.AllEpisodes(seriesId)).GroupBy(episode => episode.ParentIndexNumber ?? 1).OrderBy(group => group.Key).ToList();
        _episodes.Clear();
        foreach (var group in groups) _episodes[new Season(null, group.Key, "")] = [.. group];
        Seasons = [.. _episodes.Keys];
    }

    public List<JellyfinItem>? Episodes(Season season) => _episodes.GetValueOrDefault(season);

    public async Task Load(Season season, bool isForced = false)
    {
        if (!isForced && _episodes.ContainsKey(season)) return;
        if (season.Id is not { } id)
        {
            await LoadAll();
            return;
        }
        var found = await client.Episodes(seriesId, id);
        if (found.Count == 0) found = (await client.AllEpisodes(seriesId)).Where(episode => episode.ParentIndexNumber == season.Number).ToList();
        _episodes[season] = found;
    }

    /// <summary>Die Staffel, zu der eine Folge gehört.</summary>
    public Season? SeasonOf(JellyfinItem episode) => Seasons.FirstOrDefault(season => season.Id is not null && season.Id == episode.SeasonId)
        ?? Seasons.FirstOrDefault(season => season.Number == (episode.ParentIndexNumber ?? 1)) ?? Seasons.FirstOrDefault(season => season.Number > 0) ?? Seasons.FirstOrDefault();
}
