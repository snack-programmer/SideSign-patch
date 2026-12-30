//
//  AppIDCapabilityTests.swift
//  SideSignTests
//

import Foundation
import Testing
@testable import SideSign

@Suite("AppID Capability Tests")
struct AppIDCapabilityTests {

    private let appID = AppID(identifier: "ABCDE12345", name: "Test App", bundleIdentifier: "com.example.test")
    private let team = Team(identifier: "TEAM123456", name: "Test Team", type: .free)

    @Test
    func memoryDefaultsAreExact() {
        #expect(AppIDCapability.sideStoreMemoryDefaults.map(\.rawValue) == [
            "INCREASED_MEMORY_LIMIT",
            "EXTENDED_VIRTUAL_ADDRESSING",
            "INCREASED_DEBUGGING_MEMORY_LIMIT"
        ])
    }

    @Test
    func capabilityURLEqualsBundleIdsEndpoint() {
        #expect(
            DeveloperPortal.shared.capabilityURL(for: appID).absoluteString ==
            "https://developerservices2.apple.com/services/v1/bundleIds/ABCDE12345"
        )
    }

    @Test
    func capabilityRequestBodyMatchesJSONAPIStructure() throws {
        let data = try DeveloperPortal.shared.capabilityRequestBody(
            capability: .extendedVirtualAddressing,
            appID: appID,
            team: team
        )
        let json = try #require(
            try JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let dataObject = try #require(json["data"] as? [String: Any])

        #expect(dataObject["id"] as? String == "ABCDE12345")
        #expect(dataObject["type"] as? String == "bundleIds")

        let attributes = try #require(dataObject["attributes"] as? [String: Any])
        #expect(attributes["hasExclusiveManagedCapabilities"] as? Bool == false)
        #expect(attributes["teamId"] as? String == "TEAM123456")
        #expect(attributes["bundleType"] as? String == "bundle")
        #expect(attributes["identifier"] as? String == "com.example.test")
        #expect(attributes["seedId"] as? String == "TEAM123456")
        #expect(attributes["name"] as? String == "Test App")

        let relationships = try #require(dataObject["relationships"] as? [String: Any])
        let bundleIdCapabilities = try #require(relationships["bundleIdCapabilities"] as? [String: Any])
        let capabilityData = try #require(bundleIdCapabilities["data"] as? [[String: Any]])
        #expect(capabilityData.count == 1)

        let capability = try #require(capabilityData.first)
        #expect(capability["type"] as? String == "bundleIdCapabilities")

        let capabilityAttributes = try #require(capability["attributes"] as? [String: Any])
        #expect(capabilityAttributes["enabled"] as? Bool == true)
        let settings = try #require(capabilityAttributes["settings"] as? [Any])
        #expect(settings.isEmpty)

        let capabilityRelationships = try #require(capability["relationships"] as? [String: Any])
        let capabilityRef = try #require(capabilityRelationships["capability"] as? [String: Any])
        let capabilityRefData = try #require(capabilityRef["data"] as? [String: Any])
        #expect(capabilityRefData["id"] as? String == "EXTENDED_VIRTUAL_ADDRESSING")
        #expect(capabilityRefData["type"] as? String == "capabilities")
    }

    @Test
    func summarizeCapabilityErrorReturnsDetail() {
        let body = #"{"errors":[{"title":"Unprocessable","detail":"There is no capability matching 'EXTENDED_VIRTUAL_ADDRESSING'."}]}"#
        #expect(
            DeveloperPortal.shared.summarizeCapabilityError(statusCode: 422, body: body) ==
            "There is no capability matching 'EXTENDED_VIRTUAL_ADDRESSING'."
        )
    }

    @Test
    func summarizeCapabilityErrorFallsBackToTitle() {
        let body = #"{"errors":[{"title":"Capability not available"}]}"#
        #expect(
            DeveloperPortal.shared.summarizeCapabilityError(statusCode: 422, body: body) ==
            "Capability not available"
        )
    }

    @Test
    func summarizeCapabilityErrorHandlesEmptyBody() {
        #expect(
            DeveloperPortal.shared.summarizeCapabilityError(statusCode: 500, body: "") ==
            "Apple returned HTTP 500."
        )
    }

    @Test
    func summarizeCapabilityErrorTruncatesNonJSONBody() {
        let body = String(repeating: "x", count: 250)
        #expect(
            DeveloperPortal.shared.summarizeCapabilityError(statusCode: 502, body: body) ==
            "HTTP 502: \(String(repeating: "x", count: 200))"
        )
    }

    @Test
    func capabilityAPIAndCompatibilityAliasesAreAvailable() async {
        let portal = DeveloperPortal.shared
        #expect(ALTAppIDCapability.self == AppIDCapability.self)
        #expect(ALTAppIDCapabilityResult.self == AppIDCapabilityResult.self)

        let emptyAppID = AppID(identifier: "", name: "Test App", bundleIdentifier: "com.example.test")
        do {
            _ = try await portal.enableAppIDCapabilities(
                for: emptyAppID,
                team: team,
                sessionProvider: { throw CancellationError() }
            )
            Issue.record("Expected default capabilities overload to validate the App ID")
        } catch DeveloperPortalError.invalidParameters {
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test
    func enableRejectsEmptyIdentifiersBeforeRequesting() async {
        let session = Session(
            dsid: "123456",
            authToken: "token",
            anisetteData: AnisetteData(
                machineID: "machine",
                oneTimePassword: "otp",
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
        let emptyAppID = AppID(identifier: "", name: "Test App", bundleIdentifier: "com.example.test")
        let emptyTeam = Team(identifier: "", name: "Test Team", type: .free)

        do {
            _ = try await DeveloperPortal.shared.enableAppIDCapabilities(
                [.increasedMemoryLimit],
                for: emptyAppID,
                team: team,
                sessionProvider: { session }
            )
            Issue.record("Expected invalidParameters for empty App ID identifier")
        } catch DeveloperPortalError.invalidParameters {
        } catch {
            Issue.record("Unexpected error for empty App ID identifier: \(error)")
        }

        do {
            _ = try await DeveloperPortal.shared.enableAppIDCapabilities(
                [.increasedMemoryLimit],
                for: appID,
                team: emptyTeam,
                sessionProvider: { session }
            )
            Issue.record("Expected invalidParameters for empty team identifier")
        } catch DeveloperPortalError.invalidParameters {
        } catch {
            Issue.record("Unexpected error for empty team identifier: \(error)")
        }
    }
}
