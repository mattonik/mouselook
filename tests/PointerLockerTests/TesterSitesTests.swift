import XCTest
@testable import PointerLocker

final class TesterSitesTests: XCTestCase {
    func testEverySiteIsAnHTTPSURL() {
        XCTAssertEqual(TesterSites.all.count, 5)
        for site in TesterSites.all {
            XCTAssertEqual(site.url.scheme, "https", site.title)
            XCTAssertNotNil(site.url.host, site.title)
        }
    }
}
