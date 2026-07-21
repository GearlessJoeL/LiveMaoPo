import SwiftUI

/// 导入完成视图
struct ImportCompleteView: View {
    @Bindable var importVM: ImportViewModel
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            // 成功图标
            Image(systemName: importVM.isCancelled ? "xmark.circle.fill" : importVM.failedItems.isEmpty
                  ? "checkmark.circle.fill"
                  : "checkmark.circle.badge.xmark")
                .font(.system(size: 64))
                .foregroundStyle(importVM.isCancelled ? Color.gray : importVM.failedItems.isEmpty ? Color.green : Color.orange)

            // 摘要
            VStack(spacing: 8) {
                Text(importVM.isCancelled ? "导入已取消" : importVM.failedItems.isEmpty ? "导入完成！" : "导入完成（有部分失败）")
                    .font(.title2)
                    .fontWeight(.bold)

                Text("成功导入: \(importVM.successfulCount) 项")
                    .foregroundStyle(.secondary)

                if importVM.successfulLivePhotoCount > 0 {
                    Text("其中实况照片: \(importVM.successfulLivePhotoCount) 张")
                        .foregroundStyle(.yellow)
                }

                if importVM.successfulVideoCount > 0 {
                    Text("其中视频: \(importVM.successfulVideoCount) 个")
                        .foregroundStyle(.blue)
                }

                if !importVM.failedItems.isEmpty {
                    Text("失败: \(importVM.failedItems.count) 项")
                        .foregroundStyle(.red)
                }
            }

            // 失败详情
            if !importVM.failedItems.isEmpty {
                failedItemsList
            }

            // 操作按钮
            HStack(spacing: 16) {
                Button {
                    // 使用 Photos app 的 URL scheme
                    if let url = NSWorkspace.shared.urlForApplication(
                        withBundleIdentifier: "com.apple.Photos"
                    ) {
                        NSWorkspace.shared.open(url)
                    } else {
                        NSWorkspace.shared.open(URL(string: "photos://")!)
                    }
                } label: {
                    Label("打开照片应用", systemImage: "photo")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    onDismiss()
                } label: {
                    Label("返回", systemImage: "arrow.backward")
                }
                .buttonStyle(.bordered)
            }

            Spacer()
        }
        .padding(32)
    }

    // MARK: - 失败列表

    private var failedItemsList: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Label("失败详情", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                    .foregroundStyle(.red)

                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(importVM.failedItems) { item in
                            HStack {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.red)
                                    .font(.caption)
                                Text(item.photoName)
                                    .font(.caption)
                                    .fontWeight(.medium)
                                Text("— \(item.message)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .padding(.vertical, 2)

                            if item.id != importVM.failedItems.last?.id {
                                Divider()
                            }
                        }
                    }
                }
                .frame(maxHeight: 120)
            }
            .padding(8)
        }
    }
}
