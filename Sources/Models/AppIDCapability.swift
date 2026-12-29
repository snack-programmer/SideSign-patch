//
//  AppIDCapability.swift
//  SideSign
//

import Foundation

public enum AppIDCapability: String, Codable, CaseIterable, Sendable {
    case increasedMemoryLimit = "INCREASED_MEMORY_LIMIT"
    case extendedVirtualAddressing = "EXTENDED_VIRTUAL_ADDRESSING"
    case increasedDebuggingMemoryLimit = "INCREASED_DEBUGGING_MEMORY_LIMIT"

    public static let sideStoreMemoryDefaults: [AppIDCapability] = [
        .increasedMemoryLimit,
        .extendedVirtualAddressing,
        .increasedDebuggingMemoryLimit
    ]
}

public struct AppIDCapabilityResult: Codable, Sendable, Equatable {
    public let capability: String
    public let ok: Bool
    public let error: String

    public init(capability: String, ok: Bool, error: String) {
        self.capability = capability
        self.ok = ok
        self.error = error
    }
}
