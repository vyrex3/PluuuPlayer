using System.Runtime.InteropServices;

namespace PluuuPlayer.Player;

/// <summary>
/// Fragt Windows, welche Dolby-Formate das Ausgabegerät unverändert annimmt. Nur so kommt Dolby Atmos mit seinen Höhenkanälen an:
/// Es steckt in Dolby Digital Plus oder TrueHD, und entpacken darf es nur der Receiver, die Soundbar oder der Fernseher.
/// </summary>
internal static unsafe partial class AudioOutput
{
    public sealed record Support(bool DolbyDigitalPlus, bool TrueHd)
    {
        public static readonly Support None = new(false, false);
        public bool Takes(string? codec) => codec switch { "eac3" => DolbyDigitalPlus, "truehd" => TrueHd, _ => false };
        /// <summary>Format, das für diese Tonspur unverändert hinausgeht. null: Die App entpackt sie selbst.</summary>
        public string? Atmos(Track? track) => track is { IsAtmos: true } && Takes(track.Codec) ? track.Codec : null;
    }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct Format
    {
        public ushort Tag, Channels;
        public uint SamplesPerSecond, BytesPerSecond;
        public ushort BlockAlign, BitsPerSample, Size, ValidBits;
        public uint ChannelMask;
        public Guid SubFormat;
        public uint EncodedSamplesPerSecond, EncodedChannels, AverageBytesPerSecond;
    }

    private static readonly Guid Enumerator = new("BCDE0395-E52F-467C-8E3D-C4579291692E"), EnumeratorId = new("A95664D2-9614-4F35-A746-DE8DB63617E6"),
        AudioClientId = new("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2");
    private static readonly Guid DolbyDigitalPlus = new("0000000A-0CEA-0010-8000-00AA00389B71"), DolbyMlp = new("0000000C-0CEA-0010-8000-00AA00389B71");

    [LibraryImport("ole32.dll")]
    private static partial int CoCreateInstance(in Guid type, nint outer, uint context, in Guid id, out nint instance);

    /// <summary>Der Ausgang kann sich jederzeit ändern, etwa wenn jemand Kopfhörer einsteckt. Deshalb vor jedem Titel neu fragen, das dauert nur Millisekunden.</summary>
    public static Task<Support> Ask() => Task.Run(() =>
    {
        nint enumerator = 0, device = 0, client = 0;
        try
        {
            if (CoCreateInstance(Enumerator, 0, 1, EnumeratorId, out enumerator) < 0) return Support.None;
            nint found;
            // GetDefaultAudioEndpoint(eRender, eMultimedia)
            if (((delegate* unmanaged<nint, int, int, nint*, int>)Method(enumerator, 4))(enumerator, 0, 1, &found) < 0) return Support.None;
            device = found;
            var id = AudioClientId;
            // IMMDevice.Activate(IAudioClient)
            if (((delegate* unmanaged<nint, Guid*, uint, nint, nint*, int>)Method(device, 3))(device, &id, 1, 0, &found) < 0) return Support.None;
            client = found;
            return new Support(Takes(client, DolbyDigitalPlus, 2), Takes(client, DolbyMlp, 8));
        }
        finally
        {
            foreach (var part in new[] { client, device, enumerator })
                if (part != 0) Marshal.Release(part);
        }
    });

    private static nint Method(nint instance, int index) => (*(nint**)instance)[index];

    /// <summary>Beide Formate reisen als Datenstrom mit 192 kHz, Dolby Digital Plus auf zwei Kanälen und TrueHD auf acht.</summary>
    private static bool Takes(nint client, Guid subFormat, ushort channels)
    {
        var format = new Format
        {
            Tag = 0xFFFE, Channels = channels, SamplesPerSecond = 192_000, BytesPerSecond = 192_000u * channels * 2, BlockAlign = (ushort)(channels * 2), BitsPerSample = 16, Size = 34, ValidBits = 16,
            ChannelMask = channels == 2 ? 0x3u : 0x63Fu, SubFormat = subFormat, EncodedSamplesPerSecond = 48_000, EncodedChannels = 8, AverageBytesPerSecond = 0,
        };
        // IAudioClient.IsFormatSupported im alleinigen Zugriff. 0 heißt: genau dieses Format geht.
        return ((delegate* unmanaged<nint, int, Format*, nint, int>)Method(client, 7))(client, 1, &format, 0) == 0;
    }
}
