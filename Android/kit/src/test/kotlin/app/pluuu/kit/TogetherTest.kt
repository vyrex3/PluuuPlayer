package app.pluuu.kit

import java.time.Duration
import java.time.Instant
import kotlin.random.Random
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Watch Party, Fernsteuerung und Aufnahmen. Dieselben Prüfungen gibt es in C# und Swift. */
class TogetherTest {
    private val noon = Instant.parse("2026-12-29T12:00:00Z")
    private fun json(text: String) = Json.parseToJsonElement(text)

    @Test
    fun codesAreEasyToRead() {
        val code = PartyCode.new(Random(7))
        assertEquals(PartyCode.LENGTH, code.length)
        assertTrue(code.none { it in "01IO" })
        assertEquals("AB3QL", PartyCode.clean(" ab3-o1 "))
        val groups = listOf(PartyGroup("a", "Filmabend"), PartyGroup("b", "Pluuu K7M2P", "Idle", listOf("Nela")), PartyGroup("c", "Pluuu zu lang"))
        assertEquals("b", PartyCode.find(groups, "k7m 2p")?.groupId)
        assertNull(PartyCode.find(groups, "Filmabend"))
        assertNull(PartyCode.of(groups[0]))
        assertEquals("K7M2P", PartyCode.of(groups[1]))
    }

    @Test
    fun clockTrustsTheShortestWay() {
        val clock = PartyClock()
        assertEquals(noon, clock.toLocal(noon))
        fun at(milliseconds: Long) = noon.plusMillis(milliseconds)
        // Der Server geht genau zehn Sekunden vor. Die zweite Messung hing auf dem Rückweg fest.
        clock.add(at(0), at(10_020), at(10_021), at(41))
        clock.add(at(100), at(10_120), at(10_121), at(941))
        assertEquals(Duration.ofSeconds(10), clock.offset)
        assertEquals(Duration.ofMillis(20), clock.ping)
        assertEquals(noon, clock.toLocal(noon.plusSeconds(10)))
        assertEquals(noon.plusSeconds(10), clock.toServer(noon))
        repeat(8) { clock.add(at(0), at(5050), at(5050), at(100)) }
        assertEquals(Duration.ofSeconds(5), clock.offset)
    }

    @Test
    fun staysTogether() {
        assertEquals(PartyStep.Stay, PartyStep.next(100.0, 100.1, isPaced = false))
        assertEquals(1.06, (PartyStep.next(100.0, 100.3, isPaced = false) as PartyStep.Pace).speed, 0.001)
        assertEquals(0.92, (PartyStep.next(101.0, 100.0, isPaced = false) as PartyStep.Pace).speed, 0.001)
        // Läuft er schon schneller, gleicht er es ganz aus.
        assertTrue(PartyStep.next(100.0, 100.1, isPaced = true) is PartyStep.Pace)
        assertEquals(PartyStep.Stay, PartyStep.next(100.0, 100.03, isPaced = true))
        assertEquals(PartyStep.Jump(103.0), PartyStep.next(100.0, 103.0, isPaced = false))
    }

    @Test
    fun readsCommands() {
        val command = PartyCommand.read(
            json("""{"GroupId":"1","PlaylistItemId":"AB-12","When":"2026-12-29T12:00:01.5000000Z","PositionTicks":620000000,"Command":"Unpause","EmittedAt":"2026-12-29T12:00:00.0000000Z"}"""),
        )
        assertEquals(PartyCommand(PartyAction.Unpause, "ab12", noon.plusMillis(1500), 62.0, noon), command)
        assertNull(PartyCommand.read(json("""{"Command":"Tanzen","When":"2026-12-29T12:00:01Z"}""")))
        assertNull(PartyCommand.read(null))
    }

    @Test
    fun readsNews() {
        fun read(text: String) = PartyNews.read(json(text))
        val joined = read("""{"GroupId":"A-1","Type":"GroupJoined","Data":{"GroupId":"A-1","GroupName":"Pluuu K7M2P","State":"Idle","Participants":["Nela","Theo"],"LastUpdatedAt":"x"}}""") as PartyNews.Joined
        assertEquals(Triple("a1", "K7M2P", 2), Triple(joined.group.groupId, PartyCode.of(joined.group), joined.group.participants!!.size))
        assertEquals(PartyNews.UserJoined("Theo"), read("""{"GroupId":"a","Type":"UserJoined","Data":"Theo"}"""))
        assertEquals(PartyNews.StateChanged("Waiting", "Buffer"), read("""{"Type":"StateUpdate","Data":{"State":"Waiting","Reason":"Buffer"}}"""))
        assertTrue((read("""{"Type":"GroupDoesNotExist","Data":""}""") as PartyNews.Gone).endsParty)
        assertFalse((read("""{"Type":"LibraryAccessDenied","Data":""}""") as PartyNews.Gone).endsParty)
        assertEquals(PartyNews.Left, read("""{"Type":"NotInGroup","Data":""}"""))
        assertNull(read("""{"Type":"Unbekannt"}"""))
        val queue = (read(
            """{"Type":"PlayQueue","Data":{"Reason":"NewPlaylist","LastUpdate":"2026-12-29T12:00:00Z","Playlist":[{"ItemId":"E-1","PlaylistItemId":"P1"},{"ItemId":"e2","PlaylistItemId":"p2"}],
            "PlayingItemIndex":1,"StartPositionTicks":50000000,"IsPlaying":true}}""",
        ) as PartyNews.QueueChanged).queue
        assertEquals(Triple(PartyQueue.Entry("e2", "p2"), 5.0, true), Triple(queue.current, queue.startSeconds, queue.isPlaying))
        assertNull(queue.copy(index = -1).current)
    }

    @Test
    fun readsOrders() {
        assertEquals(RemoteOrder.Play(listOf("m1", "m2"), 30.0, null, 0), RemoteOrder.read("Play", json("""{"ItemIds":["m1","m2"],"StartPositionTicks":300000000,"PlayCommand":"PlayNow"}""")))
        assertEquals(RemoteOrder.Playstate("Seek", 12.0), RemoteOrder.read("Playstate", json("""{"Command":"Seek","SeekPositionTicks":120000000}""")))
        assertEquals(RemoteOrder.Playstate("PlayPause", null), RemoteOrder.read("Playstate", json("""{"Command":"PlayPause"}""")))
        assertEquals(RemoteOrder.General("SetVolume", mapOf("volume" to "40")), RemoteOrder.read("GeneralCommand", json("""{"Name":"SetVolume","Arguments":{"Volume":"40"}}""")))
        assertEquals(RemoteOrder.General("MoveUp", emptyMap()), RemoteOrder.read("GeneralCommand", json("""{"Name":"MoveUp"}""")))
        assertNull(RemoteOrder.read("Play", json("""{"ItemIds":[]}""")))
        assertNull(RemoteOrder.read("LibraryChanged", json("{}")))
    }

    @Test
    fun readsDevices() {
        val device = JellyfinJson.decodeFromString<RemoteDevice>(
            """{"Id":"s1","DeviceId":"d","DeviceName":"Wohnzimmer","Client":"Pluuu Player","SupportsRemoteControl":true,"SupportedCommands":["SetVolume"],
            "NowPlayingItem":{"Id":"m1","Name":"Salzwind","Type":"Movie"},"PlayState":{"PositionTicks":900000000,"IsPaused":true,"VolumeLevel":40,"CanSeek":true,"MediaSourceId":"q2"}}""",
        )
        assertEquals(listOf("Wohnzimmer", 90.0, true, "Salzwind"), listOf(device.name, device.seconds, device.isPaused, device.nowPlayingItem!!.title))
        assertTrue(device.can("SetVolume"))
        assertFalse(device.can("MoveUp"))
        assertEquals("q2", device.playState?.mediaSourceId)
        // Nach einem Neustart hat dasselbe Gerät eine andere Sitzung. Ohne Kennung zählt nur die Sitzung.
        assertTrue(device.isSame(RemoteDevice(id = "s2", deviceId = "d")))
        assertFalse(device.isSame(RemoteDevice(id = "s2")))
        assertFalse(RemoteDevice(id = "s2").isSame(RemoteDevice(id = "s3")))
    }

    /** Punkt 02 aus dem Fehlerbericht: Zwei Geräte ohne Kennung sind nicht dasselbe. */
    @Test
    fun aDeviceWithoutIdNeverSwitches() {
        val target = RemoteDevice(id = "alt")
        assertNull(target.findIn(listOf(RemoteDevice(id = "fremd"))))
        assertNull(target.copy(deviceId = "").findIn(listOf(RemoteDevice(id = "fremd", deviceId = ""))))
        assertEquals("alt", target.findIn(listOf(RemoteDevice(id = "fremd"), target))?.id)
        val screen = target.copy(deviceId = "tv")
        assertEquals("neu", screen.findIn(listOf(RemoteDevice(id = "neu", deviceId = "tv")))?.id)
        // Zwei Sitzungen desselben Geräts: Welche gemeint ist, weiß niemand.
        assertNull(screen.findIn(listOf(RemoteDevice(id = "n1", deviceId = "tv"), RemoteDevice(id = "n2", deviceId = "tv"))))
    }

    /** Punkt 21: Jede Taste zeigt sich nur, wenn das Gerät genau ihren Befehl kennt. */
    @Test
    fun zapsOnlyWithTheMatchingCommand() {
        fun commands(vararg known: String) = RemoteDevice(supportedCommands = known.toList()).let { it.zap(-1) to it.zap(1) }
        assertEquals(null to null, commands())
        assertEquals(null to "ChannelUp", commands("ChannelUp"))
        assertEquals("ChannelDown" to null, commands("ChannelDown"))
        assertEquals("ChannelDown" to "ChannelUp", commands("ChannelUp", "ChannelDown"))
    }

    /** Punkt 04 */
    @Test
    fun refusesAnAmbiguousOrder() {
        assertNull(RemoteOrder.read("GeneralCommand", json("""{"Name":"SetVolume","Arguments":{"Volume":"30","volume":"35"}}""")))
        assertEquals(RemoteOrder.General("SetVolume", mapOf("volume" to "30")), RemoteOrder.read("GeneralCommand", json("""{"Name":"SetVolume","Arguments":{"Volume":"30"}}""")))
    }

    @Test
    fun readsSocketMessages() {
        assertEquals("ForceKeepAlive", ServerSocket.read("""{"MessageType":"ForceKeepAlive","Data":60}""")?.first)
        assertNull(ServerSocket.read("[1]"))
        assertNull(ServerSocket.read("{kaputt"))
        assertEquals(listOf(2000L, 4000L, 8000L, 60_000L, 60_000L), listOf(0, 1, 2, 5, 40).map(ServerSocket::pause))
    }

    @Test
    fun readsTimers() {
        val timer = JellyfinJson.decodeFromString<RecordingTimer>(
            """{"Id":"t1","Name":"Salzwind","ProgramId":"g1","ChannelId":"c1","Status":"InProgress","StartDate":"2026-12-29T12:00:00.0000000Z","EndDate":"2026-12-29T13:30:00.0000000Z"}""",
        )
        assertEquals(listOf(noon, noon.plusSeconds(5400), true, true), listOf(timer.start, timer.end, timer.isRunning, timer.isOpen))
        assertFalse(timer.copy(status = "Completed").isOpen)
        assertNull(exactTime("morgen"))
    }
}
