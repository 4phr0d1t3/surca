import SwiftUI

/// The one `Store`. Opened once, on first use.
enum Shared {
    static let opened = Result { try Store() }
}

@main
struct SurcaApp: App {
    @State private var opened = Shared.opened
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            switch opened {
            case .success(let store):
                // The lock reads the store: inside its environment.
                RootView()
                    .modifier(AppLock())
                    .environment(store)
                    .task { await finishPendingTips() }
                    .task { store.resumeRecording() }
                    .onChange(of: phase) { _, now in
                        switch now {
                        case .active: store.wake()
                        // iOS may close the app from here on.
                        case .background: store.recorder.flush()
                        default: break
                        }
                    }
                    // Midnight, or another time zone.
                    .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                        store.wake()
                    }
            case .failure(let error):
                ContentUnavailableView(
                    "Can't open your data",
                    systemImage: "exclamationmark.triangle",
                    description: Text(verbatim: "\(error)"))
            }
        }
    }
}
