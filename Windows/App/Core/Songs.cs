using System.Runtime.InteropServices;
using PluuuPlayer.Player;
using PluuuPlayer.Trackers;

namespace PluuuPlayer.Core;

public enum SongState { Idle, Listening, Found, Failed }

/// <summary>Findet heraus, welches Lied im Film gerade läuft. Fragt nur auf Knopfdruck.</summary>
public sealed class SongCenter
{
    public sealed record Account { public string Key { get; init; } = ""; }

    private const int Rate = 16_000;

    public SongState State { get; private set; }
    public Song? Song { get; private set; }
    public string? Failure { get; private set; }
    public event Action? Changed;

    private CancellationTokenSource? _search;

    /// <summary>Eigener Schlüssel bei AudD. Leer: der öffentliche zum Ausprobieren.</summary>
    public string Key
    {
        get;
        set
        {
            field = value.Trim();
            Vault.Save("lieder", new Account { Key = field });
        }
    } = Vault.Load<Account>("lieder")?.Key ?? "";

    public async Task Listen(PlaybackController playback)
    {
        if (State == SongState.Listening) return;
        _search?.Cancel();
        var search = _search = new CancellationTokenSource();
        Show(SongState.Listening);
        var clip = Path.Combine(Folders.Cache, "lied.mkv");
        try
        {
            if (!await playback.SaveSound(clip, SongFinder.Seconds + 2)) throw new SongException(SongFailure.NoSound);
            var sound = await Task.Run(() => Samples(clip), search.Token);
            // Für Prüfungen antwortet der Beispielserver statt des echten Dienstes.
            var finder = new SongFinder(Key, TrackerCenter.Rerouted);
            var song = await Task.Run(() => finder.Find(SongFinder.Wav(sound, Rate), search.Token), search.Token);
            if (search == _search) Show(SongState.Found, song);
        }
        catch (OperationCanceledException) { }
        catch (Exception error) when (error is SongException or IOException or InvalidOperationException or TimeoutException)
        {
            if (search == _search) Show(SongState.Failed, failure: error is SongException ? error.Message : new SongException(SongFailure.Failed).Message);
        }
        finally
        {
            try { File.Delete(clip); }
            catch (IOException) { }
        }
    }

    public void Close()
    {
        _search?.Cancel();
        _search = null;
        Show(SongState.Idle);
    }

    private void Show(SongState state, Song? song = null, string? failure = null)
    {
        (State, Song, Failure) = (state, song, failure);
        Changed?.Invoke();
    }

    /// <summary>Rechnet den Ausschnitt mit einem zweiten, unsichtbaren und stummen Player in einfache Tonwerte um.</summary>
    private static short[] Samples(string clip)
    {
        var file = clip + ".pcm";
        try
        {
            using var ended = new ManualResetEventSlim();
            var mpv = new Mpv(
            [
                ("config", "no"), ("terminal", "no"), ("ytdl", "no"), ("load-scripts", "no"), ("vid", "no"), ("sid", "no"), ("ao", "pcm"), ("ao-pcm-file", file), ("ao-pcm-waveheader", "no"),
                ("audio-channels", "mono"), ("audio-samplerate", $"{Rate}"), ("audio-format", "s16"), ("untimed", "yes"), ("idle", "yes"),
            ]);
            mpv.FileEnded += _ => ended.Set();
            mpv.Command("loadfile", clip, "replace");
            var isDone = ended.Wait(TimeSpan.FromSeconds(20));
            mpv.Dispose();
            mpv.Ended.Wait(TimeSpan.FromSeconds(5));
            if (!isDone) throw new TimeoutException();
            var data = File.Exists(file) ? File.ReadAllBytes(file) : [];
            var samples = MemoryMarshal.Cast<byte, short>(data.AsSpan(0, data.Length / 2 * 2)).ToArray();
            // Der Ausschnitt beginnt beim letzten Schlüsselbild und ist deshalb oft länger. Es zählt das Ende.
            return samples.Length <= SongFinder.Seconds * Rate ? samples : samples[^(SongFinder.Seconds * Rate)..];
        }
        finally { File.Delete(file); }
    }
}
