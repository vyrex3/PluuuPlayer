using PluuuPlayer.JellyfinKit;

namespace PluuuPlayer.Core;

/// <summary>Knopf „Aufnehmen“ im Player: Der Server nimmt auf. Darf er nicht, schneidet dieser PC mit.</summary>
/// <param name="playing">Kennung des laufenden Senders. null, wenn der Player zu ist.</param>
/// <param name="record">Beginnt den Mitschnitt auf diesem PC. false, wenn es gerade nicht geht.</param>
public sealed class ChannelRecorder(RecordingCenter center, Func<string?> playing, Func<JellyfinItem, bool> record)
{
    public const string FolderFailure = "Der Mitschnitt geht nicht, weil sich der Ordner „Aufnahmen“ bei deinen Downloads nicht beschreiben lässt.";

    private bool _isBusy;

    /// <summary>Was dabei herauskam. null: Der vorige Tastendruck ist noch nicht erledigt.</summary>
    public async Task<string?> Toggle(JellyfinItem channel)
    {
        if (_isBusy) return null;
        _isBusy = true;
        try
        {
            await center.Open(isForced: center.Timers is null);
            // Eine unbekannte Liste heißt nicht, dass nichts läuft.
            if (center.Timers is null) return center.Failure;
            if (center.Running(channel.Id) is { } running) return await center.Cancel(running) ?? "Aufnahme beendet. Du findest sie unter Live-TV, „Aufnahmen“.";
            if (await center.Record(channel) is not { } failure) return "Der Server nimmt auf.";
            // Inzwischen läuft vielleicht ein anderer Sender. Der soll nicht unter falschem Namen in der Datei landen.
            if (playing() != channel.Id) return failure;
            return RecordHere(channel) switch
            {
                null => "Der Server kann gerade nicht aufnehmen. Dieser PC schneidet mit, solange der Sender läuft.",
                FolderFailure => FolderFailure,
                _ => failure,
            };
        }
        finally { _isBusy = false; }
    }

    /// <summary>Schneidet auf diesem PC mit, ohne den Server zu fragen.</summary>
    /// <returns>Warum es nicht geht. null: Der Mitschnitt läuft.</returns>
    public string? RecordHere(JellyfinItem channel)
    {
        try { return record(channel) ? null : "Der Sender läuft noch nicht. Versuch es gleich noch einmal."; }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException) { return FolderFailure; }
    }
}
