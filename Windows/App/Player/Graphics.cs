using Microsoft.Win32;

namespace PluuuPlayer.Player;

/// <summary>Grafikkarten in diesem PC. NVIDIA und Intel haben eigene Verfahren zum Hochrechnen im Treiber.</summary>
internal static class Graphics
{
    public static IReadOnlyList<string> Names { get; } = Read();
    public static bool HasNvidia => Names.Any(name => name.Contains("NVIDIA", StringComparison.OrdinalIgnoreCase));
    public static bool HasIntel => Names.Any(name => name.Contains("Intel", StringComparison.OrdinalIgnoreCase));

    private static List<string> Read()
    {
        try
        {
            using var adapters = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}");
            return [.. (adapters?.GetSubKeyNames() ?? []).Where(name => int.TryParse(name, out _)).Select(name =>
            {
                using var adapter = adapters!.OpenSubKey(name);
                return adapter?.GetValue("DriverDesc") as string;
            }).OfType<string>().Distinct()];
        }
        // Manche Einträge darf nur der Administrator lesen. Dann bleibt es bei der normalen Hochskalierung.
        catch (Exception error) when (error is System.Security.SecurityException or UnauthorizedAccessException or IOException) { return []; }
    }
}
