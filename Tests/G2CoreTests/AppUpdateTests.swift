import Foundation
@testable import G2EditorCore
import XCTest

final class AppUpdateTests: XCTestCase {
    private func version(_ text: String) -> AppVersion {
        AppVersion(text)!
    }

    func testVersionsCompareNumberByNumber() {
        XCTAssertLessThan(version("0.9"), version("0.10"))
        XCTAssertLessThan(version("0.1.0"), version("0.1.1"))
        XCTAssertLessThan(version("0.1.9"), version("1.0"))
        XCTAssertEqual(version("0.1"), version("0.1.0"))
        XCTAssertFalse(version("0.1.0") < version("0.1"))
    }

    func testReleaseTagsAreRead() {
        XCTAssertEqual(version("v0.1.2"), version("0.1.2"))
        XCTAssertEqual(version("v0.2.0-beta"), version("0.2"))
        XCTAssertNil(AppVersion("beta"))
        XCTAssertNil(AppVersion(""))
        XCTAssertNil(AppVersion("0..1"))
    }

    func testOfferSkipsCurrentAndSkippedVersions() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com"))
        let release = AppRelease(version: version("0.1.2"), notes: "", pageURL: url)
        XCTAssertEqual(UpdateCheck.offer(release, current: version("0.1.1"), skipped: nil), release)
        XCTAssertNil(UpdateCheck.offer(release, current: version("0.1.2"), skipped: nil))
        XCTAssertNil(UpdateCheck.offer(release, current: version("0.2"), skipped: nil))
        XCTAssertNil(UpdateCheck.offer(release, current: version("0.1.1"), skipped: version("0.1.2")))
        // Pominięta była starsza — nowsze wydanie znów się pokazuje.
        XCTAssertEqual(UpdateCheck.offer(release, current: version("0.1.0"), skipped: version("0.1.1")), release)
    }

    func testCheckIsDueOncePerDay() {
        let now = Date()
        XCTAssertTrue(UpdateCheck.isDue(lastChecked: nil, now: now))
        XCTAssertFalse(UpdateCheck.isDue(lastChecked: now.addingTimeInterval(-3600), now: now))
        XCTAssertTrue(UpdateCheck.isDue(lastChecked: now.addingTimeInterval(-UpdateCheck.interval), now: now))
    }

    func testNewestReleaseIsPickedFromGitHubList() {
        let json = """
        [
          {"tag_name": "v0.3.0", "body": "draft", "html_url": "https://github.com/r/3", "draft": true},
          {"tag_name": "v0.1.1", "body": "older", "html_url": "https://github.com/r/1", "draft": false},
          {"tag_name": "v0.2.0-beta", "body": "- Fixed cables", "html_url": "https://github.com/r/2",
           "draft": false, "prerelease": true},
          {"tag_name": "nightly", "body": null, "html_url": "https://github.com/r/n", "draft": false}
        ]
        """
        guard case let .found(release) = UpdateCheck.newest(fromReleasesJSON: Data(json.utf8)) else {
            return XCTFail("expected a release")
        }
        XCTAssertEqual(release.version, version("0.2"))
        XCTAssertEqual(release.notes, "- Fixed cables")
        XCTAssertEqual(release.pageURL.absoluteString, "https://github.com/r/2")
    }

    /// Download pobiera sam plik DMG, a nie otwiera strony wydania (zgłoszenie użytkownika
    /// 2026-10-22: na stronie DMG ginie pod „Assets”).
    func testDownloadPointsAtTheDMGAsset() {
        let json = """
        [
          {"tag_name": "v0.1.2", "body": "", "html_url": "https://github.com/r/2", "draft": false,
           "assets": [
             {"name": "notes.txt", "browser_download_url": "https://github.com/r/download/notes.txt"},
             {"name": "Cube-G2-Editor-0.1.2-beta.dmg",
              "browser_download_url": "https://github.com/r/download/Cube-G2-Editor-0.1.2-beta.dmg"}
           ]},
          {"tag_name": "v0.1.1", "body": "", "html_url": "https://github.com/r/1", "draft": false}
        ]
        """
        guard case let .found(release) = UpdateCheck.newest(fromReleasesJSON: Data(json.utf8)) else {
            return XCTFail("expected a release")
        }
        XCTAssertEqual(release.downloadURL.absoluteString,
                       "https://github.com/r/download/Cube-G2-Editor-0.1.2-beta.dmg")

        // Wydanie bez DMG (jeszcze się wgrywa) — zostaje strona wydania.
        let withoutDMG = #"[{"tag_name": "v0.1.3", "body": "", "html_url": "https://github.com/r/3", "assets": []}]"#
        guard case let .found(pending) = UpdateCheck.newest(fromReleasesJSON: Data(withoutDMG.utf8)) else {
            return XCTFail("expected a release")
        }
        XCTAssertEqual(pending.downloadURL.absoluteString, "https://github.com/r/3")
    }

    func testEmptyAndBrokenResponses() {
        XCTAssertEqual(UpdateCheck.newest(fromReleasesJSON: Data("[]".utf8)), .noReleases)
        XCTAssertEqual(UpdateCheck.newest(fromReleasesJSON: Data(#"{"message": "Not Found"}"#.utf8)), .failed)
    }

    // MARK: - Ogłoszenia

    func testAnnouncementIsReadFromTheNewsFile() throws {
        let json = """
        {"id": "survey", "title": "Survey", "text": "Two minutes.", "button": "Open",
         "url": "https://example.com/form", "until": "2027-01-31"}
        """
        guard case let .found(news) = AnnouncementCheck.parse(Data(json.utf8)) else {
            return XCTFail("expected an announcement")
        }
        XCTAssertEqual(news.title, "Survey")
        XCTAssertEqual(try XCTUnwrap(news.link).title, "Open")
        // Zapamiętane w ustawieniach wraca takie samo.
        XCTAssertEqual(try JSONDecoder().decode(Announcement.self, from: JSONEncoder().encode(news)), news)
    }

    func testEmptyNewsFileClearsAndABrokenOneIsIgnored() {
        XCTAssertEqual(AnnouncementCheck.parse(Data("{}".utf8)), .empty)
        // Strona logowania hotelowego wifi, literówka w pliku, brak tytułu.
        XCTAssertEqual(AnnouncementCheck.parse(Data("<html></html>".utf8)), .failed)
        XCTAssertEqual(AnnouncementCheck.parse(Data("{\"id\": \"a\",}x".utf8)), .failed)
        XCTAssertEqual(AnnouncementCheck.parse(Data("{\"id\": \"a\"}".utf8)), .failed)
    }

    func testAnnouncementButtonOpensOnlyHttps() {
        func news(_ url: String?, button: String? = "Open") -> Announcement {
            Announcement(id: "a", title: "T", text: "", button: button, url: url.flatMap(URL.init))
        }
        XCTAssertNotNil(news("https://example.com").link)
        XCTAssertNil(news("http://example.com").link)
        XCTAssertNil(news("file:///Applications").link)
        XCTAssertNil(news(nil).link)
        XCTAssertNil(news("https://example.com", button: nil).link)
    }

    func testAnnouncementLastsThroughItsLastDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Warsaw"))
        func at(_ month: Int, _ day: Int, _ hour: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour)))
        }
        let news = Announcement(id: "a", title: "T", text: "", until: "2027-01-31")
        XCTAssertTrue(try news.isCurrent(now: at(1, 31, 23), calendar: calendar))
        XCTAssertFalse(try news.isCurrent(now: at(2, 1, 0), calendar: calendar))
        XCTAssertTrue(try Announcement(id: "a", title: "T", text: "").isCurrent(now: at(12, 1, 0)))
    }
}
