// swift-tools-version: 6.2
import PackageDescription

/// Сборка: ядро без интерфейса, само приложение и тесты ядра.
/// Флаг `TUNNELS_DEBUG_HOOKS=1` добавляет отладочные команды (снимки окна, переключение вкладок);
/// в обычную сборку они не попадают.
let debugHooks = Context.environment["TUNNELS_DEBUG_HOOKS"] == "1"

let package = Package(
    name: "Tunnels",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "TunnelsCore", swiftSettings: debugHooks ? [.define("DEBUG_HOOKS")] : []),
        .executableTarget(
            name: "Tunnels",
            dependencies: ["TunnelsCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)] + (debugHooks ? [.define("DEBUG_HOOKS")] : [])
        ),
        .testTarget(name: "TunnelsCoreTests", dependencies: ["TunnelsCore"]),
    ]
)
