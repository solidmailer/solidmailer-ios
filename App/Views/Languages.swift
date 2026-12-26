import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english = "en"
    case german = "de"

    var id: String { rawValue }

    static let preferenceKey: String = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-tests") { return "testAppLanguage" }
        #endif
        return "appLanguage"
    }()

    var locale: Locale? { self == .system ? nil : Locale(identifier:rawValue) }

    var flag: String? {
        switch self {
        case .system: nil
        case .english: "🇺🇸"
        case .german: "🇩🇪"
        }
    }

    func name(in language: Locale) -> String {
        if self == .system { return language.mailString("System default") }
        return language.localizedString(forLanguageCode:rawValue) ?? rawValue
    }

    func nativeName(in language: Locale) -> String { name(in:locale ?? language) }

    func matches(_ query: String, in language: Locale) -> Bool {
        let term = query.trimmed
        if term.isEmpty { return true }
        let names = [rawValue,flag ?? "",nativeName(in:language),name(in:language),name(in:Locale(identifier:"en"))]
        return names.contains { $0.range(of:term,options:[.caseInsensitive,.diacriticInsensitive],locale:language) != nil }
    }
}

struct LanguageLink: View {
    @AppStorage(AppLanguage.preferenceKey) private var selection = AppLanguage.system
    @Environment(\.locale) private var locale

    var body: some View {
        NavigationLink {
            Languages(selection:$selection)
        } label: {
            LabeledContent {
                HStack(spacing:6) {
                    if let flag = selection.flag { Text(verbatim:flag).accessibilityHidden(true) }
                    Text(verbatim:selection.nativeName(in:locale))
                }.foregroundStyle(Color.detail)
            } label: {
                Label("Language",systemImage:"globe")
            }
        }
        .accessibilityIdentifier("language-settings")
    }
}

private struct Languages: View {
    @Binding var selection: AppLanguage
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let options = AppLanguage.allCases.filter { $0.matches(search,in:locale) }
        List(options) { language in
            Button {
                selection = language
                dismiss()
            } label: {
                row(language)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("language-"+language.rawValue)
            .accessibilityAddTraits(language == selection ? .isSelected : [])
        }
        .overlay {
            if options.isEmpty { ContentUnavailableView.search(text:search) }
        }
        .navigationTitle("Language")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible,for:.navigationBar)
        .searchable(text:$search,placement:.navigationBarDrawer(displayMode:.always),prompt:"Search languages")
        .scrollDismissesKeyboard(.interactively)
    }

    private func row(_ language: AppLanguage) -> some View {
        let name = language.nativeName(in:locale)
        let translated = language.name(in:locale)
        return HStack(spacing:12) {
            Group {
                if let flag = language.flag { Text(verbatim:flag) }
                else { Image(systemName:"globe").foregroundStyle(Color.brand) }
            }
            .font(.title2).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:2) {
                Text(verbatim:name)
                if name != translated {
                    Text(verbatim:translated).font(.subheadline).foregroundStyle(Color.detail)
                }
            }
            Spacer(minLength:4)
            if language == selection {
                Image(systemName:"checkmark").foregroundStyle(Color.brand).accessibilityHidden(true)
            }
        }
        .frame(minHeight:40)
        .contentShape(Rectangle())
    }
}
