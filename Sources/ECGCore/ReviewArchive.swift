import CryptoKit
import Foundation

public struct ReviewArchive: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public static func key(for data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public func load(for key: String) throws -> ReviewSession? {
        let url = location(for: key)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let session = try JSONDecoder().decode(ReviewSession.self, from: Data(contentsOf: url))
        guard (1...ReviewSession.schemaVersion).contains(session.version) else {
            throw CocoaError(.fileReadUnknown)
        }
        return session
    }

    public func save(_ session: ReviewSession, for key: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(session)
        try data.write(to: location(for: key), options: .atomic)
    }

    private func location(for key: String) -> URL {
        directory.appendingPathComponent(key + ".json")
    }
}
