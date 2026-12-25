import AppKit
import IOKit

struct GPUStats {
    var name = "GPU", cores = 0
    var device = 0.0, renderer = 0.0, tiler = 0.0   // percent
    var memory = 0.0                                // bytes in use
    var available = false
}

/// Reads the graphics driver's own counters from the I/O registry (the same source Activity Monitor uses).
func readGPU() -> GPUStats {
    var stats = GPUStats()
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return stats }
    defer { IOObjectRelease(iterator) }
    var entry = IOIteratorNext(iterator)
    while entry != 0 {
        var properties: Unmanaged<CFMutableDictionary>?
        if IORegistryEntryCreateCFProperties(entry, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
           let info = properties?.takeRetainedValue() as? [String: Any],
           let performance = info["PerformanceStatistics"] as? [String: Any] {
            func number(_ key: String) -> Double { (performance[key] as? NSNumber)?.doubleValue ?? 0 }
            stats.available = true
            stats.name = info["model"] as? String ?? "GPU"
            stats.cores = (info["gpu-core-count"] as? NSNumber)?.intValue ?? 0
            stats.device = number("Device Utilization %")
            stats.renderer = number("Renderer Utilization %")
            stats.tiler = number("Tiler Utilization %")
            stats.memory = number("In use system memory")
        }
        IOObjectRelease(entry)
        entry = IOIteratorNext(iterator)
    }
    return stats
}

struct Display: Identifiable {
    let id: Int
    let name: String, detail: String
}

func readDisplays() -> [Display] {
    NSScreen.screens.enumerated().map { index, screen in
        let width = Int(screen.frame.width * screen.backingScaleFactor), height = Int(screen.frame.height * screen.backingScaleFactor)
        return Display(id: index, name: screen.localizedName, detail: "\(width) × \(height) at \(screen.maximumFramesPerSecond) Hz")
    }
}
