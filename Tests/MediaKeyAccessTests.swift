import AppKit

extension NookTests {
    static func testMediaKeyAccess() {
        var state = MediaKeyAccess.Status.blocked
        var requests = 0, settings = 0, restarts = 0
        func makeAccess() -> MediaKeyAccess {
            MediaKeyAccess(status: { state }, request: { requests += 1; return false },
                           openSettings: { settings += 1 }, granted: { restarts += 1 })
        }
        let access = makeAccess()
        precondition(!access.watching && !access.authorize() && access.watching)
        for _ in 0..<100 { precondition(!access.authorize()) }
        precondition(requests == 1 && settings == 1 && restarts == 0)
        access.check(now: .infinity)
        precondition(!access.watching && restarts == 0)
        state = .needsRestart
        access.check()
        access.check()
        precondition(restarts == 1 && !access.watching)
        state = .ready
        precondition(access.authorize() && requests == 1 && settings == 1 && restarts == 1)
        state = .blocked
        precondition(!access.authorize() && requests == 1 && settings == 2)
        state = .ready
        access.check()
        precondition(restarts == 2 && !access.watching && access.authorize())
        state = .blocked
        precondition(!access.authorize())
        access.cancel()
        state = .ready
        access.check()
        precondition(restarts == 2 && !access.watching && access.authorize())
        let instant = MediaKeyAccess(status: { .blocked }, request: { true },
                                     openSettings: { preconditionFailure() }, granted: { restarts += 1 })
        precondition(!instant.authorize() && restarts == 3 && !instant.watching)
        weak var released: MediaKeyAccess?
        state = .blocked
        autoreleasepool {
            let temporary = makeAccess()
            released = temporary
            precondition(!temporary.authorize() && temporary.watching)
        }
        precondition(released == nil)
        print("PASS — media keys permission, rapid clicks, delayed grant, restart, revocation and watcher release")
    }
}
