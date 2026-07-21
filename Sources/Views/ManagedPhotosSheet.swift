import SwiftUI

/// 已管理媒体面板 — 显示已导入和已排除的项目，支持恢复为可导入状态
struct ManagedPhotosSheet: View {
    @Bindable var photoListVM: PhotoListViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: ManagedTab = .excluded

    enum ManagedTab: String, CaseIterable {
        case excluded = "已排除"
        case imported = "已导入"
    }

    private let columns = [
        GridItem(.adaptive(minimum: 120, maximum: 160), spacing: 8)
    ]

    var body: some View {
        VStack(spacing: 0) {
            // 顶栏
            HStack {
                Text("已管理媒体")
                    .font(.title2).fontWeight(.bold)
                Spacer()

                // 标签页切换
                Picker("", selection: $selectedTab) {
                    ForEach(ManagedTab.allCases, id: \.self) { tab in
                        Text("\(tab.rawValue) (\(countFor(tab)))").tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 250)

                Spacer()

                Button("完成") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 8)

            Divider()

            // 内容区
            if currentPhotos.isEmpty {
                emptyView
            } else {
                VStack(spacing: 0) {
                    // 批量操作栏
                    managedToolbar
                    Divider()

                    // 媒体网格
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(currentPhotos) { photo in
                                ManagedPhotoThumbnail(
                                    photo: photo,
                                    tab: selectedTab,
                                    onRestore: {
                                        restorePhoto(photo)
                                    }
                                )
                            }
                        }
                        .padding(12)
                    }
                }
            }
        }
        .frame(minWidth: 600, idealWidth: 750, minHeight: 450, idealHeight: 550)
    }

    // MARK: - 计算属性

    private var currentPhotos: [PhotoItem] {
        switch selectedTab {
        case .excluded:
            return photoListVM.excludedPhotosList
        case .imported:
            return photoListVM.importedPhotos
        }
    }

    private func countFor(_ tab: ManagedTab) -> Int {
        switch tab {
        case .excluded: return photoListVM.excludedCount
        case .imported: return photoListVM.alreadyImportedCount
        }
    }

    // MARK: - 操作

    private func restorePhoto(_ photo: PhotoItem) {
        switch selectedTab {
        case .excluded:
            photoListVM.restorePhoto(phonePath: photo.phonePath)
        case .imported:
            photoListVM.markAsNotImported(phonePath: photo.phonePath)
        }
    }

    private func restoreAll() {
        switch selectedTab {
        case .excluded:
            photoListVM.restoreAllExcluded()
        case .imported:
            photoListVM.markAllImportedAsPending()
        }
    }

    // MARK: - 子视图

    private var managedToolbar: some View {
        HStack(spacing: 12) {
            Text("共 \(currentPhotos.count) 项")
                .font(.callout).foregroundStyle(.secondary)

            Spacer()

            if !currentPhotos.isEmpty {
                Button {
                    restoreAll()
                } label: {
                    Label(
                        selectedTab == .excluded ? "全部恢复导入" : "全部标记为可导入",
                        systemImage: "arrow.uturn.backward"
                    )
                }
                .buttonStyle(.bordered).controlSize(.small)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private var emptyView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: selectedTab == .excluded ? "eye.slash" : "checkmark.icloud")
                .font(.system(size: 48))
                .foregroundStyle(.tertiary)
            Text(selectedTab == .excluded
                 ? "没有已排除的媒体"
                 : "没有已导入的媒体")
                .font(.title3).foregroundStyle(.secondary)
            Text(selectedTab == .excluded
                 ? "在主列表中右键媒体可选择「永不导入」"
                 : "导入媒体后会自动出现在这里")
                .font(.caption).foregroundStyle(.tertiary)
            Spacer()
        }
    }
}

// MARK: - 管理面板缩略图

struct ManagedPhotoThumbnail: View {
    let photo: PhotoItem
    let tab: ManagedPhotosSheet.ManagedTab
    let onRestore: () -> Void

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let data = photo.thumbnailData {
                    Image(nsImage: NSImage(data: data) ?? NSImage())
                        .resizable()
                        .scaledToFill()
                } else {
                    Rectangle().fill(Color.gray.opacity(0.15))
                        .overlay {
                            Image(systemName: photo.mediaKind.isVideo ? "video.fill" : "photo")
                                .font(.title2).foregroundStyle(.secondary)
                        }
                }
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(photo.previewTimestamp)
                        .font(.system(size: 10, weight: .medium)).lineLimit(1)
                        .foregroundStyle(.white.opacity(0.9))
                    Text(photo.formattedSize)
                        .font(.system(size: 8))
                        .foregroundStyle(.white.opacity(0.35))
                }
                .padding(.horizontal, 4).padding(.vertical, 2)
                .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 3))
                .padding(3)
            }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 3) {
                    if photo.mediaKind.isVideo { VideoBadge() }
                    if photo.isLivePhoto { LivePhotoBadge() }
                }
                .padding(6)
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 2) {
                    if tab == .excluded {
                        ExcludedBadge()
                    } else {
                        AlreadyImportedBadge()
                    }
                    Button {
                        onRestore()
                    } label: {
                        Image(systemName: "arrow.uturn.backward.circle.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.blue)
                            .shadow(radius: 1)
                    }
                    .buttonStyle(.plain)
                    .help(tab == .excluded ? "恢复导入" : "标记为可导入")
                }
                .padding(3)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                let shape = RoundedRectangle(cornerRadius: 8)
                if tab == .excluded {
                    shape.stroke(Color.red.opacity(0.5), lineWidth: 2)
                } else {
                    shape.stroke(Color.gray.opacity(0.5), lineWidth: 2)
                }
            }
            .contextMenu {
                Button {
                    onRestore()
                } label: {
                    Label(
                        tab == .excluded ? "恢复导入" : "标记为可导入",
                        systemImage: "arrow.uturn.backward"
                    )
                }

                Divider()

                Text("文件名: \(photo.fileName)").font(.caption)
                Text("大小: \(photo.formattedSize)").font(.caption)
                Text("日期: \(photo.formattedDate)")
                    .font(.caption)
            }
    }
}
