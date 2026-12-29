package app.pluuu.player.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.pluuu.kit.ItemKind
import app.pluuu.kit.JellyfinClient
import app.pluuu.kit.JellyfinException
import app.pluuu.kit.JellyfinItem
import app.pluuu.kit.PartyAction
import app.pluuu.kit.PartyClock
import app.pluuu.kit.PartyCode
import app.pluuu.kit.PartyCommand
import app.pluuu.kit.PartyGroup
import app.pluuu.kit.PartyNews
import app.pluuu.kit.PartyQueue
import app.pluuu.kit.PartyStep
import app.pluuu.kit.Ticks
import app.pluuu.kit.UserData
import app.pluuu.kit.joinParty
import app.pluuu.kit.leaveParty
import app.pluuu.kit.measure
import app.pluuu.kit.parties
import app.pluuu.kit.partyIgnoresMe
import app.pluuu.kit.partyNext
import app.pluuu.kit.partyPause
import app.pluuu.kit.partySeek
import app.pluuu.kit.partyUnpause
import app.pluuu.kit.permissions
import app.pluuu.kit.plainId
import app.pluuu.kit.reportParty
import app.pluuu.kit.setPartyQueue
import app.pluuu.kit.startParty
import app.pluuu.player.player.PlaybackController
import app.pluuu.player.player.PlayerWish
import java.time.Duration
import java.time.Instant
import kotlin.math.abs
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonElement

enum class PartyPhase { None, Joining, Active }

/** Was die Watch Party vom Player braucht. In Prüfungen steht hier ein nachgespielter. */
interface PartyPlayer {
    val itemId: String?
    val isOpen: Boolean
    val position: Double
    val isPaused: Boolean
    val hasPicture: Boolean
    val isBuffering: Boolean
    val isFinished: Boolean
    val hasFailed: Boolean
    var startsPaused: Boolean
    var wishes: ((PlayerWish) -> Boolean)?

    fun refresh()
    fun applyPause(isPaused: Boolean)
    fun applySeek(seconds: Double)
    fun applySpeed(speed: Float)
    fun open(item: JellyfinItem, startSeconds: Double)
    fun say(text: String)
}

/** Der Player der App. */
internal class AppPartyPlayer(private val app: AppModel) : PartyPlayer {
    private val playback: PlaybackController get() = app.playback
    override val itemId get() = playback.item?.id
    override val isOpen get() = app.playRequest != null
    override val position get() = playback.position
    override val isPaused get() = playback.isPaused
    override val hasPicture get() = playback.hasPicture
    override val isBuffering get() = playback.isBuffering
    override val isFinished get() = playback.isFinished
    override val hasFailed get() = playback.failure != null
    override var startsPaused by playback::startsPaused
    override var wishes by playback::wishes

    override fun refresh() = playback.refresh()
    override fun applyPause(isPaused: Boolean) = playback.applyPause(isPaused)
    override fun applySeek(seconds: Double) = playback.applySeek(seconds)
    override fun applySpeed(speed: Float) = playback.applySpeed(speed)
    override fun open(item: JellyfinItem, startSeconds: Double) {
        app.playRequest = PlayRequest(item.copy(userData = (item.userData ?: UserData()).copy(playbackPositionTicks = Ticks.from(startSeconds))), fromBeginning = startSeconds < 1)
    }
    override fun say(text: String) = app.say(text)
}

/**
 * Watch Party: Mehrere Geräte am selben Server schauen gemeinsam. Einer eröffnet sie, die anderen treten mit dem Code bei. Pause, Weiter und Spulen gelten für alle.
 * Aufbau wie in der Windows-App (Party.cs). Läuft auf dem Thread der Oberfläche.
 */
class PartyCenter(private val playback: PartyPlayer, private val scope: CoroutineScope) {
    private val clock = PartyClock()
    private var client: JellyfinClient? = null
    private var groupId: String? = null
    private var queue: PartyQueue? = null
    private var entry by mutableStateOf<PartyQueue.Entry?>(null)
    private var last: PartyCommand? = null

    /** Ab wann und von welcher Stelle an der Film bei allen läuft. null: angehalten. */
    private var running: Pair<Double, Instant>? = null

    /** Wohin der Player springen sollte. Kleine Abweichungen beim Springen zählen nicht. */
    private var wanted: Double? = null
    private var owesReady = false
    private var readyAfter = 0L
    private var stuckSince = 0L
    private var jumpedAt = 0L
    private var measuredAt = 0L
    private var isPaced = false
    private var isReturning = false
    private var order = 0
    private var entering: Job? = null
    private var beating: Job? = null

    var phase by mutableStateOf(PartyPhase.None)
        private set
    var code by mutableStateOf<String?>(null)
        private set
    var members by mutableStateOf<List<String>>(emptyList())
        private set
    var failure by mutableStateOf<String?>(null)
        private set

    /** Die Gruppe wartet, bis bei allen genug geladen ist. */
    var isWaiting by mutableStateOf(false)
        private set

    val isActive: Boolean get() = phase == PartyPhase.Active

    /** Die Gruppe schaut etwas, aber der Player ist hier zu. */
    val canReturn: Boolean get() = isActive && entry != null && !playback.isOpen
    private val isFollowing: Boolean get() = isActive && entry != null && playback.itemId?.let(::plainId) == entry?.itemId

    // Beitreten und gehen

    fun start(client: JellyfinClient) = enter(client, PartyCode.new(), isNew = true)
    fun join(client: JellyfinClient, code: String) = enter(client, PartyCode.clean(code), isNew = false)

    private fun enter(client: JellyfinClient, code: String, isNew: Boolean) {
        if (phase == PartyPhase.Joining) return
        if (isActive) leave()
        phase = PartyPhase.Joining
        this.code = code
        this.client = client
        failure = null
        entering = scope.launch {
            try {
                if (code.length != PartyCode.LENGTH) throw JellyfinException("Der Code hat ${PartyCode.LENGTH} Zeichen.")
                val allowed = client.permissions()
                if (!allowed.parties || isNew && !allowed.startsParties)
                    throw JellyfinException("Dein Benutzer darf auf diesem Server keine Watch Party machen. Der Verwalter kann es in Jellyfin bei deinem Benutzer unter „SyncPlay“ freischalten.")
                client.measure(clock)
                if (isNew) client.startParty(code)
                val group = PartyCode.find(client.parties(), code) ?: throw JellyfinException(
                    "Zu diesem Code gibt es keine Watch Party. Prüfe den Code, und ob die App bei dem, der eingeladen hat, offen und am selben Server angemeldet ist.",
                )
                groupId = group.groupId
                if (!isNew) client.joinParty(group.groupId)
                // Meist war die Meldung vom Server schon da. Sie kennt auch dieses Gerät, die Liste von vorhin noch nicht.
                if (phase != PartyPhase.Active) begin(group)
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                end(Formats.errorText(error))
            }
        }
    }

    private fun begin(group: PartyGroup) {
        if (!isActive) {
            phase = PartyPhase.Active
            playback.wishes = ::wish
            beating = scope.launch {
                while (true) {
                    beat()
                    delay(250)
                }
            }
        }
        members = group.participants ?: members
    }

    fun leave() {
        val client = client
        val wasIn = phase != PartyPhase.None
        end(null)
        if (wasIn && client != null) scope.launch { attempt { client.leaveParty() } }
    }

    private fun end(failure: String?) {
        order++
        entering = null
        beating?.cancel()
        if (isPaced) playback.applySpeed(1f)
        playback.wishes = null
        playback.startsPaused = false
        phase = PartyPhase.None
        code = null
        this.failure = failure
        members = emptyList()
        isWaiting = false
        groupId = null
        queue = null
        entry = null
        last = null
        running = null
        wanted = null
        owesReady = false
        isPaced = false
    }

    /**
     * Steigt nach dem Schließen des Players oder einem Abriss der Leitung wieder ein. War man allein, hat der Server die Gruppe inzwischen gelöscht. Dann
     * entsteht sie mit demselben Code neu, denn vielleicht hat ihn gerade jemand bekommen.
     */
    fun comeBack() {
        val code = code ?: return
        if (!isActive || isReturning) return
        entry = null
        isReturning = true
        send { client ->
            try {
                val group = PartyCode.find(client.parties(), code)
                if (group == null) client.startParty(code) else client.joinParty(group.groupId)
                (group ?: PartyCode.find(client.parties(), code))?.let { groupId = it.groupId }
                client.partyIgnoresMe(false)
            } finally {
                isReturning = false
            }
        }
    }

    /** Wer den Player schließt oder die App verlässt, bleibt in der Party, hält die anderen aber nicht auf. */
    fun goAway() = stepAside()

    fun stepAside() {
        if (isActive) send { it.partyIgnoresMe(true) }
    }

    // Abspielen

    /** Schlägt der ganzen Gruppe einen Titel vor. Bei Serien folgen die nächsten Folgen von selbst. */
    fun play(item: JellyfinItem, startSeconds: Double) {
        val client = client ?: return
        val before = queue
        scope.launch {
            try {
                val following = if (item.kind == ItemKind.Episode) client.episodesAfter(item, 25).map { it.id } else emptyList()
                client.setPartyQueue(listOf(item.id) + following, startSeconds)
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                playback.say(Formats.errorText(error))
                return@launch
            }
            // Der Server lehnt still ab, wenn jemand in der Gruppe den Titel nicht sehen darf.
            delay(6000)
            if (isActive && queue === before) playback.say("Das ging nicht. Vielleicht darf jemand in der Party diesen Titel auf dem Server nicht sehen.")
        }
    }

    /** @return true: Die Gruppe macht von selbst mit der nächsten Folge weiter. */
    fun next(): Boolean {
        val (entry, queue) = (entry ?: return false) to (queue ?: return false)
        if (!isFollowing || queue.index + 1 >= queue.playlist.size) return false
        send { it.partyNext(entry.playlistItemId) }
        return true
    }

    private fun wish(wish: PlayerWish): Boolean {
        if (!isFollowing) return false
        when (wish) {
            is PlayerWish.Pause -> send { if (wish.isPaused) it.partyPause() else it.partyUnpause() }
            is PlayerWish.Seek -> send { it.partySeek(wish.seconds) }
            PlayerWish.Speed -> {}
        }
        return true
    }

    // Nachrichten vom Server

    fun receive(type: String, data: JsonElement?) {
        if (phase == PartyPhase.None) return
        if (type == "SyncPlayCommand") PartyCommand.read(data)?.let(::follow) else if (type == "SyncPlayGroupUpdate") PartyNews.read(data)?.let(::hear)
    }

    /** Nach einem Abriss kennt der Server dieses Gerät nicht mehr als Teil der Gruppe. */
    fun reconnected() {
        if (isActive) comeBack()
    }

    private fun hear(news: PartyNews) {
        when (news) {
            is PartyNews.Joined -> {
                val isOurs = code != null && PartyCode.of(news.group) == code
                if (isOurs) groupId = news.group.groupId
                if (isOurs || news.group.groupId == groupId) begin(news.group)
            }
            is PartyNews.UserJoined -> {
                members = (members + news.name).distinct()
                playback.say("${news.name} ist dabei")
            }
            is PartyNews.UserLeft -> {
                playback.say("${news.name} ist gegangen")
                // Derselbe Benutzer kann mit zwei Geräten dabei sein. Wer noch da ist, weiß nur der Server.
                send { client -> client.parties().firstOrNull { it.groupId == groupId }?.participants?.let { members = it } }
            }
            is PartyNews.StateChanged -> isWaiting = news.state == "Waiting"
            is PartyNews.QueueChanged -> open(news.queue)
            is PartyNews.Gone -> if (news.endsParty) end(news.reason) else playback.say(news.reason)
            PartyNews.Left -> if (isActive) comeBack()
        }
    }

    private fun open(queue: PartyQueue) {
        val known = this.queue?.lastUpdate
        if (known != null && queue.lastUpdate?.isBefore(known) == true) return
        this.queue = queue
        val entry = queue.current ?: return
        // Umsortieren und Anhängen ändert nichts an dem, was gerade läuft.
        val isSame = entry == this.entry && playback.isOpen && playback.itemId != null
        if (isSame && queue.reason !in setOf("NewPlaylist", "SetCurrentItem", "NextItem", "PreviousItem")) return
        order++
        this.entry = entry
        running = null
        last = null
        wanted = queue.startSeconds
        owesReady = true
        readyAfter = System.currentTimeMillis() + 400
        if (isSame) {
            playback.applyPause(true)
            playback.applySeek(queue.startSeconds)
            return
        }
        send { client ->
            val item = client.item(entry.itemId)
            if (this.entry != entry) return@send
            playback.startsPaused = true
            playback.open(item, queue.startSeconds)
        }
    }

    private fun follow(command: PartyCommand) {
        if (!isFollowing || command.playlistItemId != entry?.playlistItemId || command == last) return
        if (last?.let { command.emittedAt.isBefore(it.emittedAt) } == true) return
        last = command
        val order = ++order
        val delay = Duration.between(Instant.now(), clock.toLocal(command.at)).toMillis() / 1000.0
        when (command.action) {
            PartyAction.Unpause -> {
                running = command.seconds to command.at
                owesReady = false
                wanted = null
                isWaiting = false
                // Zu spät dran? Dann gleich dorthin, wo die anderen schon sind.
                val target = command.seconds + (-delay).coerceAtLeast(0.0)
                if (abs(playback.position - target) > if (delay > 0) 0.3 else 0.6) playback.applySeek(target)
                at(delay, order) { playback.applyPause(false) }
            }
            PartyAction.Pause -> {
                running = null
                at(delay, order) {
                    playback.applyPause(true)
                    if (abs(playback.position - command.seconds) > 0.2) playback.applySeek(command.seconds)
                }
            }
            PartyAction.Seek -> {
                running = null
                wanted = command.seconds
                owesReady = true
                readyAfter = System.currentTimeMillis() + 300
                playback.applyPause(true)
                playback.applySeek(command.seconds)
            }
            PartyAction.Stop -> {
                running = null
                playback.applyPause(true)
            }
        }
    }

    private fun at(delay: Double, order: Int, action: () -> Unit) {
        if (delay <= 0.005) return action()
        scope.launch {
            delay((delay.coerceAtMost(30.0) * 1000).toLong())
            if (order == this@PartyCenter.order) action()
        }
    }

    // Takt

    private fun beat() {
        val now = System.currentTimeMillis()
        if (now - measuredAt > if (clock.isSet && measuredAt > 0) 20_000 else 2000) {
            measuredAt = now
            send { it.measure(clock) }
        }
        val entry = entry ?: return
        if (!isFollowing) return
        playback.refresh()
        val isSet = playback.hasPicture && !playback.isBuffering && !playback.hasFailed
        if (owesReady) {
            if (!isSet || now < readyAfter) return
            owesReady = false
            stuckSince = 0
            playback.startsPaused = false
            val at = wanted?.takeIf { abs(playback.position - it) < 3 } ?: playback.position
            val isPlaying = !playback.isPaused
            send { it.reportParty(true, clock.toServer(Instant.now()), at, isPlaying, entry.playlistItemId) }
            return
        }
        val (seconds, since) = running ?: return
        if (playback.isFinished) return
        if (!isSet) {
            // Ein kurzer Ruckler ist kein Grund, alle anzuhalten.
            if (stuckSince == 0L) stuckSince = now
            else if (now - stuckSince > 1500 && now - jumpedAt > 4000) {
                owesReady = true
                wanted = null
                val at = playback.position
                send { it.reportParty(false, clock.toServer(Instant.now()), at, true, entry.playlistItemId) }
            }
            return
        }
        stuckSince = 0
        val passed = Duration.between(since, clock.toServer(Instant.now())).toMillis() / 1000.0
        if (playback.isPaused || passed < 1.5 || now - jumpedAt < 3000) return
        when (val step = PartyStep.next(playback.position, seconds + passed, isPaced)) {
            is PartyStep.Pace -> {
                isPaced = true
                playback.applySpeed(step.speed.toFloat())
            }
            is PartyStep.Jump -> {
                jumpedAt = now
                playback.applySeek(step.seconds)
            }
            PartyStep.Stay -> {
                if (isPaced) playback.applySpeed(1f)
                isPaced = false
            }
        }
    }

    private fun send(request: suspend (JellyfinClient) -> Unit) {
        val client = client ?: return
        scope.launch { attempt { request(client) } }
    }
}
