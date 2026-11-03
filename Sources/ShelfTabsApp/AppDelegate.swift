import AppKit
import ShelfTabsKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let feature = MainActor.assumeIsolated { ShelfTabsFeature() }
    private let updater = MainActor.assumeIsolated { UpdateController() }
    private var statusItem: NSStatusItem?
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            feature.updateSection = AnyView(UpdateSettingsSection(updater: updater))
            setUpStatusItem()
            feature.start()
        }
        installSignalHandlers()
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { feature.stop() }
    }

    @MainActor
    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.stack", accessibilityDescription: "ShelfTabs")

        let menu = NSMenu()
        for featureItem in feature.menuItems() { menu.addItem(featureItem) }
        menu.addItem(withTitle: loc("アップデートを確認…"), action: #selector(checkForUpdates), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: loc("ShelfTabs を終了"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    private func installSignalHandlers() {
        for signalNumber in [SIGTERM, SIGINT] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
    }

    @objc private func checkForUpdates() {
        MainActor.assumeIsolated { updater.checkForUpdates() }
    }
}

private struct UpdateSettingsSection: View {
    @Bindable var updater: UpdateController

    var body: some View {
        Section(loc("アップデート")) {
            Toggle(loc("自動的にアップデートを確認"), isOn: $updater.automaticallyChecks)
                .disabled(!UpdateController.isConfigured)
            LabeledContent(loc("バージョン"), value: UpdateController.version)
            if !UpdateController.isConfigured {
                Text(loc("このビルドでは自動アップデートが無効です"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
