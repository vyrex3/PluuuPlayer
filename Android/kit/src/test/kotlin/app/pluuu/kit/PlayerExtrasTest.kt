package app.pluuu.kit

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Intro überspringen, Ton umrechnen, Formatangaben. Dieselben Prüfungen gibt es in C# und Swift. */
class PlayerExtrasTest {
    @Test
    fun readsSkipParts() {
        fun read(text: String) = SkipParts.read(Json.parseToJsonElement(text))
        assertEquals(
            listOf(SkipPart(SkipKind.Intro, 60.0, 150.0), SkipPart(SkipKind.Outro, 1300.0, 1400.0)),
            read("""{"Items":[{"Type":"Outro","StartTicks":13000000000,"EndTicks":14000000000},{"Type":"Intro","StartTicks":600000000,"EndTicks":1500000000},{"Type":"Unknown","StartTicks":0,"EndTicks":900000000},{"Type":"Recap","StartTicks":0,"EndTicks":10000000},{"Type":"Intro"}]}"""),
        )
        assertEquals(listOf(SkipPart(SkipKind.Intro, 12.5, 100.0), SkipPart(SkipKind.Outro, 1200.0, 1290.0)), read("""{"Introduction":{"Start":12.5,"End":100},"Credits":{"IntroStart":1200,"IntroEnd":1290}}"""))
        assertTrue(read("[]").isEmpty() && read("{}").isEmpty() && read("""{"Items":[1,null]}""").isEmpty())
    }

    @Test
    fun findsPartsInChapterNames() {
        fun parts(vararg chapters: Pair<Double, String>) = SkipParts.fromChapters(chapters.map { Chapter(it.first, it.second) }, 1440.0).map { Triple(it.kind, it.start, it.end) }
        assertEquals(
            listOf(Triple(SkipKind.Recap, 0.0, 30.0), Triple(SkipKind.Intro, 90.0, 180.0), Triple(SkipKind.Outro, 1300.0, 1390.0), Triple(SkipKind.Preview, 1390.0, 1440.0)),
            parts(0.0 to "Rückblick", 30.0 to "Teil A", 90.0 to "Opening", 180.0 to "Teil B", 1300.0 to "Ending", 1390.0 to "Vorschau"),
        )
        assertEquals(listOf(SkipKind.Intro, SkipKind.Outro), parts(0.0 to "OP", 90.0 to "Kapitel 2", 1350.0 to "Abspann").map { it.first })
        // „Edda“ oder „Operation“ sind Namen, kein Abspann und kein Intro.
        assertTrue(parts(0.0 to "Edda", 300.0 to "Operation Nordlicht", 600.0 to "Das Ende der Reise").isEmpty())
    }

    @Test
    fun offersThePartThatIsPlaying() {
        val parts = listOf(SkipPart(SkipKind.Intro, 60.0, 150.0))
        assertNull(SkipParts.current(parts, 59.0))
        assertEquals(SkipKind.Intro, SkipParts.current(parts, 60.0)?.kind)
        assertNull(SkipParts.current(parts, 148.5))
    }

    @Test
    fun choosesChannels() {
        fun channels(layout: AudioLayout, source: Int, available: Int = 8, upmixes: Boolean = false) = AudioShape(layout, upmixes).channels(source, available)
        assertEquals(listOf(8, 6, 2, 1), listOf(8, 6, 2, 1).map { channels(AudioLayout.Automatic, it) })
        assertEquals(listOf(2, 2, 2), listOf(8, 6, 2).map { channels(AudioLayout.Stereo, it) })
        assertEquals(listOf(6, 6, 2), listOf(8, 6, 2).map { channels(AudioLayout.Surround51, it) })
        assertEquals(8, channels(AudioLayout.Surround71, 8))
        // Ein Fernseher mit zwei Lautsprechern bekommt nie mehr.
        assertEquals(listOf(2, 2), listOf(channels(AudioLayout.Automatic, 8, 2), channels(AudioLayout.Surround71, 2, 2, true)))
        assertEquals(listOf(8, 6, 6), listOf(channels(AudioLayout.Automatic, 2, 8, true), channels(AudioLayout.Surround51, 2, 8, true), channels(AudioLayout.Automatic, 2, 6, true)))
        assertEquals(1, channels(AudioLayout.Automatic, 1, 8, true))
    }

    /** Lautstärke je Ausgang, wenn auf den Eingängen Töne liegen. */
    private fun levels(inputs: Int, outputs: Int, shape: AudioShape = AudioShape(), volume: Double = 0.25, frames: Int = 48_000, sound: (Int, Int) -> Double): List<Double> {
        val mixer = ChannelMixer(inputs, outputs, 48_000, shape)
        val sums = DoubleArray(outputs)
        for (frame in 0 until frames) mixer.frame({ (sound(it, frame) * volume * 32767).toInt().toShort() }) { channel, value -> if (frame >= frames / 2) sums[channel] += abs(value / 32767.0) }
        // Mittlerer Betrag eines Sinus ist 2/π seiner Höhe.
        return sums.map { it / (frames - frames / 2) * PI / 2 / volume }
    }

    private fun tone(frame: Int, hertz: Double) = sin(2 * PI * hertz * frame / 48_000)

    @Test
    fun mixesDown() {
        for (channel in 0 until 8) {
            val stereo = levels(8, 2) { input, frame -> if (input == channel) tone(frame, 440.0) else 0.0 }
            val expected = when (channel) {
                0 -> listOf(0.75, 0.0)
                1 -> listOf(0.0, 0.75)
                2 -> listOf(0.53, 0.53)
                3 -> listOf(0.0, 0.0)
                else -> if (channel % 2 == 0) listOf(0.53, 0.0) else listOf(0.0, 0.53)
            }
            for (side in 0..1) assertEquals("Kanal $channel, Seite $side", expected[side], stereo[side], 0.02)
        }
        val surround = levels(8, 6) { input, frame -> if (input == 6) tone(frame, 440.0) else 0.0 }
        assertEquals(1.0, surround[4], 0.02)
        assertTrue(surround.filterIndexed { index, _ -> index != 4 }.all { it < 0.01 })
    }

    @Test
    fun spreadsStereo() {
        // Stimmen sind links und rechts gleich. Sie gehören nach vorn, nicht nach hinten.
        val voice = levels(2, 6) { _, frame -> tone(frame, 440.0) }
        assertTrue("$voice", voice[2] > 0.7 && voice[4] < 0.01 && voice[5] < 0.01)
        val wide = levels(2, 8) { input, frame -> tone(frame, 440.0) * if (input == 0) 1 else -1 }
        assertTrue("$wide", wide[2] < 0.01 && wide.drop(4).all { it > 1.0 })
        // Der Tieftöner bekommt nur Tiefes.
        val (deep, high) = listOf(50.0, 2000.0).map { hertz -> levels(2, 6) { _, frame -> tone(frame, hertz) }[3] }
        assertTrue("$deep $high", deep > 0.5 && high < 0.06)
    }

    @Test
    fun liftsVoicesAndTamesLoudScenes() {
        val louder = levels(6, 6, AudioShape(dialogDecibels = 6)) { input, frame -> if (input == 2 || input == 0) tone(frame, 440.0) else 0.0 }
        assertEquals(1.0, louder[0], 0.02)
        assertEquals(2.0, louder[2], 0.03)
        val night = AudioShape(isNight = true)
        val (quiet, loud) = listOf(0.01, 0.9).map { volume -> levels(2, 2, night, volume) { _, frame -> tone(frame, 440.0) }[0] }
        assertTrue("$quiet $loud", quiet > 2.8 && loud < 0.4)
        // Alles zugleich laut: Es darf nicht übersteuern.
        val mixer = ChannelMixer(6, 2, 48_000, AudioShape(dialogDecibels = 9))
        var most = 0
        for (frame in 0 until 9600) mixer.frame({ (tone(frame, 200.0) * 32767).toInt().toShort() }) { _, value -> most = maxOf(most, abs(value.toInt())) }
        assertTrue("$most", most in 30_000..32_000)
        assertFalse(ChannelMixer(6, 6, 48_000, AudioShape()).isNeeded)
    }

    @Test
    fun namesTheRelease() {
        fun release(name: String, path: String? = null, container: String? = null) = VersionInfo(JellyfinMediaSource(name = name, path = path, container = container)).release
        assertEquals("Blu-ray Remux", release("Film 2160p UHD BluRay REMUX HDR HEVC TrueHD 7.1 Atmos"))
        assertEquals("Blu-ray Remux", release("2160p", "/filme/Film (2020)/Film.2020.BDRemux.mkv"))
        assertEquals(listOf("Blu-ray", "Blu-ray", "WEB-DL", "WEB-DL", "WEBRip", "HDTV", "DVD", null), listOf("Film.1080p.BluRay.x264", "BDRip", "Film WEB-DL 1080p", "Film.2160p.WEB.H265", "WEBRip", "HDTV 720p", "DVDRip", "Spiderweb und Webster").map { release(it) })
        assertEquals("Blu-ray", release("Original", "D:\\Filme\\00800.m2ts"))
        assertEquals("Blu-ray", release("Original", container = "m2ts"))
    }

    @Test
    fun saysEverythingInOneLine() {
        val source = JellyfinJson.decodeFromString<JellyfinMediaSource>(
            """{"Name":"Film BluRay REMUX","Bitrate":62400000,"MediaStreams":[{"Type":"Video","Width":3840,"Height":1600,"VideoRangeType":"DOVIWithHDR10"},{"Index":1,"Type":"Audio","Codec":"truehd","Profile":"Dolby TrueHD + Dolby Atmos","Channels":8,"IsDefault":true},{"Index":2,"Type":"Audio","Codec":"ac3","Channels":6}]}""",
        )
        assertEquals(listOf("4K", "Dolby Vision", "Blu-ray Remux", "TrueHD Atmos 7.1", "Lossless", "62 MBit/s"), MediaBadges.line(source))
        assertEquals("Dolby Digital 5.1", MediaBadges.line(source, 2)[3])
        assertEquals(listOf("4,8 MBit/s", "10 MBit/s", null, null), listOf(4_800_000.0, 9_990_000.0, 0.0, null).map(MediaBadges::megabits))
        assertEquals(8_000_000.0, JellyfinMediaSource(size = 1_000_000_000, runTimeTicks = 10_000_000_000).totalBitrate!!, 1.0)
    }

    @Test
    fun understandsOrdersFromTheRemote() {
        assertEquals(PluuuOrder.Layout(AudioLayout.Surround51), PluuuOrder.read("ton=Surround51"))
        assertNull(PluuuOrder.read("Hallo"))
        assertTrue(RemoteDevice(client = "Pluuu Player").isPluuu && !RemoteDevice(client = "Jellyfin Web").isPluuu)
    }
}
