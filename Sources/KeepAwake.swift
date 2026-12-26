import Foundation

struct PowerSnapshot {
    var onBattery = false
    var batteryPercent = 100
    var lidClosed = false
    var hasExternalDisplay = false
    var overheating = false

    /// Lid closed with no other screen: nobody is looking, and normally the Mac would be asleep.
    var headless: Bool { lidClosed && !hasExternalDisplay }
}

/// What KeepAwake needs from macOS (see MacPower); tests swap in a fake.
@MainActor
protocol PowerSystem: AnyObject {
    func snapshot() -> PowerSnapshot
    func setSystemAwake(_ on: Bool)
    func setDisplayAwake(_ on: Bool)
    var lidRuleInstalled: Bool { get }
    func installLidRule() throws
    var isSleepDisabled: Bool { get }
    /// Turns all sleep (including lid-close sleep) off or back on. Returns whether it worked.
    func setSleepDisabled(_ on: Bool) -> Bool
    func sleepDisplay()
    func sleepMac()
}

/// A "keep awake" session: optional end time, optional display-on and lid-closed modes.
@MainActor
final class KeepAwake: ObservableObject {
    /// Session lengths in minutes; 0 = until turned off.
    static let durations = [30, 60, 120, 300, 0]
    static let minimumBattery = 20

    @Published private(set) var isActive = false { didSet { if isActive != oldValue { onActiveChange?(isActive) } } }
    @Published private(set) var endsAt: Date?
    @Published private(set) var minutesLeft = 0
    @Published private(set) var duration: Int
    @Published private(set) var keepsDisplayOn: Bool
    @Published private(set) var worksWithLidClosed: Bool
    @Published var message: String?

    var onActiveChange: ((Bool) -> Void)?

    private let power: PowerSystem
    private let defaults: UserDefaults
    private let now: () -> Date
    private var timer: Timer?
    private var wasHeadless = false

    /// We turned lid sleep off and must turn it back on. Persisted, so a launch after a crash or
    /// power loss can still undo it.
    private var ownsSleepOverride: Bool {
        get { defaults.bool(forKey: "ownsSleepOverride") }
        set { defaults.set(newValue, forKey: "ownsSleepOverride") }
    }

    init(power: PowerSystem, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.power = power
        self.defaults = defaults
        self.now = now
        duration = defaults.object(forKey: "keepAwakeMinutes") as? Int ?? 0
        keepsDisplayOn = defaults.bool(forKey: "keepsDisplayOn")
        worksWithLidClosed = defaults.bool(forKey: "worksWithLidClosed")
        releaseSleepOverride()
    }

    // MARK: Actions

    func start(minutes: Int? = nil) {
        message = nil
        if let minutes {
            duration = minutes
            defaults.set(minutes, forKey: "keepAwakeMinutes")
        }
        guard !batteryTooLow(power.snapshot()) else {
            message = L("Battery is below %@%%. Plug in to keep the Mac awake.", String(Self.minimumBattery))
            return
        }
        endsAt = duration > 0 ? now().addingTimeInterval(Double(duration) * 60) : nil
        isActive = true
        wasHeadless = false
        sync()
        timer?.invalidate()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop(because reason: String? = nil) {
        let wasOverriding = ownsSleepOverride
        end()
        if let reason, message == nil { message = reason }
        // The lid-close event is long gone, so finish the sleep it would have caused.
        if wasOverriding, !ownsSleepOverride, power.snapshot().headless { power.sleepMac() }
    }

    /// Ends the session and restores lid sleep, without putting the Mac to sleep (used on quit).
    func end() {
        timer?.invalidate()
        timer = nil
        endsAt = nil
        isActive = false
        message = nil
        sync()
    }

    func setKeepsDisplayOn(_ on: Bool) {
        keepsDisplayOn = on
        defaults.set(on, forKey: "keepsDisplayOn")
        sync()
    }

    func setWorksWithLidClosed(_ on: Bool) {
        message = nil
        if on, !power.lidRuleInstalled {
            do { try power.installLidRule() } catch {
                message = error.localizedDescription
                return
            }
        }
        saveWorksWithLidClosed(on)
        sync()
    }

    /// Runs every 2 seconds during a session.
    func tick() {
        guard isActive else { return }
        let state = power.snapshot()
        if let endsAt, now() >= endsAt {
            stop()
        } else if batteryTooLow(state) {
            stop(because: L("Stopped: battery fell below %@%%.", String(Self.minimumBattery)))
        } else if state.headless, state.overheating, ownsSleepOverride {
            stop(because: L("Stopped: the Mac got too hot with the lid closed."))
        } else {
            sync()
        }
    }

    // MARK: Applying state

    private func sync() {
        let state = power.snapshot()
        power.setSystemAwake(isActive)
        power.setDisplayAwake(isActive && keepsDisplayOn && !state.headless)

        if isActive, worksWithLidClosed {
            takeSleepOverride()
        } else {
            releaseSleepOverride()
        }

        // With lid sleep off macOS may leave the session unlocked behind the lid; turning the
        // display off applies the user's own "require password" setting.
        if isActive, worksWithLidClosed, state.headless, !wasHeadless { power.sleepDisplay() }
        wasHeadless = state.headless

        let left = endsAt.map { max(Int(($0.timeIntervalSince(now()) / 60).rounded(.up)), 0) } ?? 0
        if left != minutesLeft { minutesLeft = left }
    }

    private func takeSleepOverride() {
        // Already off: either ours, or someone else's setting that we must not undo later.
        guard !power.isSleepDisabled else { return }
        ownsSleepOverride = true
        if !power.setSleepDisabled(true) {
            ownsSleepOverride = false
            saveWorksWithLidClosed(false)
            message = L("Couldn't turn off lid-close sleep. Turn the option on again to retry.")
        }
    }

    private func releaseSleepOverride() {
        guard ownsSleepOverride else { return }
        if power.setSleepDisabled(false) {
            ownsSleepOverride = false
        } else {
            message = L("Couldn't turn lid-close sleep back on. Run in Terminal: %@", "sudo pmset -a disablesleep 0")
        }
    }

    private func saveWorksWithLidClosed(_ on: Bool) {
        worksWithLidClosed = on
        defaults.set(on, forKey: "worksWithLidClosed")
    }

    private func batteryTooLow(_ state: PowerSnapshot) -> Bool {
        state.onBattery && state.batteryPercent < Self.minimumBattery
    }
}
