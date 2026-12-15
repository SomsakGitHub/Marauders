//
//  ProfileSex.swift
//  Marauders
//

import Foundation

/// The sex a person shows on their profile. The raw value is the code the Worker stores and sends. A person who has not
/// picked one has none, which is `nil` and not a case of its own.
enum ProfileSex: String, CaseIterable, Equatable, Hashable, Sendable {
    case male
    case female
    case other

    /// The one place where a code from the Worker becomes a value. Nil for nil and for any code that is not exactly one
    /// of the three (a code from a newer Worker, a wrong case, an empty string), so such a code reads as no sex and
    /// never fails a profile or drops a pin.
    static func decoded(_ code: String?) -> ProfileSex? {
        code.flatMap(ProfileSex.init(rawValue:))
    }
}
