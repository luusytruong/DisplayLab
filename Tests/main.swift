// Plain executable (no XCTest: the Command Line Tools don't ship it). Run with scripts/test.sh.
import Foundation

@MainActor
final class FakePower: PowerSystem {
    var state = PowerSnapshot()
    var systemAwake = false, displayAwake = false
    var lidRuleInstalled = true, isSleepDisabled = false
    var installFails = false, commandFails = false
    var displaySleeps = 0, macSleeps = 0, installs = 0

    func snapshot() -> PowerSnapshot { state }
    func setSystemAwake(_ on: Bool) { systemAwake = on }
    func setDisplayAwake(_ on: Bool) { displayAwake = on }
    func installLidRule() throws {
        installs += 1
        if installFails { throw OverrideInstaller.Failure(errorDescription: "cancelled") }
        lidRuleInstalled = true
    }
    func setSleepDisabled(_ on: Bool) -> Bool {
        if commandFails { return false }
        isSleepDisabled = on
        return true
    }
    func sleepDisplay() { displaySleeps += 1 }
    func sleepMac() { macSleeps += 1 }
}

@MainActor var failures = 0
@MainActor func check(_ ok: Bool, _ what: String) {
    print(ok ? "  ok   " : "  FAIL ", what)
    if !ok { failures += 1 }
}

@MainActor func scenario(_ name: String, _ body: (FakePower, UserDefaults, @escaping () -> KeepAwake) -> Void) {
    print(name)
    let suite = "DisplayLabTests"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    let power = FakePower()
    body(power, defaults, { KeepAwake(power: power, defaults: defaults, now: { clock }) })
    defaults.removePersistentDomain(forName: suite)
}
nonisolated(unsafe) var clock = Date(timeIntervalSince1970: 1_000_000)

func output(_ path: String, _ arguments: String...) -> String {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardOutput = pipe
    process.standardError = pipe
    try! process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

MainActor.assumeIsolated {
    scenario("on and off") { power, _, make in
        let k = make()
        var icon: [Bool] = []
        k.onActiveChange = { icon.append($0) }
        k.start(minutes: 0)
        check(k.isActive && power.systemAwake && !power.displayAwake, "system awake, display may turn off")
        check(!power.isSleepDisabled, "lid sleep untouched by default")
        k.setKeepsDisplayOn(true)
        check(power.displayAwake, "display option applies to a running session")
        k.stop()
        check(!k.isActive && !power.systemAwake && !power.displayAwake, "everything released")
        check(icon == [true, false], "icon told about each change")
        check(power.macSleeps == 0, "stopping with the lid open doesn't sleep the Mac")
    }
    scenario("timer") { _, _, make in
        let k = make()
        k.start(minutes: 60)
        check(k.minutesLeft == 60, "60 minutes left")
        clock += 59 * 60
        k.tick()
        check(k.isActive && k.minutesLeft == 1, "still on with 1 minute left")
        clock += 60
        k.tick()
        check(!k.isActive, "off at the end time")
        check(make().duration == 60, "length remembered")
    }
    scenario("low battery") { power, _, make in
        let k = make()
        power.state.onBattery = true
        power.state.batteryPercent = 20
        k.start(minutes: 0)
        k.tick()
        check(k.isActive, "20% is still allowed")
        power.state.batteryPercent = 19
        k.tick()
        check(!k.isActive && k.message != nil, "stops at 19% and says why")
        k.start()
        check(!k.isActive && k.message != nil, "won't start at 19% on battery")
        power.state.onBattery = false
        k.start()
        check(k.isActive && k.message == nil, "starts when plugged in")
        k.stop()
    }
    scenario("lid closed") { power, _, make in
        let k = make()
        k.setKeepsDisplayOn(true)
        k.setWorksWithLidClosed(true)
        check(!power.isSleepDisabled, "nothing changes until a session starts")
        k.start(minutes: 30)
        check(power.isSleepDisabled, "lid sleep off during the session")
        power.state.lidClosed = true
        k.tick(); k.tick()
        check(k.isActive && power.displaySleeps == 1 && !power.displayAwake, "display turned off once")
        power.state.lidClosed = false
        k.tick()
        check(power.displayAwake, "display kept on again after opening")
        power.state.lidClosed = true
        clock += 31 * 60
        k.tick()
        check(!k.isActive && !power.isSleepDisabled && power.macSleeps == 1, "timer restores lid sleep, then sleeps")
    }
    scenario("lid closed, external display") { power, _, make in
        let k = make()
        k.setKeepsDisplayOn(true)
        k.setWorksWithLidClosed(true)
        power.state.lidClosed = true
        power.state.hasExternalDisplay = true
        k.start(minutes: 0)
        k.tick()
        check(power.displaySleeps == 0 && power.displayAwake, "external display stays on")
        k.stop()
        check(power.macSleeps == 0 && !power.isSleepDisabled, "Mac in use is not put to sleep")
    }
    scenario("overheating") { power, _, make in
        let k = make()
        k.setWorksWithLidClosed(true)
        k.start(minutes: 0)
        power.state.overheating = true
        k.tick()
        check(k.isActive, "lid open: keeps going")
        power.state.lidClosed = true
        k.tick()
        check(!k.isActive && !power.isSleepDisabled && k.message != nil, "lid closed: stops")
    }
    scenario("permission and failures") { power, _, make in
        let k = make()
        power.lidRuleInstalled = false
        power.installFails = true
        k.setWorksWithLidClosed(true)
        check(!k.worksWithLidClosed && k.message == "cancelled", "cancelled prompt leaves the option off")
        power.installFails = false
        k.setWorksWithLidClosed(true)
        k.setWorksWithLidClosed(false)
        k.setWorksWithLidClosed(true)
        check(k.worksWithLidClosed && power.installs == 2, "asks once, then never again")
        power.commandFails = true
        k.start(minutes: 0)
        check(k.isActive && !k.worksWithLidClosed && k.message != nil, "failed command: option off, plain session goes on")
        k.stop()
    }
    scenario("restoring") { power, defaults, make in
        let crashed = make()
        crashed.setWorksWithLidClosed(true)
        crashed.start(minutes: 0)
        _ = make()
        check(!power.isSleepDisabled && !defaults.bool(forKey: "ownsSleepOverride"), "next launch undoes a leftover override")
        crashed.end()

        power.isSleepDisabled = true
        let k = make()
        k.start(minutes: 0)
        k.stop()
        check(power.isSleepDisabled, "someone else's setting is left alone")
    }

    print("real macOS")
    let mac = MacPower()
    let mine = { output("/usr/bin/pmset", "-g", "assertions").split(separator: "\n").filter { $0.contains("DisplayLab keep awake") && $0.contains("pid \(getpid())(") } }
    mac.setSystemAwake(true)
    mac.setDisplayAwake(true)
    check(mine().contains { $0.contains("PreventUserIdleSystemSleep") }, "system assertion visible in pmset")
    check(mine().contains { $0.contains("PreventUserIdleDisplaySleep") }, "display assertion visible in pmset")
    mac.setSystemAwake(false)
    mac.setDisplayAwake(false)
    check(mine().isEmpty, "both released")
    let state = mac.snapshot()
    print("       snapshot:", state)
    let batt = output("/usr/bin/pmset", "-g", "batt")
    if batt.contains("%") {
        check(batt.contains("\(state.batteryPercent)%"), "battery level matches pmset")
    } else {
        print("  SKIP  battery level (this Mac has no battery)")
    }
    check(batt.contains("'Battery Power'") == state.onBattery, "power source matches pmset")
    let rule = FileManager.default.temporaryDirectory.appendingPathComponent("displaylab-rule-\(getpid())")
    try! MacPower.rule(uid: getuid()).write(to: rule, atomically: true, encoding: .utf8)
    check(output("/usr/sbin/visudo", "-cf", rule.path).contains("parsed OK"), "sudoers rule is valid")
    try? FileManager.default.removeItem(at: rule)

    // Only once the user has granted permission in the app; otherwise say so instead of passing silently.
    if mac.lidRuleInstalled, !mac.isSleepDisabled {
        let settled = { (want: Bool) in
            for _ in 0..<30 where mac.isSleepDisabled != want { usleep(100_000) }
            return mac.isSleepDisabled == want
        }
        check(mac.setSleepDisabled(true) && settled(true), "lid sleep really off")
        check(mac.setSleepDisabled(false) && settled(false), "lid sleep really back on")
    } else {
        print("  SKIP  real lid-sleep switch (permission not granted yet, or a session is running)")
    }

    print(failures == 0 ? "All passed" : "\(failures) FAILED")
    exit(failures == 0 ? 0 : 1)
}
