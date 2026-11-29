import AppKit
import SwiftUI

@main
struct ECGWorkbenchApp: App {
    @NSApplicationDelegateAdaptor(FileOpenDelegate.self) private var delegate
    @StateObject private var model = WorkbenchModel()

    var body: some Scene {
        Window("心电研读", id: "workbench") {
            WorkbenchView(model: model)
                .frame(minWidth: 1_000, minHeight: 690)
                .onReceive(delegate.$fileURL.compactMap { $0 }) { model.open($0) }
        }
        .defaultSize(width: 1_380, height: 870)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("打开原始 PDF…") {
                    NotificationCenter.default.post(name: .chooseECGPDF, object: nil)
                }
                .keyboardShortcut("o")
            }
        }
    }
}

final class FileOpenDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    @Published var fileURL: URL?

    func application(_ application: NSApplication, open urls: [URL]) {
        fileURL = urls.first { $0.pathExtension.lowercased() == "pdf" }
        application.activate()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.activate()
    }
}

extension Notification.Name {
    static let chooseECGPDF = Self("ECGWorkbench.choosePDF")
}
