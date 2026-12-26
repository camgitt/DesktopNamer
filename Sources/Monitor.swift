import Foundation

// Notifications sometimes arrive before the WindowServer snapshot changes.
// Read immediately, then check again over the next few frames. A low-rate
// fallback also catches missing notifications and silent Space reordering.
@MainActor
final class SpaceMonitor: NSObject {
    private let read: () -> [Display]
    private let publish: ([Display]) -> Void
    private var previous: [Display]?
    private var fallback: Timer?
    private var retry: Timer?
    private let delays = [0.025, 0.040, 0.065]
    private var next = 0

    init(read: @escaping () -> [Display], publish: @escaping ([Display]) -> Void) {
        self.read = read
        self.publish = publish
    }

    func start() {
        guard fallback == nil else { return }
        let timer = Timer(timeInterval: 0.20, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        fallback = timer
        refresh()
    }

    func stop() {
        fallback?.invalidate()
        fallback = nil
        retry?.invalidate()
        retry = nil
    }

    func refresh(force: Bool = false) {
        let result = read()
        guard force || result != previous else { return }
        previous = result
        publish(result)
    }

    func changed(force: Bool = false) {
        retry?.invalidate()
        next = 0
        refresh(force: force)
        scheduleRetry()
    }

    private func scheduleRetry() {
        guard next < delays.count else { return }
        let timer = Timer(timeInterval: delays[next], target: self, selector: #selector(recheck), userInfo: nil, repeats: false)
        next += 1
        RunLoop.main.add(timer, forMode: .common)
        retry = timer
    }

    @objc private func recheck(_ timer: Timer) {
        guard timer === retry else { return }
        refresh()
        scheduleRetry()
    }

    @objc private func tick(_ timer: Timer) { refresh() }
}
