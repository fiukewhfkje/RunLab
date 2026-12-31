public struct FTMSConnectionPolicy: Sendable {
    private enum Subscription {
        case inactive, pending, active
    }

    private var subscription = Subscription.inactive
    private var retryUsed = false
    public private(set) var isRecording = false
    public var isSubscribed: Bool { subscription == .active }

    public init() {}

    public mutating func requestSubscription() -> Bool {
        guard subscription == .inactive else { return false }
        subscription = .pending
        return true
    }

    public mutating func confirmSubscription() {
        guard subscription == .pending else { return }
        subscription = .active
    }

    public mutating func beginRecording() { isRecording = true }
    public mutating func endRecording() { isRecording = false }

    public mutating func disconnectAndShouldRetry(receivedData: Bool) -> Bool {
        defer { subscription = .inactive }
        guard isRecording, isSubscribed, receivedData, !retryUsed else { return false }
        retryUsed = true
        return true
    }
}
