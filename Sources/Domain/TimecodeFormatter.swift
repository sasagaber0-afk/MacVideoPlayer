import Foundation

public enum TimecodeFormatter {
    public static func format(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    public static func remaining(current: TimeInterval, duration: TimeInterval) -> String {
        guard duration.isFinite, duration > 0 else { return "-00:00" }
        let rem = max(0, duration - max(0, current))
        return "-\(format(rem))"
    }
}
