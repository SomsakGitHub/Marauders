//
//  PushDeviceAPIClientTests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

/// What the app sends to register this iPhone's push token on the Worker and to take it back, and what each answer of
/// the Worker means. The transport is a `RecordingTransport` and the session a double: nothing here reaches a URL
/// session, Apple or the Worker.
@Suite(.serialized)
@MainActor
struct PushDeviceAPIClientTests {
    private static let authorization = PushDeviceTestAuthorization()
    private static let path = "/v1/users/me/push-device"
    private static let registered = #"{"registered":true}"#
    private static let unregistered = #"{"registered":false}"#
    /// 64 lowercase hex characters, the shape of an iPhone's token.
    private static let token = "ab12cd34ef56ab78cd90ef12ab34cd56ef78ab90cd12ef34ab56cd78ef90ab12"

    private static func reply(_ status: Int, _ body: String = "") -> Result<HTTPClientResponse, any Error> {
        .success(HTTPClientResponse(data: Data(body.utf8), statusCode: status))
    }

    private static func client(on transport: RecordingTransport) -> PushDeviceAPIClient {
        PushDeviceAPIClient(client: transport, authorization: authorization)
    }

    /// The JSON a request carries when it is a flat object of strings; nil for anything else, a body that is not JSON
    /// and a value that is not a string included.
    private static func sentBody(of request: URLRequest) -> [String: String]? {
        request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
    }

    /// 64 lowercase hex characters that no other test sends: two UUIDs without their dashes.
    private static func freshToken() -> String {
        (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
    }

    // MARK: - What is sent

    @Test func registerPutsTheTokenAndTheEnvironmentWithTheSession() async throws {
        let transport = RecordingTransport([Self.reply(200, Self.registered), Self.reply(200, Self.registered)])
        let client = Self.client(on: transport)

        try await client.register(token: Self.token, environment: .sandbox)
        try await client.register(token: Self.token, environment: .production)

        try #require(transport.requests.count == 2)
        for (request, environment) in zip(transport.requests, ["sandbox", "production"]) {
            #expect(request.httpMethod == "PUT", "\(environment)")
            #expect(request.url?.path().hasSuffix(Self.path) == true, "\(environment)")
            #expect(request.url?.query == nil, "\(environment): the token is in the body, never in the address")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token", "\(environment)")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json", "\(environment)")
            #expect(request.timeoutInterval == 15, "\(environment)")
            // The whole object: a key more than these two, or a value that is not a string, is not this body.
            #expect(
                Self.sentBody(of: request) == ["token": Self.token, "environment": environment],
                "\(environment)")
        }
    }

    @Test func unregisterDeletesWithJustTheToken() async throws {
        let transport = RecordingTransport([Self.reply(200, Self.unregistered)])

        try await Self.client(on: transport).unregister(token: Self.token)

        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path().hasSuffix(Self.path) == true)
        #expect(request.url?.query == nil, "the token is in the body, never in the address")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.timeoutInterval == 15)
        #expect(Self.sentBody(of: request) == ["token": Self.token], "the token and nothing else")
    }

    // MARK: - What the answers mean

    @Test func statusesAreMappedLikeTheOtherClients() async throws {
        // Any 2xx is the end: the Worker's own answer is 200 with `{"registered": …}`, which nothing here reads.
        for status in [200, 204] {
            let transport = RecordingTransport([Self.reply(status, Self.registered), Self.reply(status, "")])
            let client = Self.client(on: transport)
            try await client.register(token: Self.token, environment: .sandbox)
            try await client.unregister(token: Self.token)
        }

        let failures: [(status: Int, expected: PushDeviceError)] = [
            (401, .signInRequired),
            (429, .rateLimited),
            (400, .serverError(400)),
            (500, .serverError(500)),
            (403, .serverError(403)),
            (503, .serverError(503)),
        ]
        for (status, expected) in failures {
            let transport = RecordingTransport([
                Self.reply(status, #"{"error":"invalid push device"}"#), Self.reply(status, ""),
            ])
            let client = Self.client(on: transport)
            await #expect(throws: expected, "register, status \(status)") {
                try await client.register(token: Self.token, environment: .sandbox)
            }
            await #expect(throws: expected, "unregister, status \(status)") {
                try await client.unregister(token: Self.token)
            }
        }
    }

    @Test func noSessionAsksNothing() async {
        let transport = RecordingTransport([])
        for authorization in [nil, PushDeviceNoSessionAuthorization() as APIAuthorization?] {
            let client = PushDeviceAPIClient(client: transport, authorization: authorization)
            await #expect(throws: PushDeviceError.signInRequired) {
                try await client.register(token: Self.token, environment: .sandbox)
            }
            await #expect(throws: PushDeviceError.signInRequired) {
                try await client.unregister(token: Self.token)
            }
        }
        #expect(transport.requests.isEmpty, "with no session there is nobody to ask for")
    }

    /// Offline and timed out are not an answer of the Worker: they pass through as they are, so what asked can tell
    /// "try again later" from "the Worker said no".
    @Test func aTransportErrorComesThroughAsItWas() async {
        let transport = RecordingTransport([
            .failure(URLError(.notConnectedToInternet)), .failure(URLError(.timedOut)),
        ])
        let client = Self.client(on: transport)

        do {
            try await client.register(token: Self.token, environment: .sandbox)
            Issue.record("a request that could not reach the Worker must throw")
        } catch let error as URLError {
            #expect(error.code == .notConnectedToInternet)
        } catch {
            Issue.record("expected the URLError as it came, got \(error)")
        }
        do {
            try await client.unregister(token: Self.token)
            Issue.record("a request that could not reach the Worker must throw")
        } catch let error as URLError {
            #expect(error.code == .timedOut)
        } catch {
            Issue.record("expected the URLError as it came, got \(error)")
        }
    }

    /// The text goes to the log and no screen shows it, so it is plain English that reads the same on every iPhone.
    @Test func theErrorsReadAsPlainLogText() {
        #expect(PushDeviceError.signInRequired.errorDescription == "Sign in required")
        #expect(PushDeviceError.rateLimited.errorDescription == "Too many requests, try again shortly")
        #expect(PushDeviceError.serverError(503).errorDescription == "Server responded with status 503")
    }

    // MARK: - The log

    /// An iPhone's token is the address of that person's notifications: it must not end up in a log a person may copy
    /// into a chat. The log gets one line a request, with its method, the host and the path.
    @Test func theLogNeverHoldsTheToken() async throws {
        let token = Self.freshToken()
        let transport = RecordingTransport([
            Self.reply(200, Self.registered), Self.reply(200, Self.unregistered), Self.reply(503),
        ])
        let client = Self.client(on: transport)

        // `AppLog` writes from a task of its own, so an entry shows up a moment after the call that logged it, and the
        // lines of the tests before this one may still be on their way: let those land, then look only at what comes
        // after them.
        try? await Task.sleep(for: .milliseconds(100))
        let known = Set(AppLogStore.shared.entries.map(\.id))

        try await client.register(token: token, environment: .sandbox)
        try await client.unregister(token: token)
        var failure: PushDeviceError?
        do {
            try await client.register(token: token, environment: .production)
        } catch let error as PushDeviceError {
            failure = error
        }

        let host = try #require(transport.requests.first?.url?.host)
        let expected = [
            "PUT \(host)\(Self.path)",
            "DELETE \(host)\(Self.path)",
            "PUT \(host)\(Self.path)",
        ]
        func pushLines() -> [String] {
            AppLogStore.shared.entries.filter { $0.category == "api.push" && !known.contains($0.id) }.map(\.message)
        }
        var waited = 0
        while pushLines().count < expected.count && waited < 300 {
            try? await Task.sleep(for: .milliseconds(10))
            waited += 1
        }
        // Anything else the calls logged follows their request lines: let it land before looking.
        try? await Task.sleep(for: .milliseconds(100))

        #expect(pushLines() == expected, "a line a request: the method, the host and the path, nothing that was sent")
        #expect(!AppLogStore.shared.entries.contains { $0.message.contains(token) }, "the token never reaches the log")
        #expect(failure == .serverError(503), "the failed call said why")
        #expect(failure?.errorDescription?.contains(token) == false, "nor does the text of an error")
        #expect(failure?.localizedDescription.contains(token) == false)
    }

    // MARK: - The repositories

    @Test func theRepositoryForwardsBoth() async throws {
        let transport = RecordingTransport([Self.reply(200, Self.registered), Self.reply(200, Self.unregistered)])
        let repository: PushDeviceRepository = DefaultPushDeviceRepository(apiClient: Self.client(on: transport))

        try await repository.register(token: Self.token, environment: .production)
        try await repository.unregister(token: Self.token)

        try #require(transport.requests.count == 2)
        let (put, delete) = (transport.requests[0], transport.requests[1])
        #expect(put.httpMethod == "PUT")
        #expect(delete.httpMethod == "DELETE")
        for request in [put, delete] {
            #expect(request.url?.path().hasSuffix(Self.path) == true, "\(request.httpMethod ?? "?")")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        }
        #expect(Self.sentBody(of: put) == ["token": Self.token, "environment": "production"])
        #expect(Self.sentBody(of: delete) == ["token": Self.token])
    }

    /// The double a UI test runs with takes both calls and sends nothing: it holds no client to send with.
    @Test func theUITestRepositoryTakesBothCallsAndDoesNothing() async throws {
        let repository: PushDeviceRepository = UITestPushDeviceRepository()

        try await repository.register(token: Self.token, environment: .sandbox)
        try await repository.unregister(token: Self.token)
    }
}

private struct PushDeviceTestAuthorization: APIAuthorization {
    func bearerAuthorizationHeader() -> String? { "Bearer test-token" }
}

private struct PushDeviceNoSessionAuthorization: APIAuthorization {
    func bearerAuthorizationHeader() -> String? { nil }
}
