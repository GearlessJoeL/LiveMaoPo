import SwiftUI

/// 主视图 — 单页布局：顶部控制栏，下方照片列表（导入时内嵌进度条）
struct RootView: View {
    @Environment(ImportPreferences.self) private var preferences

    @State private var deviceVM = DeviceViewModel()
    @State private var photoListVM = PhotoListViewModel()
    @State private var importVM = ImportViewModel()

    @State private var showSettings = false
    @State private var showImportConfirm = false
    @State private var showCompletionSheet = false
    @State private var showManagedPhotos = false

    private let columns = [
        GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 8)
    ]

    var body: some View {
        VStack(spacing: 0) {
            topControlBar
            Divider()
            if let message = photoListVM.errorMessage {
                ErrorBanner(message: message) {
                    photoListVM.errorMessage = nil
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            contentArea
        }
        .frame(minWidth: 900, minHeight: 600)
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showManagedPhotos) {
            ManagedPhotosSheet(photoListVM: photoListVM)
        }
        .sheet(isPresented: $showCompletionSheet) {
            ImportCompleteView(importVM: importVM) {
                markImportedAndClose()
            }
        }
        .confirmationDialog("确认导入", isPresented: $showImportConfirm) {
            Button("导入 \(photoListVM.selectedCount) 张照片") { startImport() }
            Button("取消", role: .cancel) {}
        } message: {
            let live = photoListVM.photos.filter { $0.isSelected && $0.isLivePhoto }.count
            let upgrade = photoListVM.photos.filter { $0.isSelected && $0.staticDuplicateInPhotosID != nil }.count
            Text(upgradeMessage(selectedCount: photoListVM.selectedCount, live: live, upgrade: upgrade))
        }
        .task {
            deviceVM.customADBPath = preferences.adbCustomPath
            deviceVM.startPolling()
        }
        .onChange(of: preferences.adbCustomPath) { _, newValue in
            deviceVM.customADBPath = newValue
            Task { await deviceVM.refreshDevices() }
        }
    }

    // MARK: - 顶部控制栏

    private var topControlBar: some View {
        HStack(spacing: 16) {
            DeviceStatusBadge(deviceVM: deviceVM).frame(width: 220)
            Divider().frame(height: 24)

            // 日期
            HStack(spacing: 4) {
                Text("最近").font(.callout).foregroundStyle(.secondary)
                Picker("", selection: Binding(get: { preferences.daysToImport },
                                               set: { preferences.daysToImport = $0 })) {
                    Text("1天").tag(1); Text("3天").tag(3); Text("7天").tag(7)
                    Text("14天").tag(14); Text("30天").tag(30)
                }.labelsHidden().frame(width: 65)
                Text("的照片").font(.callout).foregroundStyle(.secondary)
            }

            Button {
                Task { await startScan() }
            } label: {
                Label(photoListVM.isScanning ? "扫描中…" : "扫描照片",
                      systemImage: photoListVM.isScanning ? "hourglass" : "magnifyingglass")
            }
            .buttonStyle(.borderedProminent)
            .disabled(photoListVM.isScanning || deviceVM.selectedDevice == nil)

            if photoListVM.isScanning {
                ProgressView().scaleEffect(0.7)
                Text(photoListVM.scanStatusText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }

            if !photoListVM.photos.isEmpty, !photoListVM.isScanning {
                Text("共 \(photoListVM.pendingPhotos.count) 张待导入").font(.callout).foregroundStyle(.secondary)
                if photoListVM.managedPhotos.count > 0 {
                    Button {
                        showManagedPhotos = true
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "tray.full")
                            Text("已管理 \(photoListVM.managedPhotos.count) 张")
                        }
                        .font(.caption)
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
                if photoListVM.livePhotoCount > 0 {
                    Text("实况 \(photoListVM.livePhotoCount)").font(.caption).foregroundStyle(.yellow)
                }
                if photoListVM.staticDuplicateCount > 0 {
                    Text("可升级 \(photoListVM.staticDuplicateCount)").font(.caption).foregroundStyle(.purple)
                }
                if photoListVM.isThumbLoading {
                    ProgressView().scaleEffect(0.5)
                    Text("预览 \(photoListVM.thumbLoadingDone)/\(photoListVM.thumbLoadingTotal)").font(.caption).foregroundStyle(.tertiary)
                }
            }

            Spacer()

            if let err = deviceVM.errorMessage {
                Button { Task { await deviceVM.refreshDevices() } } label: {
                    Image(systemName: "arrow.clockwise.circle").foregroundStyle(.red)
                }.help(err)
            }

            Button { showSettings = true } label: {
                Image(systemName: "gearshape").font(.title3)
            }.buttonStyle(.borderless).help("设置")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    // MARK: - 内容区

    @ViewBuilder
    private var contentArea: some View {
        if !photoListVM.pendingPhotos.isEmpty {
            photoBrowserWithToolbar
        } else if !photoListVM.photos.isEmpty {
            // 有照片但全部都是已管理状态（已导入/已排除）
            allManagedPlaceholder
        } else if photoListVM.isScanning {
            scanningPlaceholder
        } else {
            welcomePlaceholder
        }
    }

    // MARK: - 照片浏览 + 工具栏（内嵌导入进度）

    private var photoBrowserWithToolbar: some View {
        VStack(spacing: 0) {
            // 选择工具栏
            HStack(spacing: 10) {
                Button("全选新增") { photoListVM.toggleSelectAll() }.buttonStyle(.bordered).controlSize(.small)
                Button("仅选实况") { photoListVM.selectOnlyLivePhotos() }.buttonStyle(.bordered).controlSize(.small)
                Button("取消全选") { photoListVM.deselectAll() }.buttonStyle(.bordered).controlSize(.small)

                if photoListVM.selectedCount > 0 {
                    Button { photoListVM.excludeSelected() } label: {
                        Label("排除选中 \(photoListVM.selectedCount) 张", systemImage: "eye.slash")
                    }
                    .buttonStyle(.bordered).controlSize(.small).tint(.orange)
                }

                Spacer()

                Text("\(photoListVM.selectedCount) 张选中").font(.callout).foregroundStyle(.secondary)

                Button {
                    showImportConfirm = true
                } label: {
                    Label("开始导入 (\(photoListVM.selectedCount))", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .disabled(photoListVM.selectedCount == 0 || importVM.isImporting)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)

            // 内嵌导入进度条（仅在导入时显示）
            if importVM.isImporting {
                HStack(spacing: 10) {
                    ProgressView(value: importVM.overallProgress)
                        .frame(width: 200)
                    Text(importVM.phaseText)
                        .font(.callout).foregroundStyle(.secondary)
                    Text("\(importVM.completedCount)/\(importVM.totalCount)")
                        .font(.caption).foregroundStyle(.tertiary)
                    Spacer()
                    Button("取消") { importVM.cancelImport() }
                        .buttonStyle(.bordered).controlSize(.small)
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
                .background(.regularMaterial)
            }

            Divider()

            // 照片网格（仅显示待导入的照片）
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(photoListVM.pendingPhotos) { photo in
                        PhotoThumbnail(
                            photo: photo,
                            isSelected: photo.isSelected,
                            onTap: { photoListVM.toggleSelection(for: photo.phonePath) },
                            onExclude: { photoListVM.excludePhoto(phonePath: photo.phonePath) },
                            onRestore: {}  // pendingPhotos 中没有需要恢复的，此回调不使用
                        )
                    }
                }
                .padding(12)
            }
        }
    }

    // MARK: - 占位

    private var scanningPlaceholder: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView().scaleEffect(1.2)
            Text(photoListVM.scanStatusText).font(.headline).foregroundStyle(.secondary)
            if let p = photoListVM.scanProgress { Text("\(p.found) 张").font(.caption).foregroundStyle(.tertiary) }
            Spacer()
        }
    }

    private var welcomePlaceholder: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "cable.connector").font(.system(size: 48)).foregroundStyle(.tertiary)
            if deviceVM.hasAnyDevice {
                Text("点击上方「扫描照片」开始").font(.title3).foregroundStyle(.secondary)
            } else {
                Text("请连接 OPPO 手机并开启 USB 调试").font(.title3).foregroundStyle(.secondary)
                usageGuide
            }
            Spacer()
        }
    }

    private var allManagedPlaceholder: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "tray.full").font(.system(size: 48)).foregroundStyle(.tertiary)
            Text("所有照片已管理").font(.title3).foregroundStyle(.secondary)
            Text("已导入 \(photoListVM.alreadyImportedCount) 张，已排除 \(photoListVM.excludedCount) 张")
                .font(.callout).foregroundStyle(.tertiary)
            Button {
                showManagedPhotos = true
            } label: {
                Label("查看已管理照片", systemImage: "tray.full")
            }
            .buttonStyle(.bordered)
            Button {
                Task { await startScan() }
            } label: {
                Label("重新扫描", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            Spacer()
        }
    }

    private var usageGuide: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("使用步骤：").font(.headline)
            GuideStep(number: "1", text: "USB 连接手机 → 开启「开发者选项」→「USB 调试」")
            GuideStep(number: "2", text: "手机上弹出的授权对话框选「允许」")
            GuideStep(number: "3", text: "点击刷新按钮或上方「扫描照片」")
        }
        .padding().background(.quinary, in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - 辅助

    private func upgradeMessage(selectedCount: Int, live: Int, upgrade: Int) -> String {
        var msg = "将导入 \(selectedCount) 张照片到照片图库\n含 \(live) 张实况照片"
        if upgrade > 0 { msg += "\n其中 \(upgrade) 张将替换已有的静态版" }
        return msg
    }

    // MARK: - 操作

    private func startScan() async {
        showCompletionSheet = false
        await photoListVM.scanPhotos(
            days: preferences.daysToImport,
            directories: preferences.selectedCameraDirectories,
            adbPath: deviceVM.adbPath,
            serial: deviceVM.selectedDevice?.serial ?? ""
        )
    }

    private func startImport() {
        let sessionDir = FileManager.createSessionTempDirectory()
        let selectedItems = photoListVM.selectedPhotos
        let shouldKeepTempFiles = preferences.keepTempFiles

        Task {
            await importVM.startImport(
                items: selectedItems,
                adbPath: deviceVM.adbPath,
                serial: deviceVM.selectedDevice?.serial ?? "",
                sessionDir: sessionDir
            )
            if !shouldKeepTempFiles {
                FileManager.cleanupSessionDirectory(sessionDir)
            }
            showCompletionSheet = true
        }
    }

    private func markImportedAndClose() {
        for path in importVM.successfullyImportedPaths {
            photoListVM.markAsImported(phonePath: path)
        }
        showCompletionSheet = false
    }
}

// MARK: - 指南步骤

struct GuideStep: View {
    let number: String; let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(number).font(.caption).fontWeight(.bold)
                .foregroundStyle(.white).frame(width: 18, height: 18)
                .background(.blue, in: Circle())
            Text(text).font(.callout)
        }
    }
}
