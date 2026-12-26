import CoreGraphics
import Foundation
import IOKit.ps
import IOKit.pwr_mgt

/// KeepAwake's connection to macOS: IOKit power assertions for idle sleep, and
/// `pmset disablesleep` (root only) for the one thing assertions can't stop: closing the lid.
@MainActor
final class MacPower: PowerSystem {
    private var systemAssertion: IOPMAssertionID?
    private var displayAssertion: IOPMAssertionID?
    private var watchdog: Process?
    private var watchdogInput: Pipe?

    /// Lets this user run exactly these two commands as root without a password, so a session can
    /// end on its own (timer, low battery) while nobody is there to type one.
    private let rulePath = "/etc/sudoers.d/displaylab-\(getuid())"
    static func rule(uid: uid_t) -> String {
        "#\(uid) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1\n"
    }

    // MARK: State

    func snapshot() -> PowerSnapshot {
        var state = PowerSnapshot()
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        for source in sources {
            guard let battery = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  battery[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            state.onBattery = battery[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue
            state.batteryPercent = battery[kIOPSCurrentCapacityKey] as? Int ?? 100
        }
        state.lidClosed = rootDomainFlag("AppleClamshellState")
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        state.hasExternalDisplay = ids.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
        state.overheating = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        return state
    }

    var isSleepDisabled: Bool { rootDomainFlag("SleepDisabled") }

    private func rootDomainFlag(_ key: String) -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, key as CFString, nil, 0)?.takeRetainedValue() as? Bool ?? false
    }

    // MARK: Idle sleep

    func setSystemAwake(_ on: Bool) {
        set(&systemAssertion, kIOPMAssertPreventUserIdleSystemSleep, on)
    }

    func setDisplayAwake(_ on: Bool) {
        set(&displayAssertion, kIOPMAssertPreventUserIdleDisplaySleep, on)
    }

    private func set(_ assertion: inout IOPMAssertionID?, _ type: String, _ on: Bool) {
        if on, assertion == nil {
            var id = IOPMAssertionID(0)
            if IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "DisplayLab keep awake" as CFString, &id) == kIOReturnSuccess {
                assertion = id
            }
        } else if !on, let id = assertion {
            IOPMAssertionRelease(id)
            assertion = nil
        }
    }

    // MARK: Lid sleep

    var lidRuleInstalled: Bool { FileManager.default.fileExists(atPath: rulePath) }

    func installLidRule() throws {
        // Checked by visudo before it goes live: a broken sudoers file would break sudo. The temp
        // file is in a root-only folder, and sudo skips names containing a dot.
        let temp = "/etc/sudoers.d/.displaylab.tmp"
        let shell = "mkdir -p /etc/sudoers.d"
            + " && printf %s '\(Data(Self.rule(uid: getuid()).utf8).base64EncodedString())' | /usr/bin/base64 -D -o \(temp)"
            + " && chown root:wheel \(temp) && chmod 440 \(temp)"
            + " && /usr/sbin/visudo -cf \(temp) && mv -f \(temp) \(rulePath)"
        let prompt = L("DisplayLab needs permission once to turn lid-close sleep off and on.")
        var error: NSDictionary?
        NSAppleScript(source: "do shell script \"\(shell)\" with prompt \"\(prompt)\" with administrator privileges")?
            .executeAndReturnError(&error)
        if let error {
            let text = (error[NSAppleScript.errorMessage] as? String) ?? ""
            let cancelled = (error[NSAppleScript.errorNumber] as? Int) == -128
            throw OverrideInstaller.Failure(errorDescription: cancelled
                ? L("The admin password prompt was cancelled.")
                : L("Couldn't set up lid-closed mode. %@", text))
        }
    }

    func setSleepDisabled(_ on: Bool) -> Bool {
        // Guard first, so there is no moment where lid sleep is off with nobody to restore it.
        if on { startWatchdog() }
        let done = run("/usr/bin/sudo", "-n", "/usr/bin/pmset", "-a", "disablesleep", on ? "1" : "0")
        if on != done { stopWatchdog() }  // turned off, or failed to turn on
        return done
    }

    /// A tiny shell that blocks reading a pipe only this app holds open. However the app dies
    /// (crash, kill -9), the pipe closes and the shell turns lid sleep back on.
    private func startWatchdog() {
        guard watchdog == nil else { return }
        let input = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "read -r _; /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 0"]
        process.standardInput = input
        guard (try? process.run()) != nil else { return }
        watchdog = process
        watchdogInput = input
    }

    private func stopWatchdog() {
        watchdog?.terminate()
        watchdog = nil
        watchdogInput = nil
    }

    func sleepDisplay() { _ = run("/usr/bin/pmset", "displaysleepnow") }
    func sleepMac() { _ = run("/usr/bin/pmset", "sleepnow") }

    private func run(_ path: String, _ arguments: String...) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
