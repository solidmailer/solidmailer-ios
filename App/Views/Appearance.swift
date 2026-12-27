import SwiftUI

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    static let key: String = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-tests") { return "testAppearance" }
        #endif
        return "appearance"
    }()

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    func title(in locale: Locale) -> String {
        switch self {
        case .system: locale.mailString("System default")
        case .light: locale.mailString("Light")
        case .dark: locale.mailString("Dark")
        }
    }
}

struct AppearanceLink: View {
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system
    @Environment(\.locale) private var locale

    var body: some View {
        NavigationLink {
            List {
                ForEach(AppAppearance.allCases) { mode in
                    Button {
                        appearance = mode
                    } label: {
                        HStack {
                            Label(mode.title(in:locale),systemImage:mode.symbol)
                                .foregroundStyle(.primary,Color.brand)
                            Spacer()
                            if appearance == mode {
                                Image(systemName:"checkmark").fontWeight(.semibold)
                                    .foregroundStyle(Color.brand).accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight:40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(appearance == mode ? .isSelected : [])
                    .accessibilityIdentifier("appearance-"+mode.rawValue)
                }
            }
            .navigationTitle("Appearance")
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.selection,trigger:appearance)
        } label: {
            LabeledContent {
                Text(verbatim:appearance.title(in:locale)).foregroundStyle(Color.detail)
            } label: { Label("Appearance",systemImage:"circle.lefthalf.filled") }
        }
        .accessibilityIdentifier("appearance-settings")
    }
}
