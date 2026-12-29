import UIKit
import XCTest
@testable import Aevum

final class RecordTests: XCTestCase {
    private func page(_ id: String, _ record: String, _ number: Int, title: String = "", added: TimeInterval = 0) -> Photo {
        Photo(
            id: id, caption: title, story: number == 1 ? "Dear Mother" : "", personIDs: ["ines"],
            record: RecordPage(recordID: record, kind: .letter, number: number),
            addedAt: Date(timeIntervalSince1970: added), addedBy: "me", originalPath: "x/photo.jpg"
        )
    }

    func testPagesComeTogetherInOrder() {
        let photo = Photo(id: "photo", addedAt: Date(), addedBy: "me", originalPath: "x")
        let records = FamilyRecord.gather([page("b", "one", 2), photo, page("c", "two", 1, title: "From Hull", added: 9), page("a", "one", 1)])
        XCTAssertEqual(records.map(\.id), ["two", "one"])
        XCTAssertEqual(records.map(\.title), ["From Hull", "Letter"])
        XCTAssertEqual(records.last?.pages.map(\.id), ["a", "b"])
        XCTAssertEqual(records.last?.text, "Dear Mother")
    }

    func testAnEditReachesEveryPageAndTheTextOnlyTheFirst() throws {
        let record = try XCTUnwrap(FamilyRecord.gather([page("a", "one", 1), page("b", "one", 2)]).first)
        let same = PhotoDraft(personIDs: ["ines"], story: "Dear Mother")
        XCTAssertEqual(record.changed(to: same, kind: .letter), [])
        XCTAssertEqual(record.changed(to: PhotoDraft(personIDs: ["ines"], story: "Dear Father"), kind: .letter).map(\.id), ["a"])
        let changed = record.changed(to: PhotoDraft(personIDs: ["ines", "arthur"], caption: "Home", story: "Dear Mother"), kind: .other)
        XCTAssertEqual(changed.map(\.caption), ["Home", "Home"])
        XCTAssertEqual(changed.map(\.story), ["Dear Mother", ""])
        XCTAssertEqual(changed.map(\.record?.kind), [.other, .other])
    }

    func testSearchReadsRecords() {
        let records = FamilyRecord.gather([page("a", "one", 1), page("b", "one", 2)])
        let graph = FamilyGraph([])
        XCTAssertEqual(ArchiveSearch("mother").results(in: graph, [], records).records.map(\.id), ["one"])
        XCTAssertEqual(ArchiveSearch("letter").results(in: graph, [], records).records.map(\.id), ["one"])
        XCTAssertTrue(ArchiveSearch("bees").results(in: graph, [], records).isEmpty)
    }

    @MainActor
    func testARecordIsAddedPageByPageAndIsNotAPhoto() async throws {
        let me = Account(id: "me", displayName: "Me")
        let backend = DemoBackend()
        try await backend.createFamily(named: "Marsh", by: me)
        let session = FamilySession(family: try XCTUnwrap(backend.allFamilies.value.first), account: me, backend: backend)
        session.start()
        defer { session.stop() }
        await session.addRecord([try smallPhoto(), try smallPhoto()], PhotoDraft(caption: "Census", story: "Line 4"), kind: .census)
        await eventually("both pages are there") { session.records.first?.pages.count == 2 }
        XCTAssertEqual(session.records.first?.pages.map(\.story), ["Line 4", ""])
        XCTAssertTrue(session.photos.isEmpty)
        XCTAssertEqual(session.items.count, 2)
    }
}
