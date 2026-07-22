import SwiftUI

/// 设备连接状态指示器
struct DeviceStatusBadge: View {
    let deviceVM: DeviceViewModel

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)

            Text(deviceVM.statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Spacer()

            if deviceVM.connectionStatus == .searching && !deviceVM.hasAnyDevice {
                ProgressView()
                    .scaleEffect(0.6)
                    .frame(width: 16, height: 16)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private var statusColor: Color {
        switch deviceVM.connectionStatus {
        case .searching:
            return .orange
        case .ready:
            return .green
        case .error:
            return .red
        }
    }
}
