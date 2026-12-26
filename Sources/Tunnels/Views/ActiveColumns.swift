import SwiftUI
import TunnelsCore

/// Сетка таблицы «Активные»: одни и те же колонки для шапки и строк.
///
/// Готовая `Table` заводит отдельный хост SwiftUI на каждую ячейку и стоит лишних 12 МБ,
/// поэтому таблица собрана из `List`, где хост один на строку.
struct ActiveColumns<Status: View, Name: View, Route: View, Host: View, Uptime: View, Actions: View>: View {
    @ViewBuilder let status: Status
    @ViewBuilder let name: Name
    @ViewBuilder let route: Route
    @ViewBuilder let server: Host
    @ViewBuilder let uptime: Uptime
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: Style.columnSpacing) {
            status.frame(width: Style.statusWidth, alignment: .leading)
            name.frame(minWidth: Style.nameMinimum, maxWidth: .infinity, alignment: .leading)
            route.frame(minWidth: Style.routeMinimum, maxWidth: Style.routeMaximum, alignment: .leading)
            server.frame(width: Style.serverWidth, alignment: .leading)
            uptime.frame(width: Style.uptimeWidth, alignment: .leading)
            actions.frame(width: Style.actionsWidth, alignment: .trailing)
        }
    }
}

/// Шапка таблицы.
struct ActiveHeader: View {
    var body: some View {
        ActiveColumns {
            Text("Статус")
        } name: {
            Text("Название")
        } route: {
            Text("Проброс")
        } server: {
            Text("Сервер")
        } uptime: {
            Text("Время")
        } actions: {
            // Не `EmptyView`: у него нет размера, и колонки шапки сместились бы.
            Color.clear.frame(height: 0)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        // Отступ совпадает с отступом строк в `List` со стилем inset.
        .padding(.horizontal, 16)
        .padding(.vertical, Style.rowPadding)
        .accessibilityHidden(true)
    }
}

/// Строка таблицы.
struct ActiveRowView: View {
    let row: ActiveRow
    let model: WindowModel
    let manager: TunnelManager

    var body: some View {
        ActiveColumns {
            StatusCell(row: row)
        } name: {
            NameCell(row: row, manager: manager)
        } route: {
            RouteCell(forwards: row.forwards, model: model)
        } server: {
            ServerCell(row: row)
        } uptime: {
            UptimeCell(row: row)
        } actions: {
            ActionsCell(row: row, model: model, manager: manager)
        }
    }
}
