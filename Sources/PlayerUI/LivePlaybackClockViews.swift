import Domain
import Foundation
import SwiftUI

/// Isolated SwiftUI label that observes `PlaybackClockModel` without invalidating parent panels at 15 Hz.
struct LiveClockLabel: View {
    @ObservedObject var clock: PlaybackClockModel
    let prefix: String
    var suffix: String = ""
    var fixedOverride: TimeInterval? = nil

    var body: some View {
        Text("\(prefix)\(TimecodeFormatter.format(fixedOverride ?? clock.currentTime))\(suffix)")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }
}

/// Isolated SwiftUI button whose label observes `PlaybackClockModel` and passes the live timestamp on tap.
struct LiveClockActionButton: View {
    @ObservedObject var clock: PlaybackClockModel
    let prefix: String
    var suffix: String = ""
    let action: (TimeInterval) -> Void

    var body: some View {
        Button("\(prefix)\(TimecodeFormatter.format(clock.currentTime))\(suffix)") {
            action(clock.currentTime)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}
