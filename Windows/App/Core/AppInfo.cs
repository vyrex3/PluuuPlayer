using System.Reflection;

namespace PluuuPlayer.Core;

public static class AppInfo
{
    public static string Version { get; } = typeof(AppInfo).Assembly.GetName().Version?.ToString(3) ?? "0";

    /// <summary>Mit <c>PLUUU_PROTOKOLL=1</c> schreibt der Player seine Meldungen auf die Konsole.</summary>
    public static bool IsVerbose { get; } = Environment.GetEnvironmentVariable("PLUUU_PROTOKOLL") == "1";

    /// <summary>Öffentliche Kennung, unter der Pluuu Player bei einem Tracker registriert ist. Steht in der Projektdatei.</summary>
    public static string? ClientId(string service) => typeof(AppInfo).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>()
        .FirstOrDefault(entry => entry.Key == "Tracker." + service)?.Value is { Length: > 0 } id ? id : null;
}
