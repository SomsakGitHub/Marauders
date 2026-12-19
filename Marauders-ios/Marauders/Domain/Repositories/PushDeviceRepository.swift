//
//  PushDeviceRepository.swift
//  Marauders
//

import Foundation

protocol PushDeviceRepository: Sendable {
    /// Tells the Worker that the iPhone with this push `token` belongs to the signed-in account, and which of Apple's
    /// push services issued it. The Worker moves the token off any other account that held it, so a phone that changes
    /// hands stops notifying the old owner. Throws a `PushDeviceError` for an answer of the Worker, and the transport's
    /// own error when it could not be reached.
    func register(token: String, environment: PushEnvironment) async throws

    /// Tells the Worker to forget the push `token`. It goes only when it is the signed-in account's, and the answer is
    /// the same either way, so this is safe to repeat. Throws as `register` does.
    func unregister(token: String) async throws
}
