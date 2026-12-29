using System.Globalization;
using System.IO.Pipes;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Styling;
using Avalonia.Themes.Fluent;
using Avalonia.Threading;
using Microsoft.Win32;
using PluuuPlayer.Core;
using PluuuPlayer.Design;
using PluuuPlayer.Trackers;
using PluuuPlayer.Views;
using Velopack;

namespace PluuuPlayer;

internal static class Program
{
    [STAThread]
    public static void Main(string[] arguments)
    {
        Mark("Main");
        VelopackApp.Build().OnBeforeUninstallFastCallback(_ => Links.Unregister()).Run();
        // Läuft die App schon, übernimmt sie das Fenster und die Antwort von AniList.
        if (Links.HandOver(arguments)) return;
        Links.Register();
        // Alle Texte sind deutsch, also auch Zahlen und Tage, egal wie Windows eingestellt ist.
        CultureInfo.DefaultThreadCurrentCulture = CultureInfo.CurrentCulture = CultureInfo.GetCultureInfo("de-DE");
        Mark("Vorbereitet");
        BuildAvaloniaApp().StartWithClassicDesktopLifetime(arguments);
    }

    /// <summary>Hält bei Prüfungen fest, wie lange der Start bis hierher gedauert hat. Steht in „haenger.log“.</summary>
    internal static void Mark(string step)
    {
        if (!Folders.IsTest) return;
        try { File.AppendAllText(Path.Combine(Folders.Settings, "haenger.log"), $"schritt {step} {(DateTime.Now - System.Diagnostics.Process.GetCurrentProcess().StartTime).TotalMilliseconds:0}\n"); }
        catch (IOException) { }
    }

    public static AppBuilder BuildAvaloniaApp() => AppBuilder.Configure<App>().UsePlatformDetect()
        .With(new Win32PlatformOptions { CompositionMode = [Win32CompositionMode.WinUIComposition, Win32CompositionMode.DirectComposition, Win32CompositionMode.RedirectionSurface] })
        .LogToTrace();
}

internal sealed class App : Application
{
    public override void Initialize()
    {
        Program.Mark("Avalonia");
        Styles.Add(new FluentTheme());
        Styles.Add(new Avalonia.Markup.Xaml.Styling.StyleInclude(new Uri("avares://PluuuPlayer")) { Source = new Uri("avares://Avalonia.Controls.ColorPicker/Themes/Fluent/Fluent.xaml") });
        // Ein einzelner Fehler soll nicht die ganze App beenden. Er landet in einer Datei, damit man ihn nachsehen kann.
        Dispatcher.UIThread.UnhandledException += (_, e) =>
        {
            e.Handled = true;
            try { File.AppendAllText(Path.Combine(Folders.Settings, "fehler.log"), $"{DateTime.Now:s} {AppInfo.Version} {e.Exception}\n\n"); }
            catch (IOException) { }
        };
        if (Folders.IsTest)
        {
            LogReaderErrors();
            LogStalls();
            LogKeys();
            Leaks.Start();
        }
        Program.Mark("Stile");
        ApplyDesign();
        AppModel.Shared.DesignChanged += ApplyDesign;
        Program.Mark("Daten");
    }

    /// <summary>
    /// Scheitert ein Vorleseprogramm an einem Element, verschluckt Avalonia den Grund. Bei Prüfungen steht er in „vorlesen.log".
    /// </summary>
    private static void LogReaderErrors() => AppDomain.CurrentDomain.FirstChanceException += (_, e) =>
    {
        var trace = new System.Diagnostics.StackTrace(1).ToString();
        if (!trace.Contains("Automation")) return;
        try { File.AppendAllText(Path.Combine(Folders.Settings, "vorlesen.log"), $"{e.Exception.GetType().Name}: {e.Exception.Message}\n{trace}\n\n"); }
        catch (IOException) { }
    };

    /// <summary>
    /// Misst bei Prüfungen, wie lange die Oberfläche auf Eingaben warten lässt, und wie lange der Start dauert. Steht in „haenger.log“ als „Uhrzeit Millisekunden“.
    /// </summary>
    private static void LogStalls()
    {
        var file = Path.Combine(Folders.Settings, "haenger.log");
        void Write(string text) { try { File.AppendAllText(file, text + "\n"); } catch (IOException) { } }
        new Thread(() =>
        {
            using var answer = new AutoResetEvent(false);
            for (var isFirst = true; ; isFirst = false)
            {
                var clock = System.Diagnostics.Stopwatch.StartNew();
                Dispatcher.UIThread.Post(() => answer.Set(), DispatcherPriority.Input);
                answer.WaitOne();
                if (isFirst) Write($"start {(DateTime.Now - System.Diagnostics.Process.GetCurrentProcess().StartTime).TotalMilliseconds:0}");
                else if (clock.ElapsedMilliseconds >= 60) Write($"{DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()} {clock.ElapsedMilliseconds}");
                Thread.Sleep(15);
            }
        }) { IsBackground = true, Name = "Haenger" }.Start();
    }

    /// <summary>Schreibt bei Prüfungen in „tasten.log“, wo jede Taste ankommt. Steht dort etwas, das nicht mehr zum Fenster gehört, geht die Taste verloren.</summary>
    private static void LogKeys() => Avalonia.Input.InputElement.KeyDownEvent.AddClassHandler<Avalonia.Input.InputElement>((sender, e) =>
    {
        if (!ReferenceEquals(sender, e.Source)) return;
        List<string> way = [];
        for (var item = sender as Visual; item is not null; item = Avalonia.VisualTree.VisualExtensions.GetVisualParent(item)) way.Add(item.GetType().Name + (item.IsVisible ? "" : "(versteckt)"));
        try { File.AppendAllText(Path.Combine(Folders.Settings, "tasten.log"), $"{e.Key} an {string.Join(" < ", way.Count > 9 ? [.. way.Take(5), "…", .. way.TakeLast(3)] : way)}\n"); }
        catch (IOException) { }
    }, Avalonia.Interactivity.RoutingStrategies.Tunnel, handledEventsToo: true);

    private void ApplyDesign()
    {
        var theme = AppModel.Shared.Theme;
        RequestedThemeVariant = theme.Colors.Surface.IsDark ? ThemeVariant.Dark : ThemeVariant.Light;
        ControlColors.Apply(Resources, theme);
    }

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            var window = new MainWindow();
            Program.Mark("Fenster");
            window.Opened += (_, _) => Program.Mark("Offen");
            desktop.MainWindow = window;
            Links.Listen(() => window.BringToFront());
            ImageStore.Trim();
        }
        base.OnFrameworkInitializationCompleted();
    }
}

/// <summary>
/// Sorgt dafür, dass die App nur einmal läuft, und nimmt Adressen wie pluuuplayer://anilist entgegen.
/// Über sie kehrt die Anmeldung bei AniList und MyAnimeList aus dem Browser zurück.
/// </summary>
internal static class Links
{
    private const string Key = @"Software\Classes\" + TrackerServices.CallbackScheme;
    // Mit eigenem Datenordner (für Tests) darf eine zweite App laufen.
    private static readonly string Name = $"PluuuPlayer-{Environment.UserName}{(Environment.GetEnvironmentVariable("PLUUU_DATEN") is null ? "" : "-Test")}";
    private static Mutex? _single;

    public static event Action<string>? Opened;

    /// <returns>true, wenn schon eine App läuft und alles übernommen hat.</returns>
    public static bool HandOver(string[] arguments)
    {
        _single = new Mutex(true, Name, out var isFirst);
        if (isFirst) return false;
        try
        {
            using var pipe = new NamedPipeClientStream(".", Name, PipeDirection.Out, PipeOptions.CurrentUserOnly);
            pipe.Connect(3000);
            using var writer = new StreamWriter(pipe);
            writer.WriteLine(arguments.FirstOrDefault(argument => argument.StartsWith(TrackerServices.CallbackScheme + "://", StringComparison.OrdinalIgnoreCase)) ?? "");
        }
        catch (Exception error) when (error is IOException or TimeoutException or UnauthorizedAccessException) { }
        return true;
    }

    public static async void Listen(Action activated)
    {
        while (true)
        {
            try
            {
                await using var pipe = new NamedPipeServerStream(Name, PipeDirection.In, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                await pipe.WaitForConnectionAsync();
                using var reader = new StreamReader(pipe);
                var link = await reader.ReadLineAsync();
                activated();
                if (!string.IsNullOrEmpty(link)) Opened?.Invoke(link);
            }
            catch (IOException) { await Task.Delay(500); }
        }
    }

    public static void Register()
    {
        try
        {
            using var key = Registry.CurrentUser.CreateSubKey(Key);
            key.SetValue("", "URL:Pluuu Player");
            key.SetValue("URL Protocol", "");
            using var command = key.CreateSubKey(@"shell\open\command");
            command.SetValue("", $"\"{Environment.ProcessPath}\" \"%1\"");
        }
        catch (Exception error) when (error is UnauthorizedAccessException or IOException or System.Security.SecurityException) { }
    }

    public static void Unregister() => Registry.CurrentUser.DeleteSubKeyTree(Key, throwOnMissingSubKey: false);
}
