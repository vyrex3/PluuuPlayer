using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Core;

/// <summary>
/// Meldungen über die Wiedergabe gehen der Reihe nach an den Server. Sonst kann ein altes „läuft“ nach einem neuen „pausiert“ ankommen, und andere Geräte
/// sehen bis zu zehn Sekunden das Falsche. Läuft auf dem Thread der Oberfläche.
/// </summary>
public sealed class ReportLine
{
    private Task _last = Task.CompletedTask;
    private bool _isWaiting;

    /// <summary>Anfang und Ende. Das Ergebnis sagt, ob der Server es weiß.</summary>
    public Task<bool> Send(Func<Task> report)
    {
        _isWaiting = false;
        return Add(report);
    }

    /// <summary>Zwischenstand. <paramref name="report"/> liest ihn erst, wenn es an der Reihe ist. Wartet schon einer, reicht dieser.</summary>
    public void Update(Func<Task> report)
    {
        if (_isWaiting) return;
        _isWaiting = true;
        _ = Add(() =>
        {
            _isWaiting = false;
            return report();
        });
    }

    private Task<bool> Add(Func<Task> report)
    {
        var task = After(_last);
        _last = task;
        return task;

        async Task<bool> After(Task before)
        {
            await before;
            try
            {
                await report();
                return true;
            }
            // Ohne Verbindung läuft der Film trotzdem weiter.
            catch (Exception error) when (error is JellyfinException or HttpRequestException or OperationCanceledException) { return false; }
        }
    }
}
