import Foundation
import Testing
@testable import SideSign

@Suite("Saved identity")
struct SavedIdentityTests {
    let home = URL(string: "https://home.example")!
    let twin = URL(string: "https://twin.example")!
    let v1 = URL(string: "https://v1.example")!

    private let refused = AnisetteError.badServerResponse(statusCode: -1, payload: "-45061")
    private let down = AnisetteError.badServerResponse(statusCode: 502, payload: "")
    private let missing = AnisetteError.badServerResponse(statusCode: 404, payload: "")

    private func run(_ others: [URL], answer: (URL, Int) -> Error?) async -> (asked: [URL], server: URL?, error: Error?) {
        var asked: [URL] = []
        do {
            let result = try await SavedIdentity.fetch(home: home, others: others, retryDelay: 0) { url -> Bool in
                asked.append(url)
                if let error = answer(url, asked.count) { throw error }
                return true
            }
            return (asked, result.server, nil)
        } catch {
            return (asked, nil, error)
        }
    }

    @Test func homeIsAskedFirstAndOnlyOnce() async {
        let r = await run([twin, home]) { _, _ in nil }
        #expect(r.asked == [home])
        #expect(r.server == home)
    }

    @Test func homeGetsASecondChanceWhenItDoesNotAnswer() async {
        let r = await run([twin]) { _, count in count == 1 ? self.down : nil }
        #expect(r.asked == [home, home])
        #expect(r.server == home)
    }

    @Test func anotherServerStandsIn() async {
        let r = await run([v1, twin, home]) { url, _ in url == self.twin ? nil : (url == self.home ? self.down : self.missing) }
        #expect(r.asked == [home, home, v1, twin])
        #expect(r.server == twin)
    }

    @Test func lastServers404DoesNotHideThatHomeIsDown() async {
        let r = await run([twin, v1]) { url, _ in url == self.home ? self.down : (url == self.v1 ? self.missing : self.refused) }
        let error = r.error as? SavedIdentityError
        #expect(error?.needsSignIn == true)
        #expect(error?.server == home)
        #expect(error?.localizedDescription.contains("home.example") == true)
        #expect(error?.localizedDescription.contains("404") == false)
    }

    @Test func homeThatRefusesIsNotAskedTwice() async {
        let r = await run([twin]) { _, _ in self.refused }
        #expect(r.asked == [home, twin])
        #expect((r.error as? SavedIdentityError)?.needsSignIn == true)
    }

    @Test func noConnectionNeverAsksForASignIn() async {
        let r = await run([twin]) { _, _ in URLError(.notConnectedToInternet) }
        #expect((r.error as? SavedIdentityError)?.needsSignIn == false)
    }

    @Test func refusalsAreLimited() async {
        let many = (0..<20).map { URL(string: "https://s\($0).example")! }
        let r = await run(many) { url, _ in url == self.home ? self.down : self.refused }
        #expect(r.asked.count == 2 + SavedIdentity.refusalLimit)
    }

    @Test func cancelStops() async {
        let r = await Task { () -> (asked: [URL], server: URL?, error: Error?) in
            withUnsafeCurrentTask { $0?.cancel() }
            return await self.run([twin]) { _, _ in self.down }
        }.value
        #expect(r.asked.isEmpty)
        #expect(r.error is CancellationError)
    }
}
