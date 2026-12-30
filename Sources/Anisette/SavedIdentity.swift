//
//  SavedIdentity.swift
//  SideSign
//
//  Refresh rules ported from BariStore (baristore/apple/anisette.py).
//  Copyright (c) 2026 BariStore contributors, MIT License.
//

import Foundation

/// No server gives headers for the identity the account is signed in with.
public struct SavedIdentityError: LocalizedError, Sendable {
    /// The server that made the identity.
    public let server: URL
    /// Whether any server answered. If so the connection works, and only a new sign-in helps.
    public let needsSignIn: Bool

    public var errorDescription: String? {
        let host = server.host ?? server.absoluteString
        if needsSignIn {
            return "The anisette server you signed in with (\(host)) is not working, and no other server can stand in for it. Open SideStore and sign in to your Apple ID again to switch to a working server."
        }
        return "The anisette server (\(host)) did not answer. Check your internet connection and VPN, then try again."
    }
}

public enum SavedIdentity {
    /// Servers of another operator that refuse the identity before giving up.
    static let refusalLimit = 5

    /// Asks the server that made the identity, once more if it did not answer, then the others: some share its machine.
    public static func fetch<Value: Sendable>(
        home: URL,
        others: [URL],
        retryDelay: TimeInterval = 1,
        request: (URL) async throws -> Value
    ) async throws -> (value: Value, server: URL) {
        var seen: Set<URL> = [home]
        let route = [home, home] + others.filter { seen.insert($0).inserted }
        var homeAnswered = false
        var answered = false
        var refusals = 0

        for (index, server) in route.enumerated() {
            if index == 1 {
                if homeAnswered { continue }
                try await Task.sleep(nanoseconds: UInt64(retryDelay * 1_000_000_000))
            }
            try Task.checkCancellation()
            do {
                return (try await request(server), server)
            } catch {
                try Task.checkCancellation()
                debugLog("[SavedIdentity] \(server.absoluteString): \(error.localizedDescription)")
                guard isAnswer(error) else { continue }
                answered = true
                if server == home { homeAnswered = true } else { refusals += 1 }
                if refusals >= refusalLimit { break }
            }
        }
        throw SavedIdentityError(server: home, needsSignIn: answered)
    }

    /// Whether the server itself said no, rather than being down or unreachable.
    static func isAnswer(_ error: Error) -> Bool {
        guard case AnisetteError.badServerResponse(let status, _) = error else { return false }
        return !(500..<600).contains(status)
    }
}
