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
    @State private var lastScannedDays: Int?

    private let columns = [
        GridItem(.adaptive(minimum: 124, maximum: 184), spacing: 10)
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
        .frame(minWidth: 700, minHeight: 560)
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
            Button("导入 \(photoListVM.selectedCount) 项媒体") { startImport() }
            Button("取消", role: .cancel) {}
        } message: {
            let live = photoListVM.photos.filter { $0.isSelected && $0.isLivePhoto }.count
            let video = photoListVM.photos.filter { $0.isSelected && $0.mediaKind.isVideo }.count
            let upgrade = photoListVM.photos.filter { $0.isSelected && $0.staticDuplicateInPhotosID != nil }.count
            Text(upgradeMessage(
                selectedCount: photoListVM.selectedCount,
                live: live,
                video: video,
                upgrade: upgrade
            ))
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
        ViewThatFits(in: .horizontal) {
            topControlBarWide
                .frame(minWidth: 940)
            topControlBarCompact
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var topControlBarWide: some View {
        HStack(spacing: 16) {
            DeviceStatusBadge(deviceVM: deviceVM).frame(width: 220)
            Divider().frame(height: 24)
            dateRangeControl
            scanButton
            scanSummary

            Spacer()
            utilityButtons
        }
    }

    private var topControlBarCompact: some View {
        VStack(spacing: 8) {
            HStack {
                DeviceStatusBadge(deviceVM: deviceVM)
                Spacer()
                utilityButtons
            }
            HStack(spacing: 12) {
                dateRangeControl
                scanButton
                scanSummary
                Spacer(minLength: 0)
            }
        }
    }

    private var dateRangeControl: some View {
        HStack(spacing: 4) {
            Text("最近").font(.callout).foregroundStyle(.secondary)
            Picker("", selection: Binding(get: { preferences.daysToImport },
                                           set: { preferences.daysToImport = $0 })) {
                Text("1天").tag(1); Text("3天").tag(3); Text("7天").tag(7)
                Text("14天").tag(14); Text("30天").tag(30)
            }
            .labelsHidden()
            .frame(width: 65)
            Text("的媒体").font(.callout).foregroundStyle(.secondary)
        }
        .fixedSize()
    }

    @ViewBuilder
    private var scanButton: some View {
        if photoListVM.photos.isEmpty || scanNeedsRefresh {
            scanButtonLabel
                .buttonStyle(.borderedProminent)
        } else {
            scanButtonLabel
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.secondary)
        }
    }

    private var scanButtonLabel: some View {
        Button {
            Task { await startScan() }
        } label: {
            Label(
                scanButtonTitle,
                systemImage: photoListVM.isScanning ? "hourglass" : (photoListVM.photos.isEmpty ? "magnifyingglass" : "arrow.clockwise")
            )
        }
        .disabled(
            photoListVM.isScanning
                || photoListVM.isThumbLoading
                || importVM.isImporting
                || deviceVM.selectedDevice == nil
        )
    }

    @ViewBuilder
    private var scanSummary: some View {
        if photoListVM.isScanning {
            ProgressView().scaleEffect(0.7)
            Text(photoListVM.scanStatusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else if !photoListVM.photos.isEmpty {
            if scanNeedsRefresh {
                Label("日期已更改，请重新扫描", systemImage: "exclamationmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize()
            }
            Text("共 \(photoListVM.pendingPhotos.count) 项待导入")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize()
            if photoListVM.managedPhotos.count > 0 {
                Button {
                    showManagedPhotos = true
                } label: {
                    Label("已管理 \(photoListVM.managedPhotos.count)", systemImage: "tray.full")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            if photoListVM.livePhotoCount > 0 {
                Text("实况 \(photoListVM.livePhotoCount)")
                    .font(.caption).foregroundStyle(.yellow)
            }
            if photoListVM.videoCount > 0 {
                Text("视频 \(photoListVM.videoCount)")
                    .font(.caption).foregroundStyle(.blue)
            }
            if photoListVM.staticDuplicateCount > 0 {
                Text("可升级 \(photoListVM.staticDuplicateCount)")
                    .font(.caption).foregroundStyle(.purple)
            }
            if photoListVM.isThumbLoading {
                ProgressView().scaleEffect(0.5)
                Text("预览 \(photoListVM.thumbLoadingDone)/\(photoListVM.thumbLoadingTotal)")
                    .font(.caption).foregroundStyle(.tertiary)
                    .fixedSize()
            }
        }
    }

    private var utilityButtons: some View {
        HStack(spacing: 8) {
            if let err = deviceVM.errorMessage {
                Button { Task { await deviceVM.refreshDevices() } } label: {
                    Image(systemName: "arrow.clockwise.circle").foregroundStyle(.red)
                }
                .help(err)
            }

            Button { showSettings = true } label: {
                Image(systemName: "gearshape").font(.title3)
            }
            .buttonStyle(.borderless)
            .help("设置")
        }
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
            ViewThatFits(in: .horizontal) {
                selectionToolbarWide
                    .frame(minWidth: 880)
                selectionToolbarCompact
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

            // 媒体网格（仅显示待导入的项目）
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(photoListVM.pendingPhotos) { photo in
                        PhotoThumbnail(
                            photo: photo,
                            isSelected: Binding(
                                get: { photoListVM.selectionState(for: photo.phonePath) },
                                set: { photoListVM.setSelection($0, for: photo.phonePath) }
                            ),
                            onExclude: { photoListVM.excludePhoto(phonePath: photo.phonePath) },
                            onRestore: {}  // pendingPhotos 中没有需要恢复的，此回调不使用
                        )
                    }
                }
                .padding(12)
            }
        }
    }

    private var selectionToolbarWide: some View {
        ZStack {
            HStack {
                selectionControls
                Spacer()
                selectionCount
            }
            importButton
        }
        .frame(minHeight: 34)
    }

    private var selectionToolbarCompact: some View {
        VStack(spacing: 8) {
            importButton
            HStack {
                selectionControls
                Spacer(minLength: 8)
                selectionCount
            }
        }
    }

    private var selectionControls: some View {
        HStack(spacing: 8) {
            Button("全选新增") { photoListVM.toggleSelectAll() }
            Button("仅选实况") { photoListVM.selectOnlyLivePhotos() }
            Button("取消全选") { photoListVM.deselectAll() }

            if photoListVM.selectedCount > 0 {
                Button { photoListVM.excludeSelected() } label: {
                    Label("排除 \(photoListVM.selectedCount)", systemImage: "eye.slash")
                }
                .tint(.orange)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .fixedSize()
    }

    private var selectionCount: some View {
        Text("\(photoListVM.selectedCount) 项选中")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    private var importButton: some View {
        Button {
            showImportConfirm = true
        } label: {
            Label("开始导入 \(photoListVM.selectedCount) 项", systemImage: "square.and.arrow.down")
                .fontWeight(.semibold)
                .frame(minWidth: 150)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .keyboardShortcut(.defaultAction)
        .disabled(
            photoListVM.selectedCount == 0
                || photoListVM.isThumbLoading
                || scanNeedsRefresh
                || importVM.isImporting
        )
        .help(importButtonHelp)
    }

    // MARK: - 占位

    private var scanningPlaceholder: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView().scaleEffect(1.2)
            Text(photoListVM.scanStatusText).font(.headline).foregroundStyle(.secondary)
            if let p = photoListVM.scanProgress { Text("\(p.found) 项").font(.caption).foregroundStyle(.tertiary) }
            Spacer()
        }
    }

    private var welcomePlaceholder: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "cable.connector").font(.system(size: 48)).foregroundStyle(.tertiary)
            if deviceVM.hasAnyDevice {
                Text("点击上方「扫描媒体」开始").font(.title3).foregroundStyle(.secondary)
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
            Text("所有媒体已管理").font(.title3).foregroundStyle(.secondary)
            Text("已导入 \(photoListVM.alreadyImportedCount) 项，已排除 \(photoListVM.excludedCount) 项")
                .font(.callout).foregroundStyle(.tertiary)
            Button {
                showManagedPhotos = true
            } label: {
                Label("查看已管理媒体", systemImage: "tray.full")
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
            GuideStep(number: "3", text: "点击刷新按钮或上方「扫描媒体」")
        }
        .padding().background(.quinary, in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - 辅助

    private var scanNeedsRefresh: Bool {
        !photoListVM.photos.isEmpty
            && lastScannedDays != nil
            && lastScannedDays != preferences.daysToImport
    }

    private var scanButtonTitle: String {
        if photoListVM.isScanning { return "扫描中…" }
        if photoListVM.photos.isEmpty { return "扫描媒体" }
        if scanNeedsRefresh { return "按 \(preferences.daysToImport) 天重新扫描" }
        return "重新扫描"
    }

    private var importButtonHelp: String {
        if scanNeedsRefresh { return "日期已更改，请先按新日期重新扫描" }
        if photoListVM.isThumbLoading { return "预览文件准备完成后可开始导入" }
        return "导入已选媒体"
    }

    private func upgradeMessage(selectedCount: Int, live: Int, video: Int, upgrade: Int) -> String {
        var msg = "将导入 \(selectedCount) 项媒体到照片图库\n含 \(live) 张实况照片、\(video) 个视频"
        if upgrade > 0 { msg += "\n其中 \(upgrade) 张将替换已有的静态版" }
        return msg
    }

    // MARK: - 操作

    private func startScan() async {
        showCompletionSheet = false
        let requestedDays = preferences.daysToImport
        await photoListVM.scanPhotos(
            days: requestedDays,
            directories: preferences.selectedCameraDirectories,
            adbPath: deviceVM.adbPath,
            serial: deviceVM.selectedDevice?.serial ?? "",
            includeVideos: preferences.includeVideos
        )
        if !photoListVM.photos.isEmpty {
            lastScannedDays = requestedDays
        }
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
