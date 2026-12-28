import SwiftUI

extension AppTheme {
    /// Wie viel sich in Seiten, Kacheln und Knöpfen bewegt.
    enum Liveliness: String, Codable, CaseIterable, Identifiable {
        case full, calm, off

        var id: Self { self }
        var title: String { self == .full ? "Viele" : self == .calm ? "Wenige" : "Keine" }
    }
}

/// Blendet beim ersten Erscheinen ein und gleitet dabei an den richtigen Platz.
private struct Entering: ViewModifier {
    let order: Int
    let x: CGFloat
    let y: CGFloat

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var isShown = false

    func body(content: Content) -> some View {
        let level = reducesMotion || PowerMonitor.shared.isSaving ? .off : theme.liveliness
        let isWaiting = !isShown && level != .off
        content
            .opacity(isWaiting ? 0 : 1)
            .offset(x: isWaiting && level == .full ? x : 0, y: isWaiting && level == .full ? y : 0)
            .onAppear {
                guard !isShown else { return }
                // Spätere kommen etwas später, aber nie so spät, dass man beim Scrollen auf sie wartet.
                let delay = level == .full ? Double(min(order, 8)) * 0.045 : 0
                withAnimation(.spring(response: 0.45, dampingFraction: 0.72).delay(delay)) { isShown = true }
            }
    }
}

extension View {
    /// `order`: der wievielte in einer Gruppe.
    func entering(_ order: Int = 0, x: CGFloat = 0, y: CGFloat = 26) -> some View {
        modifier(Entering(order: order, x: x, y: y))
    }
}
