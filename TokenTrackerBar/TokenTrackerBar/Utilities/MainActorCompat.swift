import Foundation

/// Back-deployable stand-in for `MainActor.assumeIsolated` (macOS 14+).
///
/// Every call site is an AppKit callback that already runs on the main thread
/// (NotificationCenter with `queue: .main`, `Timer` scheduled on the main run
/// loop, or NSView geometry notifications). Xcode 15.2 shipped before the
/// stdlib added `assumeIsolated`, so the closure is erased to a plain function
/// and invoked synchronously after asserting the thread precondition. On
/// toolchains that have `assumeIsolated` this still behaves identically: the
/// body runs inline, never hopping actors, so a run-loop restart between
/// callbacks cannot leave two chains alive.
enum MainActorCompat {
    @inline(__always)
    static func assumeIsolated<T>(
        _ operation: @MainActor () throws -> T,
        file: StaticString = #fileID,
        line: UInt = #line
    ) rethrows -> T {
        precondition(
            Thread.isMainThread,
            "MainActorCompat.assumeIsolated requires the main thread",
            file: file,
            line: line
        )
        typealias PlainOperation = () throws -> T
        // Erase the actor isolation annotation; the thread precondition above
        // already proved we are on the main actor's thread.
        return try withoutActuallyEscaping(operation) { operation in
            let plain = unsafeBitCast(operation, to: PlainOperation.self)
            return try plain()
        }
    }
}
