import Foundation
import IOKit
import IOKit.pwr_mgt

/// Lässt den Mac zugeklappt weiterlaufen, solange der Nachtlauf ansteht oder arbeitet (nur am Netzteil, siehe `AIScheduler`).
/// Schaltet denselben Schalter des Kernels wie der Energiedienst von macOS; er braucht kein Passwort, ist aber nicht
/// dokumentiert. Beim Zurückschalten prüft der Kernel den Deckel neu: Ist er zu, schläft der Mac wieder.
/// Der Mac wird dadurch nie geweckt. Spiegel: `holdLid`/`releaseLid` in `windows/src/main/night-run.ts`.
@MainActor
final class LidSleep {
    /// Liegt vor, solange der Schalter umgelegt ist. Nach einem Absturz stellt ihn der nächste Start zurück.
    private let marker: URL
    private let setDisabled: @MainActor (Bool) -> Bool

    init(paths: AppSupportPaths, setDisabled: @escaping @MainActor (Bool) -> Bool = { LidSleep.setClamshellSleep(disabled: $0) }) {
        marker = paths.cacheDirectory.appending(path: "zugeklappt-wach")
        self.setDisabled = setDisabled
    }

    var isHeld: Bool { FileManager.default.fileExists(atPath: marker.path(percentEncoded: false)) }

    /// Darf wiederholt werden: macOS kann den Schalter zwischendurch selbst zurücksetzen.
    func hold() {
        if !isHeld {
            try? FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Ohne Merker ließe sich der Schalter nach einem Absturz nicht zurückstellen.
            guard (try? Data().write(to: marker)) != nil else { return }
        }
        if !setDisabled(true) { try? FileManager.default.removeItem(at: marker) }
    }

    func release() {
        guard isHeld, setDisabled(false) else { return }
        try? FileManager.default.removeItem(at: marker)
    }

    /// `kPMSetClamshellSleepState` aus `RootDomainUserClient` (XNU, `iokit/IOKit/pwr_mgt/IOPMLibDefs.h`).
    private static let setClamshellSleepState: UInt32 = 12

    static func setClamshellSleep(disabled: Bool) -> Bool {
        // Tests dürfen den Rechner nicht verstellen.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return true }
        let connection = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        guard connection != 0 else { return false }
        defer { IOServiceClose(connection) }
        var input: [UInt64] = [disabled ? 1 : 0]
        return IOConnectCallScalarMethod(connection, setClamshellSleepState, &input, 1, nil, nil) == kIOReturnSuccess
    }
}
