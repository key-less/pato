import Foundation

public struct PrivateReminder: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let date: Date

    public init(id: UUID = UUID(), title: String, date: Date) {
        self.id = id
        self.title = title
        self.date = date
    }
}

/// These values stay on this device, independently of couple membership.
public struct PersonalData: Codable, Equatable, Sendable {
    public var reminders: [PrivateReminder]
    public var cycle: CycleSettings
    public var periodLogs: [PeriodLog]

    public init(reminders: [PrivateReminder], cycle: CycleSettings, periodLogs: [PeriodLog]) {
        self.reminders = reminders
        self.cycle = cycle
        self.periodLogs = periodLogs
    }
}

public struct PersonalDataStore {
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func save(_ data: PersonalData, for account: UUID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoded = try PatoJSON.encoder.encode(data)
        #if os(iOS)
        try encoded.write(to: file(for: account), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try encoded.write(to: file(for: account), options: .atomic)
        #endif
    }

    public func load(for account: UUID) throws -> PersonalData? {
        do {
            return try PatoJSON.decoder.decode(PersonalData.self, from: Data(contentsOf: file(for: account)))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    private func file(for account: UUID) -> URL {
        directory.appendingPathComponent(account.uuidString, isDirectory: false).appendingPathExtension("json")
    }
}
