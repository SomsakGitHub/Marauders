//
//  SplashHold.swift
//  Marauders
//

/// How long the splash stays up: at least `minimum`, counted from the moment it appeared, however soon the first feed
/// load is over. A launch that restores the saved clips is over in a fraction of a second, which took the splash away
/// while its monogram, fading in over 0.6 s, was still faint.
enum SplashHold {
    /// The monogram fades in over 0.6 s; this leaves it another 0.9 s at full strength before the splash fades out.
    static let minimum: Duration = .milliseconds(1_500)

    /// What is still to wait after the first feed load, given how long the splash has been up by then.
    static func remaining(afterShownFor shown: Duration) -> Duration {
        max(.zero, minimum - shown)
    }
}
