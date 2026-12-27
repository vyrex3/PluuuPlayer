using System.Net;
using System.Net.Http.Headers;

namespace PluuuPlayer.JellyfinKit;

/// <summary>
/// Fragt jede Quelle kurz nach einem Stück aus der Mitte. Antwortet sie darauf, kann man spulen.
/// Steht der beste Weg fest, warten Filme nicht mehr auf langsame Antworten der übrigen.
/// </summary>
public static class StreamProbe
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(6) };

    public static async Task<Dictionary<StreamCandidate, RangeSupport>> Support(IEnumerable<StreamCandidate> candidates)
    {
        var open = candidates.Where(candidate => candidate.Method is not (StreamMethod.Transcode or StreamMethod.Local)).ToList();
        using var cancel = new CancellationTokenSource();
        var running = open.Select(async candidate => (candidate, support: await Probe(candidate, cancel.Token))).ToList();
        Dictionary<StreamCandidate, RangeSupport> result = [];
        while (running.Count > 0)
        {
            var done = await Task.WhenAny(running);
            running.Remove(done);
            var (candidate, support) = await done;
            result[candidate] = support;
            var best = open.FirstOrDefault(other => !result.TryGetValue(other, out var known) || known == RangeSupport.Supported);
            if (best is null || !result.ContainsKey(best)) continue;
            await cancel.CancelAsync();
            break;
        }
        return result;
    }

    private static async Task<RangeSupport> Probe(StreamCandidate candidate, CancellationToken cancel)
    {
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, candidate.Url);
            foreach (var (name, value) in candidate.Headers) request.Headers.TryAddWithoutValidation(name, value);
            request.Headers.Range = new RangeHeaderValue(65536, 65599);
            // Nur die Kopfzeilen zählen. Sonst käme womöglich der ganze Film.
            using var response = await Http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancel);
            return response.StatusCode switch
            {
                HttpStatusCode.PartialContent => RangeSupport.Supported,
                HttpStatusCode.OK => RangeSupport.Unsupported,
                _ => RangeSupport.Unreachable,
            };
        }
        catch (Exception error) when (error is HttpRequestException or OperationCanceledException or InvalidOperationException or UriFormatException)
        {
            return RangeSupport.Unreachable;
        }
    }
}
