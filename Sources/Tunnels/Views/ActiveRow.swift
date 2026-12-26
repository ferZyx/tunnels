import TunnelsCore

/// Строка таблицы «Активные»: свой туннель или чужой проброс.
enum ActiveRow: Identifiable {
    case own(Tunnel, TunnelRuntime)
    case foreign(ForeignTunnel)

    var id: String {
        switch self {
        case .own(let tunnel, _): tunnel.id.uuidString
        case .foreign(let foreign): "foreign-\(foreign.id)"
        }
    }

    var forwards: [Forward] {
        switch self {
        case .own(let tunnel, _): tunnel.forwards
        case .foreign(let foreign): foreign.forwards
        }
    }
}
