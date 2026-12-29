using System.Diagnostics;

namespace PluuuPlayer.Core;

/// <summary>
/// Zählt bei Prüfungen mit <c>PLUUU_LECKS=1</c>, welche Ansichten noch im Speicher liegen, und schreibt es alle zehn Sekunden in „speicher.log“.
/// Steigt eine Zahl mit jeder Runde, hält sie jemand fest.
/// </summary>
internal static class Leaks
{
    private static readonly string? Wanted = Folders.IsTest ? Environment.GetEnvironmentVariable("PLUUU_LECKS") : null;
    private static readonly bool IsOn = !string.IsNullOrEmpty(Wanted);
    /// <summary>Die App öffnet und schließt Seiten und Player selbst, ohne dass ein Programm von außen sie ausliest.</summary>
    public static bool IsAlone => Wanted == "selbst";
    private static readonly List<(string Name, WeakReference Thing)> Known = [];

    public static void Watch(object thing)
    {
        if (!IsOn) return;
        lock (Known) Known.Add((thing.GetType().Name, new WeakReference(thing)));
    }

    public static void Start()
    {
        if (!IsOn) return;
        new Thread(() =>
        {
            while (true)
            {
                Thread.Sleep(10_000);
                if (!IsAlone) Write("");
            }
        }) { IsBackground = true, Name = "Lecks" }.Start();
    }

    /// <summary>Räumt auf und schreibt dann, was noch da ist.</summary>
    public static void Write(string when)
    {
        if (!IsOn) return;
        GC.Collect(GC.MaxGeneration, GCCollectionMode.Aggressive, blocking: true, compacting: true);
        GC.WaitForPendingFinalizers();
        GC.Collect(GC.MaxGeneration, GCCollectionMode.Aggressive, blocking: true, compacting: true);
        string alive;
        lock (Known)
        {
            Known.RemoveAll(entry => !entry.Thing.IsAlive);
            alive = string.Join(", ", Known.GroupBy(entry => entry.Name).OrderByDescending(group => group.Key.EndsWith("Page") || group.Key.StartsWith("Player")).ThenByDescending(group => group.Count()).Take(26).Select(group => $"{group.Key} {group.Count()}"));
        }
        using var process = Process.GetCurrentProcess();
        var line = $"{DateTime.Now:HH:mm:ss} {when} gesamt {process.PrivateMemorySize64 / 1048576} MB, .NET {GC.GetTotalMemory(false) / 1048576} MB, belegt {GC.GetGCMemoryInfo().TotalCommittedBytes / 1048576} MB, {ImageStore.Summary} | {alive}\n";
        try { File.AppendAllText(Path.Combine(Folders.Settings, "speicher.log"), line); }
        catch (IOException) { }
    }
}
