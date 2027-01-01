import Observation

/// Something the core changes by itself. It is read again each time the core says that it is another one.
@MainActor @Observable
final class Watched<Value> {
    private(set) var value: Value
    @ObservationIgnored private let read: () -> Value
    /// Ends with this.
    @ObservationIgnored private var subscription: Subscription?

    init(_ read: @escaping () -> Value, subscribe: (any Listener) -> Subscription) {
        self.read = read
        let teller = Teller()
        // Before it is read for the first time, so that nothing is missed in between.
        let subscription = subscribe(teller)
        value = read()
        self.subscription = subscription
        teller.tell = { [weak self] in self?.value = read() }
    }
}

/// Brings what the core says on any thread to the main one.
@MainActor
private final class Teller: Listener {
    var tell: (() -> Void)?

    nonisolated func changed() {
        Task { @MainActor in tell?() }
    }
}
