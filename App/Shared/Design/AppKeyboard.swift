import SwiftUI

/// Textfeld, das je nach Einstellung die Tastatur der App statt der des Geräts öffnet.
struct AppTextField: View {
    private let title: String
    @Binding private var text: String
    private let prompt: Text?
    private let isSecret: Bool
    private let submit: () -> Void

    @Environment(AppModel.self) private var app
    @State private var isTyping = false

    init(_ title: String, text: Binding<String>, prompt: Text? = nil, isSecret: Bool = false, submit: @escaping () -> Void = {}) {
        self.title = title
        _text = text
        self.prompt = prompt
        self.isSecret = isSecret
        self.submit = submit
    }

    /// Auf dem iPad hat die Tastatur des Geräts genug Platz, dort gibt es keine eigene.
    static var isOffered: Bool {
        #if os(tvOS)
        return true
        #else
        return UIDevice.current.userInterfaceIdiom == .phone
        #endif
    }

    var body: some View {
        if app.settings.values.usesOwnKeyboard, Self.isOffered {
            Button { isTyping = true } label: {
                HStack {
                    #if os(tvOS)
                    if text.isEmpty { hint } else { RowText(text: isSecret ? String(repeating: "•", count: text.count) : text) }
                    #else
                    if text.isEmpty { (prompt ?? Text(title)).opacity(0.6) } else { Text(isSecret ? String(repeating: "•", count: text.count) : text) }
                    #endif
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
                .contentShape(Rectangle())
            }
            #if os(iOS)
            .buttonStyle(.plain)
            #endif
            .accessibilityLabel(title)
            .accessibilityValue(isSecret ? "" : text)
            #if os(tvOS)
            .fullScreenCover(isPresented: $isTyping) { keyboard }
            #else
            .sheet(isPresented: $isTyping) { keyboard.presentationDetents([.height(330)]).presentationBackgroundInteraction(.enabled) }
            #endif
        } else if isSecret {
            SecureField(title, text: $text, prompt: hint).onSubmit(submit)
        } else {
            TextField(title, text: $text, prompt: hint).onSubmit(submit)
        }
    }

    /// Am Apple TV ist das gewählte Feld weiß. Die hellen Farben der Zeilen sieht man dort nicht, ein mittleres Grau auf jedem Grund.
    private var hint: Text? {
        #if os(tvOS)
        (prompt ?? Text(title)).foregroundStyle(Color(white: 0.5))
        #else
        prompt
        #endif
    }

    private var keyboard: some View {
        AppKeyboard(title: title, text: $text, isSecret: isSecret) {
            isTyping = false
            submit()
        }
    }
}

#if os(tvOS)
/// Eingetragener Text in einer Zeile, schwarz, solange sie weiß hervorgehoben ist.
private struct RowText: View {
    let text: String
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        if isFocused { Text(text).foregroundStyle(.black) } else { Text(text) }
    }
}
#endif

/// Tastatur der App, mit Umlauten und den Zeichen für Adressen.
struct AppKeyboard: View {
    let title: String
    @Binding var text: String
    let isSecret: Bool
    let done: () -> Void

    @Environment(\.theme) private var theme
    @State private var isShifted = false
    @State private var showsSigns = false

    private static let letters = ["1234567890", "qwertzuiopü", "asdfghjklöä", "yxcvbnmß,.-"].map { $0.map(String.init) }
    private static let signs = ["1234567890", "@:/.-_?&=#", "+!%;,()*'~", "\"$€<>[]{}|"].map { $0.map(String.init) }

    var body: some View {
        VStack(spacing: 6 * Metrics.controlScale) {
            Text(text.isEmpty ? title : isSecret ? String(repeating: "•", count: text.count) : text)
                .font(.system(.title3, weight: .heavy)).lineLimit(1).truncationMode(.head).opacity(text.isEmpty ? 0.6 : 1)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 4)
            ForEach(Array((showsSigns ? Self.signs : Self.letters).enumerated()), id: \.offset) { _, row in
                HStack(spacing: 5 * Metrics.controlScale) {
                    ForEach(row, id: \.self) { letter in
                        let shown = isShifted && letter != "ß" ? letter.uppercased() : letter
                        key(shown) {
                            text += shown
                            isShifted = false
                        }
                    }
                }
            }
            HStack(spacing: 5 * Metrics.controlScale) {
                key("⇧", "Großbuchstabe", isStrong: isShifted) { isShifted.toggle() }
                key(showsSigns ? "ABC" : "@:/", showsSigns ? "Buchstaben" : "Zeichen") { showsSigns.toggle() }
                key("Leer", "Leerzeichen") { text += " " }
                key("⌫", "Löschen") { if !text.isEmpty { text.removeLast() } }
                key("Fertig", isStrong: true, action: done)
            }
        }
        .padding(12 * Metrics.controlScale)
        .frame(maxWidth: 640 * Metrics.controlScale)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .themedPage()
    }

    private func key(_ label: String, _ name: String? = nil, isStrong: Bool = false, action: @escaping () -> Void) -> some View {
        let colors = isStrong ? theme.palette.accent : theme.palette.surface
        return Button(action: action) {
            Text(label).font(.system(label.count > 2 ? .callout : .title3, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(colors.text)
                .frame(maxWidth: .infinity, minHeight: 42 * Metrics.controlScale)
                .background(colors.color, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }
        .buttonStyle(SquishButtonStyle())
        .accessibilityLabel(name ?? label)
    }
}
