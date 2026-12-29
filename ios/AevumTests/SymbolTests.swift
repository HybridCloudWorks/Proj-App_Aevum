import UIKit
import XCTest

/// A misspelled symbol is no error anywhere: the button just has no picture.
final class SymbolTests: XCTestCase {
    func testEverySymbolExists() throws {
        // A simulator can read the sources it was built from.
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Aevum")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        try XCTSkipIf(files.isEmpty, "The sources are not here.")
        let pattern = try Regex<(Substring, Substring)>("(?:systemImage|systemName): \"([^\"\\\\]+)\"")
        var names: Set<String> = []
        for file in files {
            for match in try String(contentsOf: file, encoding: .utf8).matches(of: pattern) { names.insert(String(match.1)) }
        }
        XCTAssertGreaterThan(names.count, 10)
        XCTAssertEqual(names.filter { UIImage(systemName: $0) == nil }.sorted(), [])
    }
}
