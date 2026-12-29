import Foundation
import IOKit.ps

/// pmset can print a blank name for a Bluetooth accessory whose original
/// power-source dictionary still has the full Unicode name.
struct AccessoryPower {
    private typealias CopySources = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?
    // Optional IOKit entry point. Keep the named pmset fallback on systems
    // without the accessory selector (kIOPSSourceForAccessories).
    private static let copySources: CopySources? = {
        guard let framework = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let symbol = dlsym(framework, "IOPSCopyPowerSourcesByType") else { return nil }
        return unsafeBitCast(symbol, to: CopySources.self)
    }()

    static func read() -> AccessoryPower {
        guard let info = copySources?(4)?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [AnyObject] else {
            return AccessoryPower([])
        }
        return AccessoryPower(sources.compactMap {
            IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any]
        })
    }

    private var levels = [String: Int]()
    private var ambiguous = Set<String>()

    init(_ sources: [[String: Any]]) {
        var seen = Set<String>()
        for source in sources {
            guard source[kIOPSTypeKey] as? String == "Accessory Source",
                  source[kIOPSTransportTypeKey] as? String == "Bluetooth",
                  source[kIOPSIsPresentKey] as? Bool == true,
                  let name = source[kIOPSNameKey] as? String, !name.isEmpty else { continue }
            let part = (source["Part Identifier"] as? String)?.lowercased()
            guard part == nil || part == "single" || part == "main" else { continue }
            guard seen.insert(name).inserted else {
                ambiguous.insert(name)
                continue
            }
            guard source[kIOPSMaxCapacityKey] as? Int == 100,
                  let capacity = source[kIOPSCurrentCapacityKey] as? NSNumber,
                  CFGetTypeID(capacity) != CFBooleanGetTypeID(),
                  let level = Int(exactly: capacity.doubleValue), (0...100).contains(level) else { continue }
            levels[name] = level
        }
    }

    func level(for name: String, fallback: () -> Int?) -> Int? {
        guard !ambiguous.contains(name) else { return nil }
        return levels[name] ?? fallback()
    }
}
