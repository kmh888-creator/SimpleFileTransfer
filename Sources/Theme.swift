import SwiftUI

extension Color {
    static let brand = Color(red: 31.0 / 255.0, green: 95.0 / 255.0, blue: 214.0 / 255.0)
    static let brandTeal = Color(red: 0.0 / 255.0, green: 106.0 / 255.0, blue: 96.0 / 255.0)
}

struct CardBackground: ViewModifier {
    var cornerRadius: CGFloat = 20

    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    func cardBackground(cornerRadius: CGFloat = 20) -> some View {
        modifier(CardBackground(cornerRadius: cornerRadius))
    }
}
