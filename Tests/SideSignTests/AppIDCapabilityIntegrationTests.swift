import Foundation
import Testing
@testable import SideSign

@Suite("AppID capability integration")
struct AppIDCapabilityIntegrationTests {
    private let staleAppID = AppID(identifier: "ABCDE12345", name: "Stale Name", bundleIdentifier: "com.example.test")
    private let team = Team(identifier: "TEAM123456", name: "Test Team", type: .free)

    final class SessionCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var index = 0
        private let sessions: [Session]

        init(_ sessions: [Session]) {
            self.sessions = sessions
        }

        var callCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return index
        }

        func next() -> Session {
            lock.lock()
            defer { lock.unlock() }
            let session = sessions[min(index, sessions.count - 1)]
            index += 1
            return session
        }
    }

    private func session(otp: String) -> Session {
        Session(
            dsid: "123456",
            authToken: "token",
            anisetteData: AnisetteData(
                machineID: "machine",
                oneTimePassword: otp,
                localUserID: "local",
                routingInfo: "1",
                deviceID: "device",
                serialNumber: "serial",
                clientInfo: "client",
                userAgent: "agent",
                clientTime: "0",
                locale: "en_US",
                timeZone: "UTC"
            ),
            xcodeVersion: "26.0"
        )
    }

    @Test func eachCapabilityRequestUsesFreshSessionAndFreshAppID() async throws {
        let server = try LocalHTTPServer { request in
            if request.method == "POST", request.path.contains("listAppIds.action") {
                return .json(200, #"{"resultCode":0,"appIds":[{"appIdId":"ABCDE12345","name":"Fresh Name","identifier":"com.example.test"}]}"#)
            }
            if request.method == "PATCH", request.path.hasSuffix("/services/v1/bundleIds/ABCDE12345") {
                return .json(200, #"{"data":{"id":"ABCDE12345","type":"bundleIds"}}"#)
            }
            return .json(404, #"{"errors":[{"title":"Not Found"}]}"#)
        }
        let baseURL = try await server.start()
        let portal = DeveloperPortal(
            servicesBaseURL: URL(string: "\(baseURL.absoluteString)/services/v1/")!,
            listAppIDsURL: URL(string: "\(baseURL.absoluteString)/services/QH65B2/ios/listAppIds.action")!
        )
        let counter = SessionCounter([
            session(otp: "list-otp"),
            session(otp: "cap-otp-1"),
            session(otp: "cap-otp-2"),
            session(otp: "cap-otp-3")
        ])

        let results = try await portal.enableAppIDCapabilities(
            [.increasedMemoryLimit, .extendedVirtualAddressing, .increasedDebuggingMemoryLimit],
            for: staleAppID,
            team: team,
            sessionProvider: { counter.next() }
        )

        #expect(results.map(\.ok) == [true, true, true])
        #expect(results.map(\.capability) == [
            "INCREASED_MEMORY_LIMIT",
            "EXTENDED_VIRTUAL_ADDRESSING",
            "INCREASED_DEBUGGING_MEMORY_LIMIT"
        ])
        #expect(counter.callCount == 4)

        let requests = server.requests
        #expect(requests.count == 4)
        #expect(requests[0].method == "POST")
        #expect(requests[0].path.contains("listAppIds.action"))

        let patchRequests = Array(requests.dropFirst())
        #expect(patchRequests.map(\.method) == ["PATCH", "PATCH", "PATCH"])
        #expect(patchRequests.map { $0.header("X-Apple-I-MD") } == ["cap-otp-1", "cap-otp-2", "cap-otp-3"])
        #expect(patchRequests.allSatisfy { $0.header("Content-Type") == "application/vnd.api+json" })

        let requestedCapabilities = try patchRequests.map { request -> String in
            let json = try #require(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
            let dataObject = try #require(json["data"] as? [String: Any])
            let attributes = try #require(dataObject["attributes"] as? [String: Any])
            #expect(attributes["name"] as? String == "Fresh Name")
            let relationships = try #require(dataObject["relationships"] as? [String: Any])
            let capabilities = try #require(relationships["bundleIdCapabilities"] as? [String: Any])
            let capabilityData = try #require(capabilities["data"] as? [[String: Any]])
            let capability = try #require(capabilityData.first)
            let capabilityRelationships = try #require(capability["relationships"] as? [String: Any])
            let capabilityRef = try #require(capabilityRelationships["capability"] as? [String: Any])
            let refData = try #require(capabilityRef["data"] as? [String: Any])
            return try #require(refData["id"] as? String)
        }
        #expect(requestedCapabilities == [
            "INCREASED_MEMORY_LIMIT",
            "EXTENDED_VIRTUAL_ADDRESSING",
            "INCREASED_DEBUGGING_MEMORY_LIMIT"
        ])
    }

    @Test func missingAppIDFailsBeforeAnyCapabilityRequest() async throws {
        let server = try LocalHTTPServer { request in
            if request.method == "POST", request.path.contains("listAppIds.action") {
                return .json(200, #"{"resultCode":0,"appIds":[]}"#)
            }
            return .json(200, "{}")
        }
        let baseURL = try await server.start()
        let portal = DeveloperPortal(
            servicesBaseURL: URL(string: "\(baseURL.absoluteString)/services/v1/")!,
            listAppIDsURL: URL(string: "\(baseURL.absoluteString)/services/QH65B2/ios/listAppIds.action")!
        )
        let counter = SessionCounter([session(otp: "list-otp")])

        do {
            _ = try await portal.enableAppIDCapabilities(
                [.increasedMemoryLimit],
                for: staleAppID,
                team: team,
                sessionProvider: { counter.next() }
            )
            Issue.record("Expected missing App ID to throw")
        } catch DeveloperPortalError.appIDDoesNotExist(let identifier) {
            #expect(identifier == "ABCDE12345")
        }

        #expect(counter.callCount == 1)
        #expect(server.requests.map(\.method) == ["POST"])
    }
}
