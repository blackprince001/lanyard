import Foundation
import IOKit.ps

struct Power: Equatable {
    var percent: Int
    var pluggedIn: Bool
    var charging: Bool
    /// Minutes to empty, or to full while charging. nil while macOS is still working it out.
    var minutes: Int?
    var isLow: Bool { percent <= 20 && !pluggedIn }
}

@MainActor
enum PowerSource {
    private static var changed: (() -> Void)?

    /// macOS says when the battery changes, so there's nothing to poll.
    static func watch(_ action: @escaping () -> Void) {
        changed = action
        guard let source = IOPSNotificationCreateRunLoopSource({ _ in MainActor.assumeIsolated { PowerSource.changed?() } }, nil)?
            .takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    /// nil on a Mac with no battery.
    static func current() -> Power? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let full = d[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let minutes = d[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int ?? -1
            return Power(percent: now * 100 / full, pluggedIn: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                         charging: charging, minutes: minutes > 0 ? minutes : nil)
        }
        return nil
    }
}
