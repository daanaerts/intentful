import Foundation

/// A source of "now" the engine reads from. Injectable so tests can advance
/// time deterministically instead of sleeping.
public protocol Clock: AnyObject {
    var now: Date { get }
}

/// Real wall-clock time. Used by the app + CLI.
public final class SystemClock: Clock {
    public init() {}
    public var now: Date { Date() }
}

/// Test/demo clock you can move forward by hand.
public final class ManualClock: Clock {
    public var now: Date
    public init(_ start: Date) { self.now = start }
    public func advance(by interval: TimeInterval) { now = now.addingTimeInterval(interval) }
    public func advance(minutes: Double) { advance(by: minutes * 60) }
}
