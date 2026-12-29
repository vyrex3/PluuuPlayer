using System.Net;
using System.Security.Cryptography;
using System.Text;
using Avalonia.Media.Imaging;
using SkiaSharp;

namespace PluuuPlayer.Core;

/// <summary>Ein entpacktes Bild im Speicher und wie viele Ansichten es gerade zeigen.</summary>
public sealed class Picture
{
    internal Picture(string url, Bitmap image) => (Url, Image, Bytes) = (url, image, image.PixelSize.Width * image.PixelSize.Height * 4L);

    public Bitmap Image { get; }
    internal string Url { get; }
    internal long Bytes { get; }
    internal int Users { get; set; }
    internal bool IsGone { get; set; }
}

/// <summary>
/// Lädt Bilder und hält sie im Speicher und auf der Festplatte. Nach einem Fehler versucht es die App erneut. Wer ein Bild zeigt, holt es mit
/// <see cref="Take"/> und gibt es mit <see cref="Return"/> zurück. Bilder liegen außerhalb von .NET, dessen Aufräumer sieht ihre Größe nicht und
/// käme viel zu spät. Deshalb gibt die App sie selbst frei. Alles außer dem Laden läuft auf dem Thread der Oberfläche.
/// </summary>
public static class ImageStore
{
    private const long DiskLimit = 512L * 1024 * 1024;
    /// <summary>So viel bleibt für Bilder liegen, die gerade niemand zeigt. Der Weg zurück geht damit ohne Nachladen.</summary>
    private const long MemoryLimit = 96L * 1024 * 1024;

    private static readonly string Folder = Folders.Create(Path.Combine(Folders.Cache, "Bilder"));
    private static readonly HttpClient Http = new(TrackerCenter.Reroute(new SocketsHttpHandler
    {
        MaxConnectionsPerServer = 8, AutomaticDecompression = DecompressionMethods.All, PooledConnectionLifetime = TimeSpan.FromMinutes(5),
    }))
    {
        Timeout = TimeSpan.FromSeconds(30),
        // Ohne Namen gibt Trakt keine Bilder heraus.
        DefaultRequestHeaders = { UserAgent = { new System.Net.Http.Headers.ProductInfoHeaderValue("pluuu-player", AppInfo.Version) } },
    };

    private static readonly Dictionary<string, Picture> Known = [];
    /// <summary>Bilder, die gerade niemand zeigt. Das zuletzt benutzte steht vorn.</summary>
    private static readonly LinkedList<Picture> Idle = [];
    private static long _idleBytes;
    /// <summary>Laufende Anfragen. Braucht eine zweite Kachel dasselbe Bild, wartet sie mit, statt es noch einmal zu laden.</summary>
    private static readonly Dictionary<string, Task<Picture?>> Running = [];
    private static readonly SemaphoreSlim Decoders = new(2);

    /// <summary>Für Prüfungen: wie viel gerade im Speicher liegt.</summary>
    internal static string Summary { get { try { return $"{Known.Count} Bilder mit {Known.Values.Sum(picture => picture.Bytes) / 1048576} MB, davon {_idleBytes / 1048576} MB ungenutzt"; } catch (InvalidOperationException) { return "Bilder ?"; } } }

    /// <summary>Holt ein Bild, das schon im Speicher liegt.</summary>
    public static Picture? TakeKnown(string url)
    {
        if (!Known.TryGetValue(url, out var picture)) return null;
        if (picture.Users++ == 0 && Idle.Remove(picture)) _idleBytes -= picture.Bytes;
        return picture;
    }

    /// <param name="width">Breite in Bildpunkten, die gebraucht wird. Manche Server liefern trotzdem das Original, das entpackt die App kleiner.</param>
    public static async Task<Picture?> Take(string url, int width)
    {
        if (url.Contains("://") && (!Uri.TryCreate(url, UriKind.Absolute, out var address) || address.Scheme is not ("http" or "https"))) return null;
        while (true)
        {
            if (TakeKnown(url) is { } known) return known;
            if (!Running.TryGetValue(url, out var running)) Running[url] = running = Load(url, width);
            // Zwischen Laden und Weiterlaufen kann das Bild schon wieder verdrängt sein. Dann noch einmal von vorn.
            if (await running is not { IsGone: true }) return TakeKnown(url);
        }
    }

    public static void Return(Picture picture)
    {
        if (--picture.Users > 0) return;
        Idle.AddFirst(picture);
        _idleBytes += picture.Bytes;
        Shrink(MemoryLimit);
    }

    /// <summary>Gibt die ältesten Bilder frei, die gerade niemand zeigt.</summary>
    /// <param name="limit">So viel darf liegen bleiben.</param>
    public static void Shrink(long limit = 24L * 1024 * 1024)
    {
        while (_idleBytes > limit && Idle.Last is { } oldest)
        {
            Idle.RemoveLast();
            Known.Remove(oldest.Value.Url);
            _idleBytes -= oldest.Value.Bytes;
            oldest.Value.IsGone = true;
            // Was noch auf dem Bildschirm steht, hält sich seine eigene Kopie des Verweises.
            oldest.Value.Image.Dispose();
        }
    }

    private static async Task<Picture?> Load(string url, int width)
    {
        Bitmap? image;
        try { image = await Task.Run(() => Fetch(url, width)); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException or UriFormatException) { return null; }
        finally { Running.Remove(url); }
        if (image is null) return null;
        var picture = new Picture(url, image) { Users = 1 };
        Known[url] = picture;
        Return(picture);
        return picture;
    }

    /// <summary>Laden und Entpacken laufen abseits der Oberfläche, damit das Scrollen flüssig bleibt.</summary>
    private static async Task<Bitmap?> Fetch(string url, int width)
    {
        if (!url.Contains("://")) return await Decode(url, width);
        // Jede Adresse enthält eine Prüfsumme des Bildes. Was einmal geladen ist, bleibt also gültig.
        var file = Path.Combine(Folder, Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(url)))[..40]);
        if (File.Exists(file))
        {
            if (await Decode(file, width) is { } saved) return saved;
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
                if (await Decode(file, width) is { } image) return image;
            }
            catch (Exception error) when (error is HttpRequestException or OperationCanceledException or IOException or UnauthorizedAccessException) { }
        }
        return null;
    }

    private static async Task<Bitmap?> Decode(string file, int width)
    {
        await Decoders.WaitAsync();
        try
        {
            using (var codec = SKCodec.Create(file))
                if (codec is null) return null;
                else if (codec.Info.Width <= width * 1.3) width = 0;
            await using var stream = File.OpenRead(file);
            return width > 0 ? Bitmap.DecodeToWidth(stream, width, BitmapInterpolationMode.MediumQuality) : new Bitmap(stream);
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
