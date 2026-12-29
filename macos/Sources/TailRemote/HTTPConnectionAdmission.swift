import Foundation
import os

/// One process-wide budget for all default HTTP listeners, including LAN
/// listener replacements. Excess connections are rejected, never queued.
final class HTTPConnectionAdmission: @unchecked Sendable {
    static let shared = HTTPConnectionAdmission(capacity: 64)
    let capacity: Int
    private struct State {
        var active = 0
        var rejected = 0
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(capacity: Int) {
        precondition(capacity > 0)
        self.capacity = capacity
    }

    var activeCount: Int { state.withLock { $0.active } }
    var rejectedCount: Int { state.withLock { $0.rejected } }

    private func acquire() -> Lease? {
        let accepted = state.withLock { state -> Bool in
            guard state.active < capacity else {
                state.rejected &+= 1
                return false
            }
            state.active += 1
            return true
        }
        guard accepted else { return nil }
        return Lease { [self] in state.withLock { $0.active -= 1 } }
    }

    /// Explicit release and deinit may race; the budget is returned once.
    final class Lease: @unchecked Sendable {
        private let released = OSAllocatedUnfairLock(initialState: false)
        private let finish: @Sendable () -> Void

        init(finish: @escaping @Sendable () -> Void) { self.finish = finish }
        func release() {
            let first = released.withLock { released -> Bool in
                guard !released else { return false }
                released = true
                return true
            }
            if first { finish() }
        }
        deinit { release() }
    }

    /// Tracks reservations before their actor handoff as well as serving and
    /// cancelling connections. Stopping one listener drains only its scope.
    final class Scope: @unchecked Sendable {
        private let admission: HTTPConnectionAdmission
        private let closed = OSAllocatedUnfairLock(initialState: false)
        private let group = DispatchGroup()

        init(_ admission: HTTPConnectionAdmission) { self.admission = admission }

        func acquire() -> Lease? {
            closed.withLock { closed in
                guard !closed, let lease = admission.acquire() else { return nil }
                group.enter()
                let group = self.group
                return Lease {
                    lease.release()
                    group.leave()
                }
            }
        }

        func close() { closed.withLock { $0 = true } }

        func waitUntilEmpty() async {
            await withCheckedContinuation { continuation in
                group.notify(queue: .global(qos: .userInitiated)) { continuation.resume() }
            }
        }
    }
}
