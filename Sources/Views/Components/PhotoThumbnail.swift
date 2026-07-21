import SwiftUI

/// 照片缩略图组件
struct PhotoThumbnail: View {
    let photo: PhotoItem
    @Binding var isSelected: Bool
    let onExclude: () -> Void
    let onRestore: () -> Void

    /// 选中的：满尺寸+满不透明度；未选中的：缩小+降低透明度（视觉后缩）
    private var isDimmed: Bool { !isSelected }

    var body: some View {
        thumbnailCore
            .scaleEffect(isDimmed ? 0.94 : 1.0)
            .opacity(isDimmed ? 0.68 : 1.0)
            .animation(.easeInOut(duration: 0.2), value: isSelected)
            .overlay(alignment: .topLeading) { mediaBadges.padding(6) }
            .overlay(alignment: .topTrailing) { stateBadges.padding(5) }
            .contextMenu { contextMenuContent }
            .onTapGesture { isSelected.toggle() }
    }

    // MARK: - 缩略图核心

    private var thumbnailCore: some View {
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
                // 拍摄时间
                HStack {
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
                    Spacer()
                }
                .padding(3)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                borderOverlay
            }
    }

    @ViewBuilder
    private var mediaBadges: some View {
        HStack(spacing: 3) {
            if photo.mediaKind.isVideo { VideoBadge() }
            if photo.isLivePhoto { LivePhotoBadge() }
        }
    }

    private var stateBadges: some View {
        HStack(spacing: 3) {
            if photo.isExcluded {
                ExcludedBadge()
            } else if photo.isAlreadyImported {
                AlreadyImportedBadge()
            }
            if photo.staticDuplicateInPhotosID != nil { UpgradeBadge() }
            if !photo.isExcluded {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(isSelected ? .blue : .white)
                    .shadow(color: .black.opacity(0.55), radius: 2)
            }
        }
    }

    // MARK: - 边框

    @ViewBuilder
    private var borderOverlay: some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        if photo.isExcluded {
            shape.stroke(Color.red.opacity(0.5), lineWidth: 2)
        } else if photo.isAlreadyImported {
            shape.stroke(Color.gray.opacity(0.5), lineWidth: 2)
        } else {
            shape.stroke(Color.clear, lineWidth: 0)
        }
    }

    // MARK: - 右键菜单

    @ViewBuilder
    private var contextMenuContent: some View {
        if photo.isExcluded {
            Button {
                onRestore()
            } label: {
                Label("恢复导入", systemImage: "arrow.uturn.backward")
            }
        } else {
            Button {
                onExclude()
            } label: {
                Label(
                    photo.mediaKind.isVideo ? "永不导入此视频" : "永不导入此照片",
                    systemImage: "eye.slash"
                )
            }
        }

        Divider()

        // 显示信息
        Text("文件名: \(photo.fileName)")
            .font(.caption)
        Text("大小: \(photo.formattedSize)")
            .font(.caption)
        Text("日期: \(photo.formattedDate)")
            .font(.caption)
    }
}

// MARK: - 标签组件

struct LivePhotoBadge: View {
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "livephoto").font(.caption2)
            Text("实况").font(.system(size: 7, weight: .bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 3).padding(.vertical, 1)
        .background(.yellow, in: RoundedRectangle(cornerRadius: 3))
    }
}

struct VideoBadge: View {
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "video.fill").font(.caption2)
            Text("视频").font(.system(size: 7, weight: .bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 3).padding(.vertical, 1)
        .background(.blue, in: RoundedRectangle(cornerRadius: 3))
    }
}

struct AlreadyImportedBadge: View {
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "checkmark.icloud").font(.caption2)
            Text("已导入").font(.system(size: 7, weight: .bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 3).padding(.vertical, 1)
        .background(.gray, in: RoundedRectangle(cornerRadius: 3))
    }
}

struct ExcludedBadge: View {
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "eye.slash").font(.caption2)
            Text("已排除").font(.system(size: 7, weight: .bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 3).padding(.vertical, 1)
        .background(.red.opacity(0.7), in: RoundedRectangle(cornerRadius: 3))
    }
}

struct UpgradeBadge: View {
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "arrow.up.circle").font(.caption2)
            Text("可升级").font(.system(size: 7, weight: .bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 3).padding(.vertical, 1)
        .background(.purple, in: RoundedRectangle(cornerRadius: 3))
    }
}
