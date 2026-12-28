using System.Globalization;
using System.Runtime.InteropServices;

namespace PluuuPlayer.Player;

/// <summary>
/// Dünne Hülle um libmpv (LGPL). Alle Aufrufe sind asynchron: Die Videofläche gehört zum Fenster der App, und
/// würde die Oberfläche auf den Player warten, während er auf das Fenster wartet, stünden beide still.
/// </summary>
public sealed partial class Mpv : IDisposable
{
    private const string Library = "libmpv-2";

    private enum Format { None = 0, String = 1, Flag = 3, Int64 = 4, Double = 5 }

    private enum EventId { None = 0, Shutdown = 1, LogMessage = 2, CommandReply = 5, StartFile = 6, EndFile = 7, FileLoaded = 8, Seek = 20, PlaybackRestart = 21, PropertyChange = 22 }

    [StructLayout(LayoutKind.Sequential)]
    private struct Event { public EventId Id; public int Error; public ulong UserData; public nint Data; }

    [StructLayout(LayoutKind.Sequential)]
    private struct PropertyData { public nint Name; public Format Format; public nint Data; }

    [StructLayout(LayoutKind.Sequential)]
    private struct EndFileData { public int Reason; public int Error; }

    [StructLayout(LayoutKind.Sequential)]
    private struct LogData { public nint Prefix; public nint Level; public nint Text; }

    [LibraryImport(Library)] private static partial nint mpv_create();
    [LibraryImport(Library)] private static partial int mpv_initialize(nint handle);
    [LibraryImport(Library)] private static partial void mpv_terminate_destroy(nint handle);
    [LibraryImport(Library)] private static partial void mpv_wakeup(nint handle);
    [LibraryImport(Library)] private static partial void mpv_free(nint data);
    [LibraryImport(Library)] private static partial nint mpv_wait_event(nint handle, double timeout);
    [LibraryImport(Library)] private static partial nint mpv_error_string(int error);
    [LibraryImport(Library, StringMarshalling = StringMarshalling.Utf8)] private static partial int mpv_set_option_string(nint handle, string name, string value);
    [LibraryImport(Library, StringMarshalling = StringMarshalling.Utf8)] private static partial int mpv_set_property_async(nint handle, ulong id, string name, Format format, in nint value);
    [LibraryImport(Library, StringMarshalling = StringMarshalling.Utf8)] private static partial nint mpv_get_property_string(nint handle, string name);
    [LibraryImport(Library, StringMarshalling = StringMarshalling.Utf8)] private static partial int mpv_observe_property(nint handle, ulong id, string name, Format format);
    [LibraryImport(Library, StringMarshalling = StringMarshalling.Utf8)] private static partial int mpv_request_log_messages(nint handle, string level);
    [LibraryImport(Library, StringMarshalling = StringMarshalling.Utf8)] private static partial int mpv_command_async(nint handle, ulong id, string?[] arguments);

    private readonly nint _handle;
    private readonly Thread _thread;
    private volatile bool _isClosing;
    private readonly TaskCompletionSource _ended = new(TaskCreationOptions.RunContinuationsAsynchronously);

    /// <summary>Fertig, sobald der Player sein Fenster geschlossen hat.</summary>
    public Task Ended => _ended.Task;

    /// <summary>Kommen auf dem Thread des Players an, nicht auf dem der Oberfläche.</summary>
    public event Action<string, object?>? PropertyChanged;
    public event Action? FileLoaded;
    public event Action? PlaybackRestarted;
    /// <summary>Text der Fehlermeldung, null am normalen Ende.</summary>
    public event Action<string?>? FileEnded;
    public event Action<string>? Logged;

    public Mpv(IEnumerable<(string Name, string Value)> options, string logLevel = "warn")
    {
        _handle = mpv_create();
        if (_handle == 0) throw new InvalidOperationException("Der Player lässt sich nicht starten.");
        mpv_request_log_messages(_handle, logLevel);
        foreach (var (name, value) in options)
            if (mpv_set_option_string(_handle, name, value) is < 0 and var error) Console.Error.WriteLine($"mpv-Option {name}={value}: {Text(mpv_error_string(error))}");
        if (mpv_initialize(_handle) is < 0 and var failure) throw new InvalidOperationException($"Der Player lässt sich nicht starten: {Text(mpv_error_string(failure))}");
        _thread = new Thread(Run) { IsBackground = true, Name = "mpv" };
        _thread.Start();
    }

    public void ObserveNumber(string name) => mpv_observe_property(_handle, 0, name, Format.Double);
    public void ObserveFlag(string name) => mpv_observe_property(_handle, 0, name, Format.Flag);
    public void ObserveText(string name) => mpv_observe_property(_handle, 0, name, Format.String);

    public void Command(params string[] arguments) => mpv_command_async(_handle, 0, [.. arguments, null]);

    private readonly System.Collections.Concurrent.ConcurrentDictionary<ulong, TaskCompletionSource<bool>> _replies = [];
    private long _lastReply;

    /// <summary>Wie <see cref="Command"/>, sagt aber Bescheid, wenn der Befehl fertig ist. true, wenn er geklappt hat.</summary>
    public Task<bool> Run(params string[] arguments)
    {
        var id = (ulong)Interlocked.Increment(ref _lastReply);
        var reply = _replies[id] = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        if (_isClosing || mpv_command_async(_handle, id, [.. arguments, null]) < 0) Answer(id, false);
        return reply.Task;
    }

    private void Answer(ulong id, bool isDone)
    {
        if (_replies.TryRemove(id, out var reply)) reply.TrySetResult(isDone);
    }

    public void Set(string name, string value)
    {
        var text = Marshal.StringToCoTaskMemUTF8(value);
        // libmpv kopiert den Wert, bevor der Aufruf zurückkehrt.
        mpv_set_property_async(_handle, 0, name, Format.String, text);
        Marshal.FreeCoTaskMem(text);
    }

    public void Set(string name, bool value) => Set(name, value ? "yes" : "no");
    public void Set(string name, double value) => Set(name, value.ToString("0.######", CultureInfo.InvariantCulture));

    /// <summary>Wartet auf den Player. Nie auf dem Thread der Oberfläche aufrufen.</summary>
    public string? Get(string name)
    {
        var text = mpv_get_property_string(_handle, name);
        if (text == 0) return null;
        var result = Text(text);
        mpv_free(text);
        return result;
    }

    private void Run()
    {
        while (!_isClosing)
        {
            var next = Marshal.PtrToStructure<Event>(mpv_wait_event(_handle, -1));
            switch (next.Id)
            {
                case EventId.Shutdown: _isClosing = true; break;
                case EventId.CommandReply: Answer(next.UserData, next.Error >= 0); break;
                case EventId.FileLoaded: FileLoaded?.Invoke(); break;
                case EventId.PlaybackRestart: PlaybackRestarted?.Invoke(); break;
                case EventId.EndFile:
                    var end = Marshal.PtrToStructure<EndFileData>(next.Data);
                    // 0: zu Ende, 2: gestoppt, 4: Fehler
                    if (end.Reason is 0 or 4) FileEnded?.Invoke(end.Reason == 4 ? Text(mpv_error_string(end.Error)) : null);
                    break;
                case EventId.PropertyChange:
                    var property = Marshal.PtrToStructure<PropertyData>(next.Data);
                    PropertyChanged?.Invoke(Text(property.Name)!, property.Format switch
                    {
                        Format.Double => Marshal.PtrToStructure<double>(property.Data),
                        Format.Flag => Marshal.ReadInt32(property.Data) != 0,
                        Format.String => Text(Marshal.ReadIntPtr(property.Data)),
                        _ => null,
                    });
                    break;
                case EventId.LogMessage:
                    var log = Marshal.PtrToStructure<LogData>(next.Data);
                    Logged?.Invoke($"[{Text(log.Prefix)}] {Text(log.Text)?.TrimEnd()}");
                    break;
            }
        }
        // Räumt auf dem eigenen Thread auf: Dabei schließt der Player sein Fenster und braucht dafür die Oberfläche.
        mpv_terminate_destroy(_handle);
        foreach (var id in _replies.Keys) Answer(id, false);
        _ended.SetResult();
    }

    private static string? Text(nint pointer) => Marshal.PtrToStringUTF8(pointer);

    public void Dispose()
    {
        if (_isClosing) return;
        _isClosing = true;
        mpv_wakeup(_handle);
    }
}
