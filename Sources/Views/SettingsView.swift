import SwiftUI

/// 设置视图（sheet 弹出，顶栏有关闭按钮）
struct SettingsView: View {
    @Environment(ImportPreferences.self) private var preferences
    @Environment(\.dismiss) private var dismiss

    @State private var adbPathInput: String = ""
    @State private var tempDays: Double = 7
    @State private var cameraDirectoryInput: String = ""

    var body: some View {
        @Bindable var prefs = preferences

        VStack(spacing: 0) {
            // 顶栏
            HStack {
                Text("设置")
                    .font(.title2).fontWeight(.bold)
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 8)

            Divider()

            Form {
                // 基本设置
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("默认导入天数:")
                            Spacer()
                            Text("\(preferences.daysToImport) 天")
                                .fontWeight(.bold)
                                .foregroundStyle(.blue)
                        }
                        Slider(value: $tempDays, in: 1...30, step: 1)
                            .onChange(of: tempDays) { _, v in
                                preferences.daysToImport = Int(v)
                            }
                    }
                } header: {
                    Label("导入设置", systemImage: "gearshape")
                }

                // ADB 设置
                Section {
                    TextField("自定义 ADB 路径（留空自动查找）", text: $adbPathInput)
                        .font(.caption)
                        .onChange(of: adbPathInput) { _, v in
                            preferences.adbCustomPath = v
                        }
                    Text("ADB 查找顺序：自定义路径 → 应用内嵌 → Homebrew → 系统 PATH")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Label("ADB 工具", systemImage: "terminal")
                }

                // 目录设置
                Section {
                    ForEach(preferences.selectedCameraDirectories, id: \.self) { dir in
                        HStack {
                            Image(systemName: "folder").foregroundStyle(.secondary)
                            Text(dir).font(.caption)
                            Spacer()
                            if preferences.selectedCameraDirectories.count > 1 {
                                Button {
                                    preferences.selectedCameraDirectories.removeAll { $0 == dir }
                                } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    HStack {
                        TextField("添加目录", text: $cameraDirectoryInput).font(.caption)
                        Button("添加") {
                            let t = cameraDirectoryInput.trimmingCharacters(in: .whitespaces)
                            if !t.isEmpty, !preferences.selectedCameraDirectories.contains(t) {
                                preferences.selectedCameraDirectories.append(t)
                                cameraDirectoryInput = ""
                            }
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                        .disabled(cameraDirectoryInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: {
                    Label("扫描目录", systemImage: "folder")
                }

                // 高级设置
                Section {
                    Toggle("扫描独立视频", isOn: $prefs.includeVideos)
                    Toggle("保留临时文件（调试用）", isOn: $prefs.keepTempFiles)
                } header: {
                    Label("高级设置", systemImage: "wrench.adjustable")
                }

                // 关于
                Section {
                    HStack { Text("版本"); Spacer(); Text("1.1.0").foregroundStyle(.secondary) }
                    HStack { Text("最低系统"); Spacer(); Text("macOS 14.0").foregroundStyle(.secondary) }
                } header: {
                    Label("关于", systemImage: "info.circle")
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 480, height: 500)
        .onAppear {
            adbPathInput = preferences.adbCustomPath
            tempDays = Double(preferences.daysToImport)
        }
    }
}
