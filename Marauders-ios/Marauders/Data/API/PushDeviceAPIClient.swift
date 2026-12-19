//
//  PushDeviceAPIClient.swift
//  Marauders
//

import Foundation

/// `PUT` and `DELETE /v1/users/me/push-device`: tells the Worker which iPhone to send "someone started following you"
/// to, and takes it back. The device token is the address of that person's notifications, so it goes in the body only:
/// never in the address and never in a log line.
struct PushDeviceAPIClient: Sendable {
    private let client: HTTPClient
    private let authorization: APIAuthorization?

    nonisolated init(client: HTTPClient, authorization: APIAuthorization?) {
        self.client = client
        self.authorization = authorization
    }

    /// PUT: the token becomes the signed-in account's, from the Apple push service `environment` names.
    func register(token: String, environment: PushEnvironment) async throws {
        try await send("PUT", body: ["token": token, "environment": environment.rawValue])
    }

    /// DELETE: the Worker forgets the token, when it is the signed-in account's. Only the token is sent.
    func unregister(token: String) async throws {
        try await send("DELETE", body: ["token": token])
    }

    private func send(_ method: String, body: [String: String]) async throws {
        guard let authHeader = authorization?.bearerAuthorizationHeader() else {
            throw PushDeviceError.signInRequired
        }
        let requestURL = try APIConfiguration.pushDeviceURL()
        // The body holds the token, so the line names the request and nothing that goes with it.
        AppLog.info("api.push", "\(method) \(requestURL.host ?? "?")/v1/users/me/push-device")

        var request = URLRequest(url: requestURL)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        request.timeoutInterval = 15

        let response = try await client.data(request)
        switch response.statusCode {
        case 401:
            throw PushDeviceError.signInRequired
        case 429:
            throw PushDeviceError.rateLimited
        case 200...299:
            return
        default:
            throw PushDeviceError.serverError(response.statusCode)
        }
    }
}
