import Foundation

extension Double {
    /// Spielzeit als "4:05" oder "1:23:45".
    var playbackTime: String {
        guard isFinite, self >= 0 else { return "–:––" }
        let pattern: Duration.TimeFormatStyle.Pattern = self >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(self).formatted(.time(pattern: pattern))
    }

    /// Spieldauer als "1h 42m".
    var shortDuration: String {
        Duration.seconds(self).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }
}
