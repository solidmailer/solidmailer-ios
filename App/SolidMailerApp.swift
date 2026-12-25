import SwiftUI

@main
struct SolidMailerApp: App {
    @State private var store: MailStore
    @Environment(\.scenePhase) private var phase

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--sample-inboxes") {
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
            .tint(.brand)
            .onChange(of:phase) {
                if phase == .active && store.storageUnavailable { store.restore() }
            }
        }
    }
}
