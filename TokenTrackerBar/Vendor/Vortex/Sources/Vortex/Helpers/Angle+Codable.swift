//
//  Angle+Codable.swift
//  Vortex
// https://www.github.com/twostraws/Vortex
// See LICENSE for license information.
//

import SwiftUI

/// Store the radians value of Angle for decoding/encoding.
///
/// `@retroactive` only exists in Swift 5.10+ (Xcode 15.4+). This vendored copy
/// keeps the attribute on newer toolchains while still compiling with Swift
/// 5.9 (Xcode 15.2), where Angle has no competing Codable conformance so the
/// plain extension is equivalent.
#if compiler(>=5.10)
extension Angle: @retroactive Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self = try Angle(radians: container.decode(Double.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(self.radians)
    }
}
#else
extension Angle: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self = try Angle(radians: container.decode(Double.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(self.radians)
    }
}
#endif
