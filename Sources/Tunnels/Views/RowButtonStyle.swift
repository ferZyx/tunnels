import SwiftUI

/// Компактная кнопка-значок в строке: подсветка при наведении, подпись остаётся для VoiceOver.
struct RowButtonStyle: ButtonStyle {
    /// Рисует кнопку.
    func makeBody(configuration: Configuration) -> some View { RowButton(configuration: configuration) }
}

/// Внешний вид кнопки; отдельный тип нужен, чтобы помнить наведение.
private struct RowButton: View {
    let configuration: ButtonStyleConfiguration
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .labelStyle(.iconOnly)
            .frame(width: 26, height: 24)
            .contentShape(.rect)
            .background(isHovered ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .onHover { isHovered = $0 }
    }
}
