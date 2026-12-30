using PluuuPlayer.JellyfinKit;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Die beste Tonspur in derselben Sprache. Dieselben Prüfungen gibt es für iPhone und Android.</summary>
public sealed class AudioTrackTests
{
    private static readonly AudioTrack[] Film =
    [
        new(1, "ger", "ac3", null, 6, true), new(2, "deu", "truehd", "Dolby TrueHD + Dolby Atmos", 8), new(3, "eng", "truehd", null, 8),
        new(4, "ger", "dts", "DTS-HD MA", 6), new(5, "ger", "truehd", null, 8, IsSpecial: true),
    ];

    [Theory]
    [InlineData(null, "", 2)]
    [InlineData(1, "", 2)]
    // Die beste läuft schon.
    [InlineData(2, "", null)]
    // Englisch hat nur eine Spur.
    [InlineData(null, "en", null)]
    // Vom Kommentar geht es zum Film.
    [InlineData(5, "", 2)]
    public void BestOfTheSameLanguage(int? current, string language, int? expected) => Assert.Equal(expected, AudioTrack.Better(current, language, Film));

    [Fact]
    public void PrefersHeightsAndMasterAudio() => Assert.Equal(
        3, AudioTrack.Better(null, "", [new(1, "de", "eac3", null, 6, true), new(2, "de", "dca", "DTS-HD MA", 6), new(3, "de", "dca", "DTS-HD MA + DTS:X", 8)]));

    [Fact]
    public void StaysWhenItIsNotSure()
    {
        // Ein verlustfreies Stereo ersetzt kein 5.1.
        Assert.Null(AudioTrack.Better(null, "", [new(1, "jpn", "ac3", null, 6, true), new(2, "jpn", "flac", null, 2)]));
        Assert.Equal(2, AudioTrack.Better(null, "", [new(1, "jpn", "aac", null, 2, true), new(2, "jpn", "flac", null, 2)]));
        // Ohne Angabe der Sprache bleibt es, wie es ist.
        Assert.Null(AudioTrack.Better(null, "", [new(1, null, "ac3", null, 6, true), new(2, null, "truehd", null, 6)]));
        Assert.Null(AudioTrack.Better(null, "", [new(1, "ger", "ac3", null, 6, true), new(2, null, "truehd", null, 6)]));
        Assert.Null(AudioTrack.Better(null, "", []));
    }
}
