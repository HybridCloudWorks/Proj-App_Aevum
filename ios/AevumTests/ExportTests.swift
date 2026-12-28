import UIKit
import WebKit
import XCTest
@testable import Aevum

@MainActor
final class ExportTests: XCTestCase {
    private var place: URL!

    override func setUp() async throws {
        place = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: place) }

    private let family = Family(id: "f", name: "The Marsh Family", ownerID: "me", ownerName: "Elena", memberIDs: ["me"])
    private let me = Account(id: "me", displayName: "Elena Marsh")

    private func day(_ text: String) -> Date {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))!
    }

    private func photo(_ id: String, _ caption: String = "", on date: String? = nil, of people: [String] = []) -> Photo {
        Photo(
            id: id, caption: caption, personIDs: people, takenAt: date.map(day), addedAt: day("2026-12-01"),
            addedBy: "me", originalPath: "families/f/media/\(id)/original/photo.jpg"
        )
    }

    private func snapshot(_ people: [Person] = [], _ photos: [Photo] = []) -> ArchiveSnapshot {
        ArchiveSnapshot(family: family, madeBy: me, people: people, photos: photos, madeOn: day("2026-12-28"))
    }

    // MARK: Names

    func testEveryPhotoGetsAReadableNameOfItsOwn() {
        let names = snapshot([], [
            photo("a", "At the lake", on: "1962-06-12"),
            photo("b", "at the LAKE", on: "1962-06-12"),
            photo("c", on: "1951-09-01"),
            photo("d", "Who/is: this?\n\"Nobody\" knows..."),
            photo("e"),
            photo("f", "../../etc", on: "1951-09-02"),
            photo("g", String(repeating: "👨‍👩‍👧‍👦", count: 60)),
        ]).items.map(\.file)
        XCTAssertEqual(Array(names.prefix(6)), [
            "Photos/1951/1951-09-01.jpg",
            "Photos/1951/1951-09-02 etc.jpg",
            "Photos/1962/1962-06-12 At the lake.jpg",
            "Photos/1962/1962-06-12 at the LAKE 2.jpg",
            "Photos/Undated/Who is this Nobody knows.jpg",
            "Photos/Undated/Photo.jpg",
        ])
        XCTAssertTrue(names.allSatisfy { $0.split(separator: "/").allSatisfy { $0.utf8.count < 255 } })
        XCTAssertEqual(snapshot().folderName, "Aevum, The Marsh Family, 2026-12-28")
    }

    // MARK: The family tree

    /// Reads the file back the way another program would.
    private func records(in file: FamilyTreeFile) throws -> [[String]] {
        XCTAssertTrue(file.text.hasPrefix("\u{FEFF}0 HEAD\r\n"))
        XCTAssertTrue(file.text.hasSuffix("0 TRLR\r\n"))
        var records: [[String]] = []
        var level = 0
        for line in file.text.dropFirst().components(separatedBy: "\r\n").dropLast() {
            let next = try XCTUnwrap(line.first?.wholeNumberValue, "No level: \(line)")
            XCTAssertLessThanOrEqual(next, level + 1, "A level is skipped before: \(line)")
            XCTAssertLessThan(line.count, 255)
            level = next
            if next == 0 { records.append([line]) } else { records[records.count - 1].append(line) }
        }
        // Whatever is pointed at exists.
        let known = Set(records.compactMap { $0[0].split(separator: " ").dropFirst().first }.filter { $0.hasPrefix("@") })
        for line in records.joined() {
            let words = line.split(separator: " ")
            if words.count == 3, words[2].hasPrefix("@"), words[2].hasSuffix("@"), !words[2].hasPrefix("@@") {
                XCTAssertTrue(known.contains(words[2]), "Points nowhere: \(line)")
            }
        }
        return records
    }

    private func record(of name: String, in records: [[String]]) throws -> [String] {
        try XCTUnwrap(records.first { $0.contains("1 NAME \(name)") && $0[0].hasSuffix("INDI") })
    }

    func testTheTreeKeepsEverybodyAndHowTheyAreRelated() throws {
        var arthur = Person(id: "arthur", name: "Arthur Marsh")
        arthur.birth = PartialDate("1928-03")
        arthur.death = PartialDate("2009")
        arthur.birthPlace = Place(name: "Whitby, England", latitude: 54.486, longitude: -0.613)
        arthur.deathPlace = Place(name: "The farm")
        arthur.events = [LifeEvent(id: "e", title: "Kept bees", date: PartialDate("1950"), place: Place(name: "Hull"))]
        var ines = Person(id: "ines", name: "Ines")
        ines.isDeceased = true
        var david = Person(id: "david", name: "David")
        david.birth = PartialDate("1956-08-21")
        david.parentIDs = ["arthur", "ines", "somebody-removed"]
        var clara = Person(id: "clara", name: "Clara")
        clara.parentIDs = ["ines"]
        arthur.spouseIDs = ["ines"]
        ines.spouseIDs = ["arthur"]
        david.biography = "First line, mail me@home.\n\n" + String(repeating: "word ", count: 90) + "end"

        let file = FamilyTreeFile(snapshot(
            [arthur, ines, david, clara], [photo("p", "With the bees", on: "1962-06-12", of: ["david"]), photo("lost")]
        ), without: ["lost"])
        let records = try records(in: file)

        let first = try record(of: "Arthur Marsh", in: records)
        XCTAssertTrue(first.contains("2 DATE MAR 1928"))
        XCTAssertTrue(first.contains("2 DATE 2009"))
        XCTAssertEqual(
            Array(first.drop { $0 != "1 BIRT" }.prefix(13)),
            [
                "1 BIRT", "2 DATE MAR 1928", "2 PLAC Whitby, England", "3 MAP", "4 LATI N54.48600", "4 LONG W0.61300",
                "1 EVEN", "2 TYPE Kept bees", "2 DATE 1950", "2 PLAC Hull",
                "1 DEAT", "2 DATE 2009", "2 PLAC The farm",
            ]
        )
        XCTAssertTrue(try record(of: "Ines", in: records).contains("1 DEAT Y"))
        XCTAssertTrue(try record(of: "David", in: records).contains("2 DATE 21 AUG 1956"))
        XCTAssertFalse(try record(of: "Clara", in: records).contains { $0.contains("DEAT") })

        // One couple with David, and Ines alone with Clara.
        let couples = records.filter { $0[0].hasSuffix(" FAM") }
        XCTAssertEqual(couples.count, 2)
        XCTAssertEqual(couples.map { $0.filter { $0.contains("HUSB") || $0.contains("WIFE") }.count }.sorted(), [1, 2])
        XCTAssertTrue(couples.allSatisfy { $0.filter { $0.contains("CHIL") }.count == 1 })

        // A long story comes back whole.
        var story = ""
        for line in try record(of: "David", in: records) {
            if line.hasPrefix("1 NOTE ") { story = String(line.dropFirst(7)) }
            if line == "2 CONT" { story += "\n" }
            if line.hasPrefix("2 CONT ") { story += "\n" + line.dropFirst(7) }
            if line.hasPrefix("2 CONC ") { story += line.dropFirst(7) }
            XCTAssertFalse(line.hasPrefix("2 CONC  ") || line.hasSuffix(" "), "A space at a cut gets lost")
        }
        XCTAssertEqual(story.replacingOccurrences(of: "@@", with: "@"), david.biography)

        let pictures = records.filter { $0[0].hasSuffix(" OBJE") }
        XCTAssertEqual(pictures.count, 1, "A photo that wasn't copied isn't promised")
        XCTAssertTrue(pictures[0].contains("1 FILE Photos/1962/1962-06-12 With the bees.jpg"))
        XCTAssertTrue(pictures[0].contains("1 NOTE Taken on 1962-06-12"))
    }

    // MARK: The page

    func testWhatPeopleWroteIsOnlyEverText() {
        var person = Person(id: "p", name: "<script>alert(1)</script>")
        person.biography = "Tom & \"Jerry\" <b>bold</b>"
        let html = ArchivePage(
            snapshot: snapshot([person], [photo("a", "50% off #1?", on: "1962-06-12", of: ["p"]), photo("b", "Gone")]),
            missing: ["b"]
        ).html
        XCTAssertFalse(html.contains("<script"))
        XCTAssertFalse(html.contains("<b>"))
        XCTAssertTrue(html.contains("Tom &amp; &quot;Jerry&quot; &lt;b&gt;bold&lt;/b&gt;"))
        XCTAssertTrue(html.contains("href=\"Photos/1962/1962-06-12%2050%25%20off%20%231.jpg\""))
        XCTAssertTrue(html.contains("couldn't be copied: 1"))
        XCTAssertFalse(html.contains("http"), "The page needs no internet")
    }

    // MARK: The whole export

    private func openSample() async throws -> (DemoBackend, FamilySession) {
        let backend = DemoBackend(signedIn: true, sample: true)
        let family = try XCTUnwrap(backend.allFamilies.value.first)
        // The sizes are what tells a finished copy from half a one.
        for index in backend.allPhotos.value[family.id]!.indices {
            let path = try XCTUnwrap(backend.allPhotos.value[family.id]?[index].originalPath)
            backend.allPhotos.value[family.id]?[index].bytes = try await backend.imageData(at: path).count
        }
        let session = FamilySession(family: family, account: Account(id: family.ownerID, displayName: "Elena"), backend: backend)
        session.start()
        await eventually("the sample is loaded") { session.items.count == 12 && session.people.count == 12 }
        return (backend, session)
    }

    private func files(in folder: URL?) throws -> [String] {
        let folder = try XCTUnwrap(folder)
        let paths = try XCTUnwrap(FileManager.default.subpaths(atPath: folder.path))
        return paths.filter { !URL(filePath: folder.path).appending(path: $0).hasDirectoryPath && $0.contains(".") }.sorted()
    }

    func testAWholeArchiveIsCopied() async throws {
        let (backend, session) = try await openSample()
        defer { session.stop() }
        let exporter = ArchiveExporter(session: session)
        exporter.start(in: place)
        await eventually("it is done", within: 20) { exporter.phase == .done }
        XCTAssertEqual([exporter.copied, exporter.total, exporter.missing.count], [12, 12, 0])

        let folder = try XCTUnwrap(exporter.folder)
        let files = try files(in: folder)
        XCTAssertEqual(files.filter { $0.hasPrefix("Photos/") }.count, 9)
        XCTAssertEqual(files.filter { $0.hasPrefix("Records/") }, [
            "Records/1951-10-03 Ines writes home page 1.jpg", "Records/1951-10-03 Ines writes home page 2.jpg",
        ])
        XCTAssertEqual(files.filter { $0.hasPrefix("Voice stories/") }, ["Voice stories/The winter the bees survived.m4a"])
        XCTAssertEqual(files.filter { $0.hasPrefix("Pictures for the page/") }.count, 11)
        XCTAssertEqual(files.filter { !$0.contains("/") }, ["Family tree.ged", "Start here.html"])
        let bees = try Data(contentsOf: folder.appending(path: "Photos/1962/1962-06-12 Arthur with the bees.jpg"))
        let original = try await backend.imageData(at: "families/demo-family/media/photo-1/original/photo.jpg")
        XCTAssertEqual(bees, original)

        // The same export again finds everything in place.
        let before = backend.imagesHandedOver
        exporter.resume()
        await eventually("it is done again", within: 20) { exporter.phase == .done && exporter.copied == 12 }
        XCTAssertEqual(backend.imagesHandedOver, before, "Nothing is downloaded twice")
        try await photograph(folder)
    }

    func testItGoesOnAfterTheConnectionIsLost() async throws {
        let (backend, session) = try await openSample()
        defer { session.stop() }
        backend.refusesImages = .offline
        let exporter = ArchiveExporter(session: session)
        exporter.start(in: place)
        await eventually("it stops") { exporter.phase == .stopped(.offline) }
        let halfway = try files(in: exporter.folder)
        XCTAssertFalse(halfway.contains("Start here.html"), "Half a copy doesn't look finished")

        backend.refusesImages = nil
        exporter.resume()
        await eventually("it is done", within: 20) { exporter.phase == .done }
        XCTAssertTrue(exporter.missing.isEmpty)
    }

    func testAPhotoThatIsNotWholeIsNamedAndTriedAgain() async throws {
        let (backend, session) = try await openSample()
        defer { session.stop() }
        let real = try XCTUnwrap(session.photos.first { $0.id == "photo-3" }?.bytes)
        let index = try XCTUnwrap(backend.allPhotos.value["demo-family"]?.firstIndex { $0.id == "photo-3" })
        backend.allPhotos.value["demo-family"]?[index].bytes = real + 1
        await eventually("the size is wrong") { session.photos.first { $0.id == "photo-3" }?.bytes == real + 1 }

        let exporter = ArchiveExporter(session: session)
        exporter.start(in: place)
        await eventually("it is done", within: 20) { exporter.phase == .done }
        XCTAssertEqual(exporter.missing, ["photo-3"])
        XCTAssertEqual(try files(in: exporter.folder).filter { $0.hasPrefix("Photos/") }.count, 8)
    }

    func testAFolderThatCantBeWrittenSaysSo() async throws {
        let (_, session) = try await openSample()
        defer { session.stop() }
        let file = place.appending(path: "not-a-folder")
        try Data().write(to: file)
        let exporter = ArchiveExporter(session: session)
        exporter.start(in: file)
        await eventually("it stops") { exporter.phase == .stopped(.exportNotWritten) }
    }

    func testStoppingKeepsWhatIsThere() async throws {
        let (_, session) = try await openSample()
        defer { session.stop() }
        let exporter = ArchiveExporter(session: session)
        exporter.start(in: place)
        exporter.stop()
        await eventually("it stops") { exporter.phase == .ready }
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
    }

    /// Opens the page in a real browser, checks that every picture is found, and
    /// takes a picture of it.
    private func photograph(_ folder: URL) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let browser = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 1400))
        controller.view.addSubview(browser)
        browser.loadFileURL(folder.appending(path: "Start here.html"), allowingReadAccessTo: folder)

        var broken = "nothing loaded"
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(500))
            // Pictures wait until they are scrolled to, so ask for all of them now.
            let script = """
            (() => {
              const all = [...document.images];
              all.forEach((image) => { image.loading = 'eager'; });
              if (!all.length || all.some((image) => !image.complete)) return 'waiting';
              return all.filter((image) => !image.naturalWidth).map((image) => image.src).join(' ');
            })()
            """
            broken = (try? await browser.evaluateJavaScript(script) as? String) ?? "no answer"
            if broken != "waiting", broken != "no answer" { break }
        }
        XCTAssertEqual(broken, "", "Every picture on the page is in the folder")

        if let output = ProcessInfo.processInfo.environment["AEVUM_SCREENSHOTS"] {
            _ = try? await browser.evaluateJavaScript("document.getElementById('ielena').scrollIntoView(); ''")
            try await Task.sleep(for: .seconds(1))
            let picture = try await browser.takeSnapshot(configuration: nil)
            try picture.pngData()?.write(to: URL(filePath: output).appending(path: "12-export-page.png"))
        }
    }
}
