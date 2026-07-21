import SwiftUI

/// 导入进度视图
struct ImportProgressView: View {
    @Bindable var importVM: ImportViewModel

    var body: some View {
        VStack(spacing: 32) {
            Spacer()

            // 进度环
            ZStack {
                Circle()
                    .stroke(.quaternary, lineWidth: 12)
                    .frame(width: 160, height: 160)

                Circle()
                    .trim(from: 0, to: importVM.overallProgress)
                    .stroke(.blue, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .frame(width: 160, height: 160)
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut, value: importVM.overallProgress)

                VStack(spacing: 4) {
                    Text("\(Int(importVM.overallProgress * 100))%")
                        .font(.title)
                        .fontWeight(.bold)

                    Text("\(importVM.completedCount) / \(importVM.totalCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // 状态文本
            VStack(spacing: 8) {
                Text(importVM.phaseText)
                    .font(.headline)

                if !importVM.currentItemName.isEmpty {
                    Text(importVM.currentItemName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            // 进度条
            ProgressView(value: importVM.overallProgress)
                .padding(.horizontal, 80)

            // 取消按钮
            if importVM.isImporting {
                Button("取消导入") {
                    importVM.cancelImport()
                }
                .buttonStyle(.bordered)
                .padding(.top, 8)
            }

            Spacer()
        }
        .padding()
    }
}
