// Magic Mouse battery level, from the IORegistry (same source as the Bluetooth menu).

import Foundation
import IOKit

struct MouseBattery: Equatable {
    var name: String
    var percent: Int
}

enum Battery {
    // Magic Mouse product IDs: original, Magic Mouse 2, USB-C.
    private static let mouseIDs: Set<Int> = [0x030D, 0x0269, 0x0323]

    static func read() -> MouseBattery? {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &iter) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iter) }
        while case let svc = IOIteratorNext(iter), svc != 0 {
            defer { IOObjectRelease(svc) }
            func prop(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(svc, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard let pct = prop("BatteryPercent") as? Int else { continue }
            let name = prop("Product") as? String ?? "Magic Mouse"
            let pid = prop("ProductID") as? Int ?? 0
            if mouseIDs.contains(pid) || name.localizedCaseInsensitiveContains("mouse") {
                return MouseBattery(name: name, percent: pct)
            }
        }
        return nil
    }
}
