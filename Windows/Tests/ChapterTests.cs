using PluuuPlayer.JellyfinKit;
using Xunit;

namespace PluuuPlayer.Tests;

/// <summary>Dieselben Prüfungen gibt es in Kotlin und Swift.</summary>
public class ChapterTests
{
    [Fact]
    public void TidiesChapters()
    {
        var found = Chapters.Tidy([(600, "Chapter 2", null), (0, "Der Anfang", "a"), (600.4, "Doppelt", null), (1200, "00:20:00.000", null), (1800, " Finale ", null), (3599.5, "Zu spät", null), (-1, "Zu früh", null)], 3600);
        Assert.Equal([new Chapter(0, "Der Anfang", "a"), new Chapter(600, "Kapitel 2"), new Chapter(1200, "Kapitel 3"), new Chapter(1800, "Finale")], found);
        Assert.Empty(Chapters.Tidy([(0, "Film", null)], 3600));
        Assert.Equal("Kapitel 1", Chapters.Tidy([(0, null, null), (10, "", null)], 0)[0].Title);
        Assert.Equal("7 Tage", Chapters.Tidy([(0, "7 Tage", null), (10, "2", null)], 0)[0].Title);
    }

    [Fact]
    public void SplitsWithoutChapters()
    {
        Assert.Empty(Chapters.Sections(500));
        Assert.Equal([0, 300, 600, 900, 1200], Chapters.Sections(1440).Select(chapter => chapter.Start));
        Assert.Equal((12, "Abschnitt 12", 6600), (Chapters.Sections(7200).Count, Chapters.Sections(7200)[^1].Title, Chapters.Sections(7200)[^1].Start));
    }

    [Fact]
    public void StepsLikeADisc()
    {
        List<Chapter> chapters = [new(10, "A"), new(100, "B"), new(200, "C")];
        Assert.Equal([-1, 0, 0, 1, 2], new[] { 0d, 10, 99, 100, 900 }.Select(position => Chapters.Current(chapters, position)));
        Assert.Equal([10d, 100d, 200d, null], new[] { 0d, 50, 150, 250 }.Select(position => Chapters.Step(chapters, position, 1)));
        // Kurz nach dem Anfang geht es ins vorige, später erst an den Anfang des laufenden.
        Assert.Equal([0d, 0d, 10d, 100d, 100d], new[] { 5d, 12, 102, 150, 203 }.Select(position => Chapters.Step(chapters, position, -1)));
        Assert.Null(Chapters.Step([], 5, 1));
    }

    [Fact]
    public void ReadsServerChapters()
    {
        var item = JellyfinJson.Decode<JellyfinItem>("""{"Id":"m1","Chapters":[{"StartPositionTicks":0,"Name":"Intro","ImageTag":"x"},{"StartPositionTicks":3000000000,"Name":"Kapitel 02"}]}""");
        var client = new JellyfinClient(new Uri("http://server"), new ClientInfo("a", "b", "c", "1"));
        var chapters = client.Chapters(item, 3600);
        Assert.Equal((0, "Intro", 300, "Kapitel 2"), (chapters[0].Start, chapters[0].Title, chapters[1].Start, chapters[1].Title));
        Assert.StartsWith("http://server/Items/m1/Images/Chapter/0?tag=x", chapters[0].Image);
        Assert.Null(chapters[1].Image);
    }
}
