@testable import G2Core
@testable import G2EditorCore
import XCTest

final class ModuleDescriptionsTests: XCTestCase {
    func testEveryModuleHasAShortDescription() {
        XCTAssertEqual(Set(ModuleDescriptions.byTypeID.keys), Set(ModuleDatabase.all.map(\.id)))
        for (id, text) in ModuleDescriptions.byTypeID {
            let words = text.split(separator: " ").count
            XCTAssertLessThanOrEqual(words, ModuleDescriptions.maxWords, "typ \(id)")
            XCTAssertTrue(text.hasSuffix("."), "typ \(id)")
        }
    }
}

final class G2ManualIndexTests: XCTestCase {
    private let cover = "NORD MODULAR G2 V1.4x\n:\nTable of contents"
    private var bookmarks: [String] {
        ["13. Module reference"] + ModuleDatabase.all
            .filter { !G2ManualIndex.undescribedTypeIDs.contains($0.id) }.map { $0.shortName.uppercased() }
    }

    func testFindsEveryDescribedModule() throws {
        let index = try XCTUnwrap(G2ManualIndex(openingText: cover, bookmarks: bookmarks))
        for module in ModuleDatabase.all {
            let found = index.bookmark(for: module).map { bookmarks[$0] }
            XCTAssertEqual(found, G2ManualIndex.undescribedTypeIDs.contains(module.id)
                ? nil : module.shortName.uppercased())
        }
    }

    func testRejectsOlderEditionsAndOtherFiles() {
        XCTAssertNil(G2ManualIndex(openingText: "NORD MODULAR G2 V1.3x", bookmarks: bookmarks))
        XCTAssertNil(G2ManualIndex(openingText: cover, bookmarks: Array(bookmarks.dropLast())))
        XCTAssertNil(G2ManualIndex(openingText: cover, bookmarks: []))
    }
}
