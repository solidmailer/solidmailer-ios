import SwiftUI

@main
struct SolidMailerApp: App {
    @State private var store: MailStore
    @Environment(\.locale) private var systemLocale
    @AppStorage(AppLanguage.preferenceKey) private var language = AppLanguage.system
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system
    @Environment(\.scenePhase) private var phase

    init() {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-tests") && arguments.contains("--reset-language") {
            UserDefaults.standard.removeObject(forKey:AppLanguage.preferenceKey)
            UserDefaults.standard.removeObject(forKey:AppAppearance.key)
        }
        if arguments.contains("--test-setup") {
            // UI tests must never reveal or overwrite a developer's real pending setup.
            if arguments.contains("--reset-test-setup") { try? Keychain.saveSetup(nil,key:"ui-test") }
            let directory = URL.temporaryDirectory.appending(path:"setup-ui-tests")
            _store = State(initialValue:MailStore(vault:Vault(directory:directory),setupKey:"ui-test"))
            return
        }
        if arguments.contains("--sample-inboxes") {
            _store = State(initialValue:MailStore(fixture:SampleMail(),accounts:SampleMail.accounts))
            return
        }
        #endif
        _store = State(initialValue:MailStore())
    }
    var body: some Scene {
        WindowGroup {
            Group {
                if store.storageUnavailable {
                    ContentUnavailableView {
                        Label("Mail is locked",systemImage:"lock")
                    } description: { Text("Unlock your device to open mail.") } actions: {
                        Button("Try again") { store.restore() }
                    }
                } else if store.data.accounts.isEmpty {
                    AddAccount(first:true)
                } else {
                    MailWindow()
                }
            }
            .environment(store)
            .preferredColorScheme(appearance.scheme)
            .environment(\.locale,language.locale ?? systemLocale)
            .background(KeyboardDismissal().frame(width:0,height:0))
            .sensoryFeedback(.success,trigger:store.data.accounts.count) { old, new in new > old }
            .tint(.brand)
            .onChange(of:phase) {
                if phase == .active && store.storageUnavailable { store.restore() }
            }
        }
    }
}

// One recognizer per scene also covers sheets, forms and the system search field.
// It observes taps without cancelling the button or row the user tapped.
private struct KeyboardDismissal: UIViewRepresentable {
    func makeUIView(context: Context) -> Observer { Observer() }
    func updateUIView(_ uiView: Observer,context: Context) {}

    final class Observer: UIView, UIGestureRecognizerDelegate {
        private lazy var tap: UITapGestureRecognizer = {
            let recognizer = UITapGestureRecognizer(target:self,action:#selector(dismissKeyboard))
            recognizer.delegate = self
            recognizer.cancelsTouchesInView = false
            recognizer.delaysTouchesEnded = false
            return recognizer
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            tap.view?.removeGestureRecognizer(tap)
            window?.addGestureRecognizer(tap)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if current is UITextInput || current is UISearchBar || current is UINavigationBar
                    || current is UIToolbar || current is UIControl { return false }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        @objc private func dismissKeyboard() { window?.endEditing(false) }
    }
}
