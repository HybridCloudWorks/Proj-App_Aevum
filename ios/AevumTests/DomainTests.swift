import XCTest
@testable import Aevum

final class PartialDateTests: XCTestCase {
    func testKeepsOnlyWhatIsKnown() {
        for text in ["1931", "1931-05", "1931-05-12"] {
            XCTAssertEqual(PartialDate(text)?.storageText, text)
        }
        XCTAssertEqual(PartialDate("1931-05-12")?.day, 12)
        XCTAssertNil(PartialDate("1931")?.month)
    }

    func testRejectsWhatIsNotADate() {
        for text in ["", "31", "1931-13", "1931-00", "1931-02-30", "1900-02-29", "1931-5", "1931-05-12-01", "19x1", "-931", "around 1931"] {
            XCTAssertNil(PartialDate(text), text)
        }
        XCTAssertNotNil(PartialDate("2000-02-29"))
        XCTAssertNil(PartialDate(year: 1931, month: nil, day: 4))
    }

    func testSortsUnknownPartsFirst() throws {
        let dates = try ["1931-05-12", "1931", "1930-12", "1931-05"].map { try XCTUnwrap(PartialDate($0)) }
        XCTAssertEqual(dates.sorted().map(\.storageText), ["1930-12", "1931", "1931-05", "1931-05-12"])
    }

    func testShowsAYearWithoutGrouping() {
        XCTAssertEqual(PartialDate("1931")?.displayText, "1931")
        XCTAssertTrue(PartialDate("1931-05")?.displayText.contains("1931") == true)
    }

    func testTypedDates() {
        var entry = DateEntry()
        XCTAssertTrue(entry.isValid)
        XCTAssertNil(entry.date)
        entry.month = 2
        XCTAssertFalse(entry.isValid, "A month without a year means nothing")
        entry.year = "1931"
        entry.day = 30
        XCTAssertFalse(entry.isValid)
        entry.day = 28
        XCTAssertEqual(entry.date?.storageText, "1931-02-28")
        entry.year = "9000"
        XCTAssertFalse(entry.isValid, "Nobody was born in the future")
    }
}

final class InvitationCodeTests: XCTestCase {
    func testRandomCodesAreValidAndDiffer() {
        let codes = Set((0..<200).map { _ in InvitationCode.random().rawValue })
        XCTAssertEqual(codes.count, 200)
        for code in codes {
            XCTAssertNotNil(code.wholeMatch(of: /[0-9A-HJKMNP-TV-Z]{16}/), "Must match firestore.rules")
        }
    }

    func testFindsTheCodeInWhateverWasPasted() {
        let code = InvitationCode(rawValue: "7KQ2M9XWT4HB6RNP")!
        XCTAssertEqual(code.displayText, "7KQ2-M9XW-T4HB-6RNP")
        let invitation = Invitation(
            code: code, familyID: "f", familyName: "The O'Neill-Lloyd family 2026", role: .viewer,
            createdBy: "o", expiresAt: Date()
        )
        for text in [code.rawValue, code.displayText, "  7kq2 m9xw t4hb 6rnp\n", invitation.message] {
            XCTAssertEqual(InvitationCode(pastedText: text), code, text)
        }
    }

    func testForgivesLettersThatLookLikeNumbers() {
        XCTAssertEqual(InvitationCode(pastedText: "OIL0-1111-2222-3333")?.rawValue, "0110111122223333")
    }

    func testRejectsEverythingElse() {
        for text in ["", "hello", "7KQ2-M9XW-T4HB", "7KQ2M9XWT4HB6RNPX", "7KQ2-M9XW-T4HB-6RN!"] {
            XCTAssertNil(InvitationCode(pastedText: text), text)
        }
    }
}

final class PhotoGridTests: XCTestCase {
    func testColumnsFitTheScreen() {
        XCTAssertEqual(PhotoGrid.columns(width: 320, isRegular: false), 3)
        XCTAssertEqual(PhotoGrid.columns(width: 402, isRegular: false), 3)
    }

    func testAWideGridHasAnEvenNumberOfColumns() {
        // An open iPhone Duo folds down its middle, which must not cross a photo.
        for width in stride(from: 600.0, through: 1400, by: 25) {
            XCTAssertTrue(PhotoGrid.columns(width: width, isRegular: true).isMultiple(of: 2), "\(width)")
        }
    }
}

final class PersonTests: XCTestCase {
    func testLifeSpanAndInitials() {
        var person = Person(name: "Ana María de la Cruz")
        XCTAssertNil(person.lifeSpan)
        XCTAssertEqual(person.initials, "AC")
        person.birth = PartialDate("1931-05")
        XCTAssertEqual(person.lifeSpan, "Born 1931")
        person.death = PartialDate("2004")
        XCTAssertEqual(person.lifeSpan, "1931 to 2004")
        XCTAssertTrue(person.hasDied)
        XCTAssertEqual(Person(name: "").initials, "")
        XCTAssertEqual(Person(name: "Cher").initials, "C")
    }
}
