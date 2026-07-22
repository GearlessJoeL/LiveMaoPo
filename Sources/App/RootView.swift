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
    @State private var lastScannedRange: MediaDateRange?
    @State private var showCustomDatePicker = false
    @State private var customDateDraft = Date()
    @State private var customRangeIsAll = false
    @State private var showLongRangeWarning = false
    @State private var pendingScanRange: MediaDateRange?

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
        .frame(minWidth: 620, minHeight: 520)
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
        .confirmationDialog("扫描范围较大", isPresented: $showLongRangeWarning) {
            Button("继续扫描") {
                guard let range = pendingScanRange else { return }
                pendingScanRange = nil
                Task { await startScan(dateRange: range) }
            }
            Button("取消", role: .cancel) { pendingScanRange = nil }
        } message: {
            let estimate = pendingScanRange?.estimatedScanTime ?? "数分钟"
            Text("预计需要 \(estimate)。首次扫描需要读取手机媒体目录，之后会持续显示已发现数量和预览进度。请保持手机解锁与 USB 连接。")
        }
        .task {
            deviceVM.startMonitoring()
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
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                DeviceStatusBadge(deviceVM: deviceVM)
                Spacer()
                utilityButtons
            }
            HStack(spacing: 10) {
                dateRangeControl
                scanButton
                Spacer(minLength: 0)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { scanSummary }
                VStack(alignment: .leading, spacing: 6) { scanSummary }
            }
        }
    }

    private var dateRangeControl: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text("时间范围").font(.callout).foregroundStyle(.secondary)
                Picker("", selection: dateRangePickerSelection) {
                    Text("最近 1 天").tag(1)
                    Text("最近 3 天").tag(3)
                    Text("最近 7 天").tag(7)
                    Text("最近 14 天").tag(14)
                    Text("最近 30 天").tag(30)
                    Divider()
                    Text("自定义…").tag(-1)
                }
                .labelsHidden()
                .frame(width: 128)
                if preferences.dateRangeMode == .custom {
                    Button(preferences.customStartDate.formatted(.dateTime.year().month().day())) {
                        openCustomRangeEditor()
                    }
                        .font(.caption)
                        .buttonStyle(.link)
                } else if preferences.dateRangeMode == .all {
                    Button("全部照片") { openCustomRangeEditor() }
                        .font(.caption)
                        .buttonStyle(.link)
                }
            }
            if let estimate = preferences.selectedDateRange.estimatedScanTime {
                Label("预计扫描 \(estimate)", systemImage: "clock")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .fixedSize()
        .popover(isPresented: $showCustomDatePicker, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 14) {
                Text("自定义时间范围").font(.headline)
                Picker("", selection: $customRangeIsAll) {
                    Text("指定日期之后").tag(false)
                    Text("全部照片").tag(true)
                }
                .pickerStyle(.segmented)
                if !customRangeIsAll {
                    Text("将扫描这一天及之后拍摄的照片和视频")
                        .font(.caption).foregroundStyle(.secondary)
                    DatePicker(
                        "起始日期",
                        selection: $customDateDraft,
                        in: Date(timeIntervalSince1970: 0)...Date(),
                        displayedComponents: .date
                    )
                } else {
                    Text("将扫描手机目录中的全部照片和视频")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("取消") { showCustomDatePicker = false }
                    Spacer()
                    Button("应用") {
                        if customRangeIsAll {
                            preferences.dateRangeMode = .all
                        } else {
                            preferences.customStartDate = Calendar.current.startOfDay(for: customDateDraft)
                            preferences.dateRangeMode = .custom
                        }
                        showCustomDatePicker = false
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(16)
            .frame(width: 320)
        }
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
            Task { await requestScan() }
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
                Button { deviceVM.refreshDevices() } label: {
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
        ViewThatFits(in: .horizontal) {
            selectionControlsWide
            selectionControlsMenu
        }
    }

    private var selectionControlsWide: some View {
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

    private var selectionControlsMenu: some View {
        Menu {
            Button("全选新增") { photoListVM.toggleSelectAll() }
            Button("仅选实况") { photoListVM.selectOnlyLivePhotos() }
            Button("取消全选") { photoListVM.deselectAll() }
            if photoListVM.selectedCount > 0 {
                Divider()
                Button("排除选中的 \(photoListVM.selectedCount) 项") {
                    photoListVM.excludeSelected()
                }
            }
        } label: {
            Label("选择操作", systemImage: "checklist")
        }
        .menuStyle(.borderlessButton)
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
            Text(photoListVM.scanDetailText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .frame(maxWidth: 620)
            Text("首次连接需要由 macOS 读取手机的完整 PTP 目录；时间范围会在目录就绪后筛选。")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 620)
            Spacer()
        }
    }

    private var welcomePlaceholder: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: deviceVM.hasAnyDevice ? "iphone.gen3" : "cable.connector")
                    .font(.system(size: 48))
                    .foregroundStyle(deviceVM.hasAnyDevice ? Color.green : Color.secondary)
                if deviceVM.hasAnyDevice {
                    Text("手机已连接，可以开始扫描")
                        .font(.title3)
                    Text("保持手机解锁，点击上方「扫描媒体」读取照片和视频")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else {
                    Text("连接手机并切换到照片传输模式")
                        .font(.title3).fontWeight(.semibold)
                    if let issue = deviceVM.errorMessage {
                        Label(issue, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                    }
                    usageGuide
                }
            }
            .frame(maxWidth: 960)
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity, minHeight: 430)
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
                Task { await requestScan() }
            } label: {
                Label("重新扫描", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            Spacer()
        }
    }

    private var usageGuide: some View {
        VStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    ConnectionGuideStep(number: "1", icon: "lock.open", title: "解锁手机", detail: "连接 USB 并保持屏幕解锁")
                    ConnectionGuideStep(number: "2", icon: "bell", title: "打开 USB 通知", detail: "点击“正在通过 USB…”通知")
                    ConnectionGuideStep(number: "3", icon: "photo.on.rectangle", title: "选择照片传输", detail: "选择“照片传输 (PTP)”")
                    ConnectionGuideStep(number: "4", icon: "checkmark.shield", title: "允许 Mac 配件", detail: "macOS 询问时点“允许”")
                }
                VStack(spacing: 8) {
                    ConnectionGuideRow(number: "1", icon: "lock.open", title: "解锁手机", detail: "连接 USB 并保持屏幕解锁")
                    ConnectionGuideRow(number: "2", icon: "bell", title: "打开 USB 通知", detail: "点击“正在通过 USB…”通知")
                    ConnectionGuideRow(number: "3", icon: "photo.on.rectangle", title: "选择照片传输", detail: "选择“照片传输 (PTP)”")
                    ConnectionGuideRow(number: "4", icon: "checkmark.shield", title: "允许 Mac 配件", detail: "macOS 询问时点“允许”")
                }
            }
            Label("请勿选择“仅充电”；应用只会识别照片传输 (PTP) 模式", systemImage: "info.circle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(14)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - 辅助

    private var scanNeedsRefresh: Bool {
        !photoListVM.photos.isEmpty
            && lastScannedRange != nil
            && lastScannedRange != preferences.selectedDateRange
    }

    private var scanButtonTitle: String {
        if photoListVM.isScanning { return "扫描中…" }
        if photoListVM.photos.isEmpty { return "扫描媒体" }
        if scanNeedsRefresh { return "按新范围重新扫描" }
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

    private var dateRangePickerSelection: Binding<Int> {
        Binding(
            get: {
                switch preferences.dateRangeMode {
                case .recent: return preferences.daysToImport
                case .custom: return -1
                case .all: return -1
                }
            },
            set: { value in
                switch value {
                case -1:
                    openCustomRangeEditor()
                default:
                    preferences.daysToImport = value
                    preferences.dateRangeMode = .recent
                }
            }
        )
    }

    private func openCustomRangeEditor() {
        customDateDraft = preferences.customStartDate
        customRangeIsAll = preferences.dateRangeMode == .all
        showCustomDatePicker = true
    }

    private func requestScan() async {
        let range = preferences.selectedDateRange
        if range.estimatedScanTime != nil {
            pendingScanRange = range
            showLongRangeWarning = true
            return
        }
        await startScan(dateRange: range)
    }

    private func startScan(dateRange: MediaDateRange) async {
        showCompletionSheet = false
        guard let service = deviceVM.selectedService else {
            photoListVM.errorMessage = "照片设备尚未就绪，请保持手机解锁并重新选择“照片传输 (PTP)”"
            return
        }
        await photoListVM.scanPhotos(
            dateRange: dateRange,
            directories: preferences.selectedCameraDirectories,
            service: service,
            includeVideos: preferences.includeVideos
        )
        if !photoListVM.photos.isEmpty {
            lastScannedRange = dateRange
        }
    }

    private func startImport() {
        guard let service = deviceVM.selectedService else {
            photoListVM.errorMessage = "手机连接已失效，请重新连接后再次扫描"
            return
        }
        let sessionDir = FileManager.createSessionTempDirectory()
        let selectedItems = photoListVM.selectedPhotos
        let shouldKeepTempFiles = preferences.keepTempFiles

        Task {
            await importVM.startImport(
                items: selectedItems,
                service: service,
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

// MARK: - 连接指南

struct ConnectionGuideStep: View {
    let number: String
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(number)
                    .font(.caption2).fontWeight(.bold)
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(.blue, in: Circle())
                Spacer()
                Image(systemName: icon).foregroundStyle(.blue)
            }
            Text(title).font(.callout).fontWeight(.semibold)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minWidth: 150, maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
        .padding(12)
        .background(.background.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct ConnectionGuideRow: View {
    let number: String
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 10) {
            Text(number)
                .font(.caption2).fontWeight(.bold)
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(.blue, in: Circle())
            Image(systemName: icon)
                .foregroundStyle(.blue)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout).fontWeight(.semibold)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.background.opacity(0.65), in: RoundedRectangle(cornerRadius: 9))
    }
}
