import Foundation
import XCTest
@testable import PatoCore

final class PersistenceTests: XCTestCase {
    func testPersonalDataIsRestoredOnlyForItsAccount() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }

        let owner = UUID()
        let other = UUID()
        let date = Date(timeIntervalSince1970: 1000)
        let reminder = PrivateReminder(title: "Preparar sorpresa", date: date)
        let data = PersonalData(reminders: [reminder], cycle: CycleSettings(), periodLogs: [PeriodLog(start: date)])
        try PersonalDataStore(directory: directory).save(data, for: owner)

        let reopened = PersonalDataStore(directory: directory)
        XCTAssertEqual(try reopened.load(for: owner), data)
        XCTAssertNil(try reopened.load(for: other))

        let empty = PersonalData(reminders: [], cycle: CycleSettings(), periodLogs: [])
        try reopened.save(empty, for: owner)
        XCTAssertEqual(try reopened.load(for: owner), empty)
    }

    func testAcknowledgementKeepsAnEditMadeWhileTheUploadWasInFlight() throws {
        let id = UUID()
        let now = Date(timeIntervalSince1970: 1000)
        var store = ItemStore()
        store.put("Primera edición", id: id, kind: .specialDate, now: now)
        let sent = try XCTUnwrap(store.dirtyRecords.first)
        store.put("Segunda edición", id: id, kind: .specialDate, now: now)
        var accepted = sent
        accepted.revision = 1
        store.acknowledge(sent, server: accepted, applied: true)
        XCTAssertEqual(store.get(String.self, id: id), "Segunda edición")
        XCTAssertEqual(store.dirtyRecords.first?.revision, 1)
    }

    func testConflictAcceptsTheServerVersionEvenWithAnOlderClock() throws {
        let id = UUID()
        var store = ItemStore()
        let early = Date(timeIntervalSince1970: 1000)
        store.put("Borrador atrasado", id: id, kind: .specialDate, now: early.addingTimeInterval(100))
        let draft = try XCTUnwrap(store.dirtyRecords.first)
        var server = ItemStore()
        server.put("La hora confirmada", id: id, kind: .specialDate, now: early)
        var confirmed = try XCTUnwrap(server.dirtyRecords.first)
        confirmed.revision = 2
        store.acknowledge(draft, server: confirmed, applied: false)
        XCTAssertEqual(store.get(String.self, id: id), "La hora confirmada")
        XCTAssertTrue(store.dirtyRecords.isEmpty)
    }
}
