public struct FTMSConnectionPolicy: Sendable {
    private enum Subscription {
        case inactive, pending, active
    }

    private var subscription = Subscription.inactive
    private var retryUsed = false
    public private(set) var isRecording = false
    public var isSubscribed: Bool { subscription == .active }

    public private(set) var idleDeadline: ContinuousClock.Instant?

    public init() {}

    public mutating func requestSubscription() -> Bool {
        guard subscription == .inactive else { return false }
        subscription = .pending
        return true
    }

    public mutating func confirmSubscription(now: ContinuousClock.Instant = .now) {
        guard subscription == .pending else { return }
        subscription = .active
        resetIdleDeadline(now: now)
    }

    public mutating func beginRecording() {
        isRecording = true
        idleDeadline = nil
    }

    public mutating func endRecording(now: ContinuousClock.Instant = .now) {
        isRecording = false
        resetIdleDeadline(now: now)
    }

    public mutating func resetIdleDeadline(now: ContinuousClock.Instant = .now) {
        guard isSubscribed, !isRecording else { return }
        idleDeadline = now.advanced(by: .seconds(300))
    }

    public mutating func disconnectAndShouldRetry(receivedData: Bool) -> Bool {
        idleDeadline = nil
        defer { subscription = .inactive }
        guard isRecording, isSubscribed, receivedData, !retryUsed else { return false }
        retryUsed = true
        return true
    }
}
