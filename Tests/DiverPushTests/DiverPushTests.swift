import Foundation
import XCTest
@testable import DiverPush
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Answers `status` with `body` and keeps every request it saw.
final class Recording: @unchecked Sendable {
    private(set) var requests: [URLRequest] = []
    let status: Int
    let body: String

    init(status: Int = 204, body: String = "") {
        self.status = status
        self.body = body
    }

    var transport: DiverPush.Transport {
        { [self] request in
            requests.append(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
    }

    var only: URLRequest {
        XCTAssertEqual(requests.count, 1)
        return requests[0]
    }

    var sentJSON: Any? {
        only.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) }
    }
}

func push(_ server: Recording, key: String = "pk_test") throws -> DiverPush {
    try DiverPush(appKey: key, orgId: "org-1", appId: "app-1", transport: server.transport)
}

final class KeyTests: XCTestCase {
    func testMustBeThePublicOne() {
        XCTAssertThrowsError(try push(Recording(), key: "dk_secret")) { error in
            XCTAssertEqual(error as? DiverPushError, .notAnAppKey)
        }
        XCTAssertNoThrow(try push(Recording(), key: "pk_fine"))
    }

    func testIsPresentedAsABearerTokenOnEveryCall() async throws {
        let server = Recording()
        try await push(server).unregister(externalId: "u1")
        XCTAssertEqual(server.only.value(forHTTPHeaderField: "Authorization"), "Bearer pk_test")
    }
}

final class RegisterTests: XCTestCase {
    func testPostsOneTokenEntryInTheServersShape() async throws {
        let server = Recording()
        try await push(server).register(externalId: "u1", token: "fcm-token", platform: .ios, tags: ["pro", "da"])
        let request = server.only
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://api.usediver.com/organizations/org-1/apps/app-1/push/tokens")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let json = server.sentJSON as? [String: [[String: Any]]]
        let entry = json?["tokens"]?.first
        XCTAssertEqual(entry?["externalId"] as? String, "u1")
        XCTAssertEqual(entry?["token"] as? String, "fcm-token")
        XCTAssertEqual(entry?["platform"] as? String, "ios")
        XCTAssertEqual(entry?["tags"] as? [String], ["pro", "da"])
    }

    func testNamesTheBuildsPlatformWhenNoneIsGiven() async throws {
        let server = Recording()
        let registering = Task { try await push(server).register(externalId: "u1", token: "t") }
        if let current = DiverPushPlatform.current {
            try await registering.value
            let entry = (server.sentJSON as? [String: [[String: Any]]])?["tokens"]?.first
            XCTAssertEqual(entry?["platform"] as? String, current.rawValue)
        } else {
            // Linux, where Diver sends to no transport: refused rather than misnamed.
            do {
                try await registering.value
                XCTFail("expected unknownPlatform")
            } catch {
                XCTAssertEqual(error as? DiverPushError, .unknownPlatform)
            }
            XCTAssertTrue(server.requests.isEmpty)
        }
    }

    func testHonoursAnotherBaseURL() async throws {
        let server = Recording()
        let push = try DiverPush(
            appKey: "pk_test", orgId: "o", appId: "a",
            baseURL: URL(string: "https://api-dev.usediver.com")!, transport: server.transport
        )
        try await push.register(externalId: "u1", token: "t", platform: .ios)
        XCTAssertEqual(server.only.url?.absoluteString, "https://api-dev.usediver.com/organizations/o/apps/a/push/tokens")
    }

    func testSurfacesTheServersRefusalWithItsSentence() async throws {
        let server = Recording(status: 403, body: "An app key can only register push tokens and report opens.")
        do {
            try await push(server).register(externalId: "u1", token: "t", platform: .ios)
            XCTFail("expected a refusal")
        } catch let DiverPushError.refused(statusCode, message) {
            XCTAssertEqual(statusCode, 403)
            XCTAssertTrue(message.contains("app key"))
        }
    }
}

final class UnregisterTests: XCTestCase {
    func testDeletesTheTokenByExternalIdEscaped() async throws {
        let server = Recording()
        try await push(server).unregister(externalId: "user one/two")
        XCTAssertEqual(server.only.httpMethod, "DELETE")
        // absoluteString, since URL.path answers the segment decoded.
        XCTAssertEqual(
            server.only.url?.absoluteString,
            "https://api.usediver.com/organizations/org-1/apps/app-1/push/tokens/user%20one%2Ftwo"
        )
        XCTAssertNil(server.only.httpBody)
    }

    func testIsQuietAboutATokenThatWasNeverRegistered() async throws {
        let server = Recording(status: 404, body: "No such token")
        try await push(server).unregister(externalId: "ghost")
    }
}

final class ReportOpenTests: XCTestCase {
    func testPostsTheExternalIdToTheCampaign() async throws {
        let server = Recording()
        try await push(server).reportOpen(campaignId: "c1", externalId: "u1")
        XCTAssertTrue(server.only.url!.path.hasSuffix("/push/campaigns/c1/opens"))
        XCTAssertEqual(server.sentJSON as? [String: String], ["externalId": "u1"])
    }

    func testThrowsForACampaignThatWasNeverSent() async throws {
        let server = Recording(status: 409, body: "That campaign has not been sent")
        do {
            try await push(server).reportOpen(campaignId: "c1", externalId: "u1")
            XCTFail("expected a refusal")
        } catch let DiverPushError.refused(statusCode, _) {
            XCTAssertEqual(statusCode, 409)
        }
    }
}

final class CampaignTapTests: XCTestCase {
    func testReadsTheCampaignAndItsLink() {
        let tap = DiverCampaignTap.parse(["campaignId": "c1", "uri": "shop://sale", "aps": ["alert": "Sale"]])
        XCTAssertEqual(tap, DiverCampaignTap(campaignId: "c1", uri: URL(string: "shop://sale")))
    }

    func testIsNilForANotificationThatIsNotACampaign() {
        XCTAssertNil(DiverCampaignTap.parse(["uri": "shop://sale"]))
        XCTAssertNil(DiverCampaignTap.parse(["campaignId": ""]))
        XCTAssertNil(DiverCampaignTap.parse([:]))
        // The link-delivery protocol Diver's own app speaks is not a campaign either.
        XCTAssertNil(DiverCampaignTap.parse(["version": "1", "uri": "diver://x"]))
    }

    func testKeepsTheCampaignWhenTheLinkIsMissingOrUnreadable() {
        XCTAssertNil(DiverCampaignTap.parse(["campaignId": "c1"])?.uri)
        XCTAssertNil(DiverCampaignTap.parse(["campaignId": "c1", "uri": ""])?.uri)
        XCTAssertNil(DiverCampaignTap.parse(["campaignId": "c1", "uri": 42])?.uri)
        XCTAssertEqual(DiverCampaignTap.parse(["campaignId": "c1", "uri": 42])?.campaignId, "c1")
    }
}

final class HandleTapTests: XCTestCase {
    func testReportsTheOpenAndAnswersTheLink() async throws {
        let server = Recording()
        let uri = try await push(server).handleTap(["campaignId": "c1", "uri": "shop://sale"], externalId: "u1")
        XCTAssertEqual(uri, URL(string: "shop://sale"))
        XCTAssertTrue(server.only.url!.path.hasSuffix("/campaigns/c1/opens"))
    }

    func testLeavesAnotherSendersNotificationAlone() async throws {
        let server = Recording()
        let uri = try await push(server).handleTap(["foo": "bar"], externalId: "u1")
        XCTAssertNil(uri)
        XCTAssertTrue(server.requests.isEmpty)
    }

    func testStillAnswersTheLinkWhenTheReportFailsAndSaysSo() async throws {
        let server = Recording(status: 500, body: "boom")
        let seen = Seen()
        let uri = try await push(server).handleTap(
            ["campaignId": "c1", "uri": "shop://sale"], externalId: "u1",
            onError: { seen.record($0) }
        )
        XCTAssertEqual(uri, URL(string: "shop://sale"))
        XCTAssertEqual(seen.error as? DiverPushError, .refused(statusCode: 500, message: "boom"))
    }

    func testAnswersNilForACampaignThatJustOpensTheApp() async throws {
        let server = Recording()
        let uri = try await push(server).handleTap(["campaignId": "c1"], externalId: "u1")
        XCTAssertNil(uri)
        XCTAssertEqual(server.requests.count, 1)
    }
}

/// A box for the error `onError` hands over, which a `@Sendable` closure cannot write to a local.
final class Seen: @unchecked Sendable {
    private(set) var error: Error?
    func record(_ error: Error) { self.error = error }
}
