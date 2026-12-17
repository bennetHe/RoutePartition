import SwiftUI
import AppKit

struct MenuBarView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    private var isProviderActive: Bool {
        switch model.connectionStatus {
        case .connected, .connecting, .reasserting, .disconnecting:
            return true
        default:
            return false
        }
    }

    var body: some View {
        Text("RouteBar Pro · \(model.connectionStatusText)")
        if model.connectionStatus == .connected, let name = model.runningScenarioName {
            Text("当前场景：\(name)")
        }
        Divider()
        Button("打开主窗口") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        if model.needsRestart {
            Button("重启场景") {
                Task { @MainActor in await model.restartRunningScenario() }
            }
        }
        if isProviderActive {
            Button("停止场景") {
                Task { @MainActor in await model.stop() }
            }
            Button("停止场景并退出") {
                Task { @MainActor in
                    await model.stop()
                    NSApplication.shared.terminate(nil)
                }
            }
        } else {
            Button("退出 RouteBar Pro") {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}
