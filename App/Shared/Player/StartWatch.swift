import Foundation

/// Entscheidet, ob ein Film mit dem gewählten Hochskalieren in Gang kommt. Wird einmal in der Sekunde gefragt.
struct StartWatch {
    /// Was der Player gerade zeigt.
    struct Look {
        /// Die Engine hat den Film geöffnet. Davor hängt es meist am Netz oder an der Quelle.
        var isLoaded = false
        var hasPicture = false
        var isPaused = false
        var isPlaying = false
        var hasFailed = false
        var time = 0.0
    }

    enum Answer { case wait, fine, giveUp }

    /// Sekunden ohne Bild nach dem Öffnen.
    static let patience = 15

    /// Sekunden, die das Öffnen selbst höchstens dauern darf. nil: so lange es will.
    let loadingPatience: Int?
    private var good = 0, last = -1.0, loading = 0, waited = 0

    init(loadingPatience: Int?) { self.loadingPatience = loadingPatience }

    mutating func next(_ look: Look) -> Answer {
        // Bricht der Film ab, bevor er richtig lief, lag es vermutlich am Hochskalieren. Ging er gar nicht erst auf, hilft es nicht, das zu ändern.
        if look.hasFailed { return look.isLoaded ? .giveUp : .fine }
        // Angehalten mit Bild ist auch in Ordnung.
        let isFine = look.hasPicture && (look.isPaused || look.isPlaying && look.time > last + 0.3)
        good = isFine ? good + 1 : 0
        last = look.time
        if good >= 3 { return .fine }
        guard look.isLoaded else {
            loading += 1
            return loadingPatience.map { loading >= $0 } == true ? .giveUp : .wait
        }
        waited += 1
        return waited >= Self.patience ? .giveUp : .wait
    }
}
