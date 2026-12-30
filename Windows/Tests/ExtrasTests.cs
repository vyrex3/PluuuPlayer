using PluuuPlayer.JellyfinKit;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Vorschaubilder, Mischung, Rückfrage und Einschlaf-Timer. Dieselben Prüfungen gibt es in Kotlin und Swift.</summary>
public class ExtrasTests
{
    private static readonly TrickplayInfo Info = new(320, 180, 10, 10, 250, 10_000);

    [Fact]
    public void FindsThePreviewInTheSheets()
    {
        Assert.Equal((0, 0, 0), Info.At(0));
        Assert.Equal((0, 0, 0), Info.At(9.9));
        Assert.Equal((0, 1, 0), Info.At(10));
        Assert.Equal((0, 9, 9), Info.At(999));
        Assert.Equal((1, 0, 0), Info.At(1000));
        // Hinter dem letzten Bild bleibt es beim letzten.
        Assert.Equal((2, 9, 4), Info.At(99_999));
        Assert.Null(Info.At(-1));
        Assert.Null(Info.At(double.NaN));
        Assert.Null((Info with { Interval = 0 }).At(5));
        Assert.Null((Info with { ThumbnailCount = 0 }).At(5));
    }

    [Fact]
    public void TakesTheRightSize()
    {
        Dictionary<string, TrickplayInfo> sizes = new() { ["160"] = Info with { Width = 160 }, ["320"] = Info, ["1280"] = Info with { Width = 1280 } };
        Dictionary<string, Dictionary<string, TrickplayInfo>> all = new() { ["ab-cd"] = sizes, ["ef"] = new() { ["240"] = Info with { Width = 240 } } };
        Assert.Equal(320, TrickplayInfo.Best(all, "ABCD")?.Width);
        Assert.Equal(240, TrickplayInfo.Best(all, "ef")?.Width);
        Assert.Null(TrickplayInfo.Best(all, "andere"));
        Assert.Equal(320, TrickplayInfo.Best(new() { ["ab"] = sizes }, "andere")?.Width);
        Assert.Null(TrickplayInfo.Best(null, "ab"));
        Assert.Null(TrickplayInfo.Best([], "ab"));
    }

    [Fact]
    public void MixesUntilTheEnd()
    {
        var mix = new Mix([.. new[] { "a", "b", "c" }.Select(id => new JellyfinItem { Id = id })]);
        Assert.Equal("b", mix.After("a")?.Id);
        Assert.Null(mix.After("c"));
        Assert.Null(mix.After("fremd"));
        Assert.True(mix.Contains("c"));
        Assert.False(mix.Contains(null));
    }

    [Fact]
    public void AsksOnlyWhenNobodyMoves()
    {
        var there = new StillThere(3);
        Assert.Equal([false, false, true, true], Enumerable.Range(0, 4).Select(_ => there.AsksBeforeNext()));
        there.Seen();
        Assert.False(there.AsksBeforeNext());
        var never = new StillThere(0);
        Assert.All(Enumerable.Range(0, 20), _ => Assert.False(never.AsksBeforeNext()));
    }

    [Fact]
    public void SleepsInTime()
    {
        var now = DateTimeOffset.UnixEpoch;
        var timer = SleepTimer.In(30, now);
        Assert.Equal("Noch 30 Min.", timer.Title(now));
        Assert.Equal("Noch 1 Min.", timer.Title(now.AddMinutes(29.8)));
        Assert.False(timer.IsOver(now.AddMinutes(29.9)));
        Assert.True(timer.IsOver(now.AddMinutes(30)));
        Assert.False(new SleepTimer(null).IsOver(DateTimeOffset.MaxValue));
        Assert.Equal("Am Ende des Titels", new SleepTimer(null).Title(now));
    }
}
