using System.Net;
using System.Security.Cryptography;
using System.Text;
using Avalonia.Media.Imaging;

namespace PluuuPlayer.Core;

/// <summary>Lädt Bilder und hält sie im Speicher und auf der Festplatte. Nach einem Fehler versucht es die App erneut.</summary>
public static class ImageStore
{
    private const long DiskLimit = 512L * 1024 * 1024;
    private const long MemoryLimit = 220L * 1024 * 1024;

    private static readonly string Folder = Folders.Create(Path.Combine(Folders.Cache, "Bilder"));
    private static readonly HttpClient Http = new(new SocketsHttpHandler
    {
        MaxConnectionsPerServer = 8, AutomaticDecompression = DecompressionMethods.All, PooledConnectionLifetime = TimeSpan.FromMinutes(5),
    })
    { Timeout = TimeSpan.FromSeconds(30) };

    /// <summary>Zuletzt benutzte Bilder stehen vorn. Nur auf dem Thread der Oberfläche verwenden.</summary>
    private static readonly LinkedList<(string Key, Bitmap Image, long Bytes)> Recent = [];
    private static readonly Dictionary<string, LinkedListNode<(string Key, Bitmap Image, long Bytes)>> Known = [];
    /// <summary>Laufende Anfragen. Braucht eine zweite Kachel dasselbe Bild, wartet sie mit, statt es noch einmal zu laden.</summary>
    private static readonly Dictionary<string, Task<Bitmap?>> Running = [];
    private static readonly SemaphoreSlim Decoders = new(2);
    private static long _bytes;

    public static Bitmap? Cached(string url)
    {
        if (!Known.TryGetValue(url, out var node)) return null;
        Recent.Remove(node);
        Recent.AddFirst(node);
        return node.Value.Image;
    }

    public static async Task<Bitmap?> Load(string url)
    {
        if (Cached(url) is { } cached) return cached;
        if (Running.TryGetValue(url, out var running)) return await running;
        var task = Task.Run(() => Fetch(url));
        Running[url] = task;
        var image = await task;
        Running.Remove(url);
        if (image is null || Known.ContainsKey(url)) return image;
        long bytes = image.PixelSize.Width * image.PixelSize.Height * 4L;
        Known[url] = Recent.AddFirst((url, image, bytes));
        _bytes += bytes;
        // Aus dem Speicher genommene Bilder räumt .NET weg, sobald keine Kachel sie mehr zeigt.
        while (_bytes > MemoryLimit && Recent.Last is { } oldest)
        {
            _bytes -= oldest.Value.Bytes;
            Known.Remove(oldest.Value.Key);
            Recent.RemoveLast();
        }
        return image;
    }

    /// <summary>Laden und Entpacken laufen abseits der Oberfläche, damit das Scrollen flüssig bleibt.</summary>
    private static async Task<Bitmap?> Fetch(string url)
    {
        if (!url.Contains("://")) return await Decode(url);
        // Jede Adresse enthält eine Prüfsumme des Bildes. Was einmal geladen ist, bleibt also gültig.
        var file = Path.Combine(Folder, Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(url)))[..40]);
        if (File.Exists(file))
        {
            if (await Decode(file) is { } saved) return saved;
            File.Delete(file);
        }
        for (var attempt = 0; attempt < 3; attempt++)
        {
            if (attempt > 0) await Task.Delay(TimeSpan.FromSeconds(attempt));
            try
            {
                using var response = await Http.GetAsync(url);
                // Fehlt das Bild auf dem Server, hilft auch ein zweiter Versuch nicht.
                if ((int)response.StatusCode is >= 400 and < 500) return null;
                if (response.StatusCode != HttpStatusCode.OK) continue;
                var part = $"{file}.{Environment.CurrentManagedThreadId}";
                await File.WriteAllBytesAsync(part, await response.Content.ReadAsByteArrayAsync());
                File.Move(part, file, overwrite: true);
                if (await Decode(file) is { } image) return image;
            }
            catch (Exception error) when (error is HttpRequestException or OperationCanceledException or IOException or UnauthorizedAccessException) { }
        }
        return null;
    }

    private static async Task<Bitmap?> Decode(string file)
    {
        await Decoders.WaitAsync();
        try
        {
            await using var stream = File.OpenRead(file);
            return new Bitmap(stream);
        }
        catch (Exception) { return null; }
        finally { Decoders.Release(); }
    }

    /// <summary>Löscht beim Start die ältesten Bilder, wenn der Ordner zu groß geworden ist.</summary>
    public static void Trim() => Task.Run(() =>
    {
        try
        {
            var files = new DirectoryInfo(Folder).GetFiles().OrderByDescending(file => file.LastAccessTimeUtc).ToList();
            long total = 0;
            foreach (var file in files)
                if ((total += file.Length) > DiskLimit) file.Delete();
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
    });
}
