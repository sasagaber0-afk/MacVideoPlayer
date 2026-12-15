import SwiftUI

public enum MVPDesignTokens {
    public enum Spacing {
        public static let xs: CGFloat = 4
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let lg: CGFloat = 16
        public static let xl: CGFloat = 24
        public static let xxl: CGFloat = 32
    }

    public enum Radius {
        public static let xs: CGFloat = 4
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let lg: CGFloat = 16
        public static let transport: CGFloat = 18
        public static let pill: CGFloat = 999
    }

    public enum HitTarget {
        public static let playPauseSize: CGFloat = 36
        public static let secondaryButtonSize: CGFloat = 28
        public static let scrubberHitHeight: CGFloat = 24
        public static let scrubberTrackHeightRest: CGFloat = 6
        public static let scrubberTrackHeightActive: CGFloat = 8
    }

    public enum Typography {
        public static let title: Font = .title2.weight(.semibold)
        public static let section: Font = .headline
        public static let body: Font = .body
        public static let control: Font = .callout.weight(.medium)
        public static let caption: Font = .caption
        public static let timecode: Font = .caption.monospacedDigit()
        public static let timecodeCallout: Font = .callout.monospacedDigit()
    }

    public enum Motion {
        public static func controlsFade(reduceMotion: Bool) -> Animation {
            reduceMotion ? .linear(duration: 0.08) : .easeInOut(duration: 0.20)
        }

        public static func interactiveSpring(reduceMotion: Bool) -> Animation {
            reduceMotion ? .linear(duration: 0.08) : .spring(response: 0.28, dampingFraction: 0.86)
        }
    }
}
