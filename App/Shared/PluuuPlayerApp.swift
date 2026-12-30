import SwiftUI
import UIKit

@main
struct PluuuPlayerApp: App {
    @State private var app = AppModel()
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    #endif

    init() {
        #if os(iOS)
        // Die Titelleiste gehört UIKit und übernimmt die runde Schrift sonst nicht.
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: Self.roundedFont(size: 36)]
        UINavigationBar.appearance().titleTextAttributes = [.font: Self.roundedFont(size: 18)]
        #else
        // Sonst ist der Titel am Fernseher nur ein blasses Grau.
        UINavigationBar.appearance().titleTextAttributes = [
            .font: Self.roundedFont(size: 52), .foregroundColor: UIColor.label,
        ]
        #endif
    }

    var body: some Scene {
        WindowGroup {
            start
                .environment(app)
                .environment(\.theme, app.design.theme)
                .environment(\.mascot, app.design.mascot)
                // Am Apple TV zeichnet tvOS 26 Knöpfe sonst ganz in dieser Farbe, samt Schrift.
                #if os(iOS)
                .tint(app.design.theme.palette.accent.color)
                #endif
                .fontDesign(app.design.theme.style.spec.fontDesign)
                .preferredColorScheme(app.design.theme.colorScheme)
        }
    }

    @ViewBuilder
    private var start: some View {
        #if DEBUG
        if PlayProbe.server == nil { RootView() } else { PlayProbe() }
        #else
        RootView()
        #endif
    }

    private static func roundedFont(size: CGFloat) -> UIFont {
        let font = UIFont.systemFont(ofSize: size, weight: .black)
        return font.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? font
    }
}
