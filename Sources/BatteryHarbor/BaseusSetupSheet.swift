import SwiftUI
import BatteryHarborCore

struct BaseusSetupSheet: View {
    @ObservedObject var battery: BaseusBattery
    let address: String
    @Environment(\.dismiss) private var dismiss

    private var message: String {
        guard battery.address == address else { return "耳机已断开或蓝牙不可用，已停止读取。" }
        switch battery.state {
        case .idle: return "将搜索附近的倍思 Bowie MC2。"
        case .searching: return "正在查找附近的 Bowie MC2，请让耳机保持连接。"
        case .empty: return "没有找到分耳电量信号。请让耳机靠近 Mac，然后重试。"
        case .ambiguous: return "发现多副同名耳机。请移开其他耳机，然后重试。"
        case .confirm(let id):
            return "发现 Bowie MC2（蓝牙标识末四位 \(id.uuidString.suffix(4))）。请确认附近只有你的这副耳机。读取成功后，这台 Mac 会记住你的选择。"
        case .connecting: return "正在等待耳机上报电量。"
        case .active: return "已开启左耳、右耳和充电盒电量显示。没有新读数时会继续使用系统电量。"
        case .failed: return "暂时无法获取分耳电量。请检查耳机连接后重试，或继续使用系统电量。"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Label("倍思分耳电量", systemImage: "earbuds")
                    .font(.system(size: 15, weight: .semibold))
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if battery.address == address, battery.enabled {
                    Button("关闭并忘记") {
                        battery.forget(address)
                        dismiss()
                    }
                }
                Spacer()
                Button(battery.enabled || battery.address != address ? "完成" : "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if battery.address == address {
                    switch battery.state {
                    case .confirm(let id):
                        Button("确认并连接") { battery.confirm(id, for: address) }
                    case .searching, .connecting:
                        ProgressView().controlSize(.small)
                    case .empty, .ambiguous, .failed:
                        Button("重试") {
                            if battery.enabled { battery.refresh() }
                            else { battery.search(for: address) }
                        }
                    default:
                        EmptyView()
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 376)
        .onAppear {
            if !battery.enabled { battery.search(for: address) }
        }
        .onDisappear { battery.cancelSetup(for: address) }
    }
}
