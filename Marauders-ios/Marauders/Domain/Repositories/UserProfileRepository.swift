//
//  UserProfileRepository.swift
//  Marauders
//

import Foundation

protocol UserProfileRepository: Sendable {
    func fetchProfile() async throws -> UserProfile
    func fetchPublicProfile(handle: String) async throws -> PublicUserProfile
    func updateHandle(_ handle: String) async throws -> String
    func updateAvatar(imageData: Data, mimeType: String) async throws -> URL
    func deleteClip(id: UUID) async throws
    /// Turns the signed-in user's "ready for sex" status on or off and returns the status as the server has it afterwards.
    func setReadyForSex(_ isReady: Bool) async throws -> Bool
    /// Picks the sex the signed-in user's profile shows, or takes it off with nil, and returns it as the server has it
    /// afterwards.
    func setSex(_ sex: ProfileSex?) async throws -> ProfileSex?
}
