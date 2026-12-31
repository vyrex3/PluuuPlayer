using Avalonia.Threading;
using Velopack;
using Velopack.Sources;

namespace PluuuPlayer.Core;

/// <summary>Sucht bei GitHub nach einer neuen Version und spielt sie ein. Die Adresse zeigt immer auf die neueste.</summary>
public sealed class UpdateCenter
{
    private sealed record Saved { public string Asked { get; init; } = ""; }
    private const string Address = "https://github.com/vyrex3x/PluuuPlayer/releases/latest/download", Key = "aktualisierung";
    /// <summary>Bei Prüfungen ein Ordner mit einer neueren Fassung. Dann fragt die App auch nicht nach.</summary>
    private static readonly string? Stage = Folders.IsTest ? Environment.GetEnvironmentVariable("PLUUU_UPDATES") : null;

    private readonly UpdateManager? _manager;
    private UpdateInfo? _found;
    private bool _isLooking;

    /// <summary>Neue Version, falls es eine gibt.</summary>
    public string? Version { get; private set; }
    public int? Progress { get; private set; }
    /// <summary>Was die letzte Suche ergab, wenn jemand selbst danach gefragt hat.</summary>
    public string? Message { get; private set; }
    public event Action? Changed;
    /// <summary>Eine Version, nach der noch nicht gefragt wurde.</summary>
    public event Action<string>? Offered;
    /// <summary>Alles ist geladen. Sobald sich die App beendet, startet die neue Fassung.</summary>
    public event Action? Restarting;

    public UpdateCenter()
    {
        if (Folders.IsTest && Stage is null) return;
        try
        {
            var manager = new UpdateManager(Stage is null ? new SimpleWebSource(Address) : new SimpleFileSource(new DirectoryInfo(Stage)));
            if (manager.IsInstalled) _manager = manager;
        }
        catch (Exception) { /* Nicht über die Installationsdatei eingerichtet, zum Beispiel beim Entwickeln. */ }
    }

    public async Task Look(bool isAsked = false)
    {
        if (_isLooking || Progress is not null) return;
        _isLooking = true;
        if (isAsked) Show("Wird gesucht …");
        string? message;
        try
        {
            _found = _manager is null ? null : await _manager.CheckForUpdatesAsync();
            Version = _found?.TargetFullRelease.Version.ToString();
            message = _manager is null ? "Diese Fassung kann sich nicht selbst aktualisieren." : Version is null ? "Du hast die neueste Version." : null;
        }
        catch (Exception) { message = "GitHub antwortet gerade nicht."; }
        _isLooking = false;
        Show(isAsked ? message : null);
        if (Version is not { } version) return;
        if (Stage is not null) await Install();
        else if (!isAsked && Preferences.Load<Saved>(Key).Asked != version)
        {
            // Nach jeder Version nur einmal. In den Einstellungen steht sie weiter.
            Preferences.Save(Key, new Saved { Asked = version });
            Offered?.Invoke(version);
        }
    }

    public async Task Install()
    {
        if (_manager is null || _found is not { } found || Progress is not null) return;
        Progress = 0;
        Show(null);
        try
        {
            await _manager.DownloadUpdatesAsync(found, percent => Dispatcher.UIThread.Post(() =>
            {
                if (Progress is null) return;
                Progress = percent;
                Changed?.Invoke();
            }));
            // Erst nach dem Beenden, damit die Stelle im Film noch beim Server ankommt.
            _manager.WaitExitThenApplyUpdates(found.TargetFullRelease, silent: false, restart: true);
            Restarting?.Invoke();
        }
        catch (Exception)
        {
            Progress = null;
            Show("Das Laden hat nicht geklappt. Versuch es später noch einmal.");
        }
    }

    private void Show(string? message)
    {
        Message = message;
        Changed?.Invoke();
    }
}
