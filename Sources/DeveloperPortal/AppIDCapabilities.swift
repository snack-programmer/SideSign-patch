//
//  AppIDCapabilities.swift
//  SideSign
//

import Foundation

public extension DeveloperPortal {

    func capabilityURL(for appID: AppID) -> URL {
        servicesBaseURL.appendingPathComponent("bundleIds/\(appID.identifier)")
    }

    func capabilityRequestBody(capability: AppIDCapability, appID: AppID, team: Team) throws -> Data {
        let body: [String: Any] = [
            "data": [
                "id": appID.identifier,
                "type": "bundleIds",
                "attributes": [
                    "hasExclusiveManagedCapabilities": false,
                    "teamId": team.identifier,
                    "bundleType": "bundle",
                    "identifier": appID.bundleIdentifier,
                    "seedId": team.identifier,
                    "name": appID.name
                ],
                "relationships": [
                    "bundleIdCapabilities": [
                        "data": [
                            [
                                "type": "bundleIdCapabilities",
                                "attributes": [
                                    "settings": [Any](),
                                    "enabled": true
                                ],
                                "relationships": [
                                    "capability": [
                                        "data": [
                                            "id": capability.rawValue,
                                            "type": "capabilities"
                                        ]
                                    ]
                                ]
                            ] as [String: Any]
                        ]
                    ]
                ]
            ] as [String: Any]
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }

    func summarizeCapabilityError(statusCode: Int, body: String) -> String {
        if let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
           let errors = json["errors"] as? [[String: Any]] {
            let messages = errors.compactMap { error -> String? in
                (error["detail"] as? String) ?? (error["title"] as? String)
            }
            if !messages.isEmpty {
                return messages.joined(separator: "; ")
            }
        }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "Apple returned HTTP \(statusCode)."
        }
        return "HTTP \(statusCode): \(String(trimmed.prefix(200)))"
    }

    func enableAppIDCapabilities(_ capabilities: [AppIDCapability],
                                 for appID: AppID,
                                 team: Team,
                                 session apiSession: Session) async throws -> [AppIDCapabilityResult] {
        guard !appID.identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DeveloperPortalError.invalidParameters(cause: "App ID identifier is empty")
        }
        guard !team.identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DeveloperPortalError.invalidParameters(cause: "Team identifier is empty")
        }

        let url = capabilityURL(for: appID)
        var results: [AppIDCapabilityResult] = []

        for capability in capabilities {
            debugLog("[SideSign] enableAppIDCapabilities capability=\(capability.rawValue) appId=\(appID.identifier) team=\(team.identifier)")

            var request = URLRequest(url: url)
            request.httpMethod = "PATCH"
            request.httpBody = try capabilityRequestBody(capability: capability, appID: appID, team: team)

            let h = customHeaders
            let a = apiSession.anisetteData
            let headers: [String: String] = [
                "Content-Type": "application/vnd.api+json",
                "Accept": "application/vnd.api+json",
                "Accept-Language": "en-us",
                "User-Agent": h.developerServices.userAgent,
                "X-Apple-App-Info": h.grandSlam.authApp,
                "X-Xcode-Version": apiSession.xcodeVersion,
                "X-Apple-I-Identity-Id": apiSession.dsid,
                "X-Apple-GS-Token": apiSession.authToken,
                "X-Apple-I-MD-M": a.machineID,
                "X-Apple-I-MD": a.oneTimePassword,
                "X-Apple-I-MD-LU": a.localUserID,
                "X-Apple-I-MD-RINFO": a.routingInfo,
                "X-Mme-Device-Id": a.deviceID,
                "X-MMe-Client-Info": a.clientInfo,
                "X-Apple-I-Client-Time": a.clientTime,
                "X-Apple-Locale": a.locale,
                "X-Apple-I-Locale": a.locale,
                "X-Apple-I-TimeZone": a.timeZone
            ]
            headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }

            do {
                let (data, response) = try await self.session.data(for: request)
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                if (200...299).contains(statusCode) {
                    debugLog("[SideSign] enableAppIDCapabilities capability=\(capability.rawValue) appId=\(appID.identifier) ok=true status=\(statusCode)")
                    results.append(AppIDCapabilityResult(capability: capability.rawValue, ok: true, error: ""))
                } else {
                    let body = String(data: data, encoding: .utf8) ?? ""
                    let message = summarizeCapabilityError(statusCode: statusCode, body: body)
                    debugLog("[SideSign] enableAppIDCapabilities capability=\(capability.rawValue) appId=\(appID.identifier) ok=false status=\(statusCode) error=\(message)")
                    results.append(AppIDCapabilityResult(capability: capability.rawValue, ok: false, error: message))
                }
            } catch {
                debugLog("[SideSign] enableAppIDCapabilities capability=\(capability.rawValue) appId=\(appID.identifier) ok=false networkError=\(error.localizedDescription)")
                results.append(AppIDCapabilityResult(capability: capability.rawValue, ok: false, error: "request failed: \(error.localizedDescription)"))
            }
        }

        return results
    }
}
