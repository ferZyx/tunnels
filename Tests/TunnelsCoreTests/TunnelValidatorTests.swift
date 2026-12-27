import Foundation
import Testing

@testable import TunnelsCore

/// Поиск занятых дважды портов с учётом эквивалентности адресов.
struct TunnelValidatorTests {
    private func forward(address: String, port: Int, kind: ForwardKind = .local) -> Forward {
        Forward(kind: kind, listenAddress: address, listenPort: port, targetHost: "h", targetPort: 1)
    }

    /// `localhost` в любом регистре конфликтует с обоими лупбэками.
    @Test func localhostMatchesLoopbacks() {
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "localhost", port: 5433), forward(address: "127.0.0.1", port: 5433),
        ]) == [5433])
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "LocalHost", port: 5433), forward(address: "::1", port: 5433),
        ]) == [5433])
        // Лупбэки сами по себе не пересекаются.
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "127.0.0.1", port: 5433), forward(address: "::1", port: 5433),
        ]).isEmpty)
    }

    /// `*` пересекается с любым адресом.
    @Test func wildcardConflictsWithAnything() {
        for address in ["127.0.0.1", "::1", "192.168.1.5", "example.com", "0.0.0.0", "::"] {
            #expect(TunnelValidator.duplicatePorts(in: [
                forward(address: "*", port: 80), forward(address: address, port: 80),
            ]) == [80])
        }
    }

    /// `0.0.0.0` конфликтует с любым IPv4 и с `localhost`, `::` — с любым IPv6 и с `localhost`.
    @Test func wildcardV4AndV6MatchRelevantFamilies() {
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "0.0.0.0", port: 80), forward(address: "192.168.1.5", port: 80),
        ]) == [80])
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "0.0.0.0", port: 80), forward(address: "localhost", port: 80),
        ]) == [80])
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "::", port: 80), forward(address: "::1", port: 80),
        ]) == [80])
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "::", port: 80), forward(address: "localhost", port: 80),
        ]) == [80])
        // Разные семейства не пересекаются.
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "0.0.0.0", port: 80), forward(address: "::1", port: 80),
        ]).isEmpty)
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "::", port: 80), forward(address: "127.0.0.1", port: 80),
        ]).isEmpty)
    }

    /// `[::1]` и `::1` — один и тот же адрес.
    @Test func bracketedIpv6EqualsBare() {
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "[::1]", port: 5433), forward(address: "::1", port: 5433),
        ]) == [5433])
    }

    /// Разные конкретные адреса не пересекаются.
    @Test func distinctSpecificAddressesDoNotConflict() {
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "192.168.1.5", port: 5433), forward(address: "127.0.0.1", port: 5433),
        ]).isEmpty)
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "example.com", port: 5433), forward(address: "127.0.0.1", port: 5433),
        ]).isEmpty)
    }

    /// Порты на сервере и на Mac считаются отдельно.
    @Test func serverAndMacPortsAreSeparate() {
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "localhost", port: 5433),
            forward(address: "127.0.0.1", port: 5433, kind: .remote),
        ]).isEmpty)
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "localhost", port: 5433, kind: .remote),
            forward(address: "127.0.0.1", port: 5433, kind: .remote),
        ]) == [5433])
    }

    /// Каждый порт в ответе встречается один раз, порядок — по первому обнаруженному повтору.
    @Test func eachPortReportedOnceInFirstConflictOrder() {
        let duplicates = TunnelValidator.duplicatePorts(in: [
            forward(address: "192.168.1.5", port: 22),
            forward(address: "localhost", port: 80),
            forward(address: "127.0.0.1", port: 80),
            forward(address: "::1", port: 80),
            forward(address: "192.168.1.5", port: 22),
        ])
        #expect(duplicates == [80, 22])
    }

    /// Пробросы с некорректным портом пропускаются.
    @Test func invalidPortsAreSkipped() {
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "127.0.0.1", port: 0), forward(address: "127.0.0.1", port: 0),
        ]).isEmpty)
    }

    /// Странный адрес из файла импорта не роняет проверку: `²` — цифра по Юникоду, но не число.
    @Test(arguments: ["1.1.1.²", "...", "", "[", "[]", ":"])
    func survivesStrangeAddresses(address: String) {
        #expect(TunnelValidator.duplicatePorts(in: [
            forward(address: "0.0.0.0", port: 80), forward(address: address, port: 80), forward(address: "::", port: 81),
        ]).count <= 1)
    }

    /// Замечание о дублировании попадает в общий список.
    @Test func duplicateIssueTextIsProduced() {
        let tunnel = Tunnel(name: "test", forwards: [
            forward(address: "localhost", port: 5433), forward(address: "127.0.0.1", port: 5433),
        ])
        #expect(TunnelValidator.issues(in: tunnel).contains("Порт 5433 указан дважды"))
    }
}