import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A Surca backup (`.surca`), declared in Info.plist.
    static let surcaBackup = UTType(exportedAs: "io.github.4phr0d1t3.surca.backup")
}

/// Backing up and restoring, with the system's own dialogs: save to Files or
/// iCloud Drive, and pick from them.
struct DataPage: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @State private var export: ExportFile?
    @State private var picking = false
    /// A backup read, waiting for the user to confirm.
    @State private var restoring: Data?
    @State private var restored = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Button("Back up", systemImage: "externaldrive") { backUp() }
                Button("Restore a backup", systemImage: "clock.arrow.circlepath") { picking = true }
                    // Its own view: two file dialogs on one view clash.
                    .fileImporter(isPresented: $picking, allowedContentTypes: [.surcaBackup]) { picked($0) }
            } footer: {
                Text("A backup is one file with your trips, routes and notes. Your photos are not in it: they stay in Photos, and with iCloud Photos they are found again on a new iPhone.")
            }
        }
        .navigationTitle("Backup")
        .fileExporter(
            isPresented: Binding(get: { export != nil }, set: { if !$0 { export = nil } }),
            document: export,
            contentType: .surcaBackup,
            defaultFilename: export?.name
        ) { result in
            if case .failure(let e) = result { error = e.localizedDescription }
        }
        .alert(
            "Restore this backup?",
            isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } })
        ) {
            Button("Cancel", role: .cancel) {}
            Button("Restore", role: .destructive) {
                if let data = restoring {
                    nav.closeTrips()
                    error = store.restore(data)
                    restored = error == nil
                }
            }
        } message: {
            Text("Everything in the app is replaced by what the backup has. This can't be undone.")
        }
        .alert("Backup restored", isPresented: $restored) {
            Button("OK", role: .cancel) {}
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: error ?? "")
        }
    }

    private func backUp() {
        do {
            // "Surca 2026-12-13.surca": the extension comes from the type.
            let data = try store.backup()
            export = ExportFile(data: data, name: Self.name(store.today))
        } catch {
            self.error = Store.text(for: error)
        }
    }

    private func picked(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            // Files outside the app are lent for as long as this lasts.
            let lent = url.startAccessingSecurityScopedResource()
            defer { if lent { url.stopAccessingSecurityScopedResource() } }
            do {
                restoring = try Data(contentsOf: url)
            } catch {
                self.error = error.localizedDescription
            }
        case .failure(let e):
            error = e.localizedDescription
        }
    }

    /// "Surca 2026-12-12", for the file's name.
    private static func name(_ day: Day) -> String {
        func two(_ n: UInt32) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return "Surca \(day.year)-\(two(day.month))-\(two(day.day))"
    }
}

/// What the file dialog saves.
struct ExportFile: FileDocument {
    static var readableContentTypes: [UTType] { [.surcaBackup] }
    let data: Data
    var name = ""

    init(data: Data, name: String) {
        self.data = data
        self.name = name
    }

    init(configuration: ReadConfiguration) {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
