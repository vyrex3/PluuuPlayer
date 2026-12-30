using System.Runtime.CompilerServices;

namespace PluuuPlayer.Tests;

/// <summary>Die Tests lesen und schreiben nie im Ordner der installierten App.</summary>
internal static class OwnFolder
{
    [ModuleInitializer]
    internal static void Use() => Environment.SetEnvironmentVariable("PLUUU_DATEN", Directory.CreateTempSubdirectory("pluuu-tests").FullName);
}
