import Foundation
import Testing
@testable import SideSign

@Suite("Developer portal integration")
struct DeveloperPortalIntegrationTests {
    private let anisetteData = AnisetteData(
        machineID: "machine",
        oneTimePassword: "otp",
        localUserID: "local",
        routingInfo: "1",
        deviceID: "device",
        serialNumber: "serial",
        clientInfo: "<Mac15,7> <macOS;27.0;26A5378j> <com.apple.AuthKit/1>",
        userAgent: "AnisetteUserAgent",
        clientTime: "0",
        locale: "en_US",
        timeZone: "UTC"
    )

    private func successResponse() -> LocalHTTPResponse {
        .plist(200, ["Response": ["Status": ["ec": 0]]])
    }

    @Test func authRequestUsesConfiguredUserAgentAndFixedAppHeaders() async throws {
        let server = try LocalHTTPServer { _ in self.successResponse() }
        let baseURL = try await server.start()
        let authURL = baseURL.appendingPathComponent("grandslam/GsService2")
        let customHeaders = SideSignHeaders(grandSlam: .init(userAgent: "CustomUserAgent"))
        let portal = DeveloperPortal(customHeaders: customHeaders, grandSlamAuthURL: authURL)

        _ = try await portal.sendAuthenticationRequest(parameters: ["o": "init"], anisetteData: anisetteData)
        _ = try await portal.sendAuthenticationRequest(parameters: ["o": "complete"], anisetteData: anisetteData)
        _ = try await portal.sendAuthenticationRequest(parameters: ["o": "apptokens"], anisetteData: anisetteData)

        let requests = server.requests
        #expect(requests.count == 3)
        #expect(requests[0].header("User-Agent") == "CustomUserAgent")
        #expect(requests[0].header("X-MMe-Client-Info") == anisetteData.clientInfo)
        #expect(requests[0].header("X-Apple-I-Client-Bundle-Id") == "com.SideStore.SideStore")
        #expect(requests[0].header("X-Apple-Client-App-Name") == "SideStore")
        #expect(requests[1].header("X-Apple-I-Client-Bundle-Id") == "com.SideStore.SideStore")
        #expect(requests[1].header("X-Apple-Client-App-Name") == "SideStore")
        #expect(requests[2].header("X-Apple-I-Client-Bundle-Id") == nil)
        #expect(requests[2].header("X-Apple-Client-App-Name") == nil)

        let defaultPortal = DeveloperPortal(grandSlamAuthURL: authURL)
        _ = try await defaultPortal.sendAuthenticationRequest(parameters: ["o": "init"], anisetteData: anisetteData)
        #expect(server.requests.last?.header("User-Agent") == anisetteData.userAgent)
    }

    @Test(arguments: [503, 429]) func authStatusMapsToUnderlyingServerError(statusCode: Int) async throws {
        let server = try LocalHTTPServer { _ in LocalHTTPResponse(statusCode: statusCode) }
        let baseURL = try await server.start()
        let portal = DeveloperPortal(grandSlamAuthURL: baseURL.appendingPathComponent("grandslam/GsService2"))

        do {
            _ = try await portal.sendAuthenticationRequest(parameters: ["o": "init"], anisetteData: anisetteData)
            Issue.record("Expected HTTP \(statusCode) to throw")
        } catch let ServerError.underlyingError(code, _) {
            #expect(code == statusCode)
        }
    }

    @Test func accountInformationIncorrectHasDedicatedError() async throws {
        let server = try LocalHTTPServer { _ in
            .plist(200, [
                "Response": [
                    "Status": [
                        "ec": -20970,
                        "em": "Your account information was entered incorrectly."
                    ]
                ]
            ])
        }
        let baseURL = try await server.start()
        let portal = DeveloperPortal(grandSlamAuthURL: baseURL.appendingPathComponent("grandslam/GsService2"))

        do {
            _ = try await portal.sendAuthenticationRequest(parameters: ["o": "init"], anisetteData: anisetteData)
            Issue.record("Expected -20970 to throw")
        } catch let DeveloperPortalError.accountInformationIncorrect(cause) {
            #expect(cause?.contains("-20970") == true)
            #expect(cause?.contains("before checking the password") == true)
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }
}
