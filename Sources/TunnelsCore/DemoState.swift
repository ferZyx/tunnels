#if DEBUG_HOOKS
    import Foundation

    extension TunnelManager {
        /// Показывает вымышленные состояния для снимка в README. Подключений не открывает.
        public func showDemo() {
            setObserving(false)
            let phases: [(TunnelPhase, TunnelHealth)] = [
                (.up(since: .now - 11_400), .answering), (.up(since: .now - 2_760), .answering),
                (.waitingPort(PortHolder(port: 6380, processName: "redis-server")), .unknown),
                (.retrying(at: .now + 8, .timeout), .unknown),
            ]
            for (tunnel, state) in zip(config.tunnels, phases) {
                let runtime = runtime(for: tunnel.id)
                (runtime.phase, runtime.health) = state
            }
            setDemoForeign([
                ForeignTunnel(
                    identity: .init(pid: 1, startSeconds: UInt64(Date.now.timeIntervalSince1970) - 5_000, startMicroseconds: 0),
                    owner: "ssh", server: Server(host: "ci.example.com", user: "deploy"),
                    forwards: [Forward(listenPort: 9000, targetHost: "10.0.0.7", targetPort: 9000)], isTargetKnown: true)
            ])
        }
    }
#endif
