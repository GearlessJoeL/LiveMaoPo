# OPPO 实况照片导入助手 — 实施计划

## Context

用户需要一款 macOS 桌面应用，通过 USB 连接 OPPO 手机，获取最近 N 天（默认 7 天）的照片并导入 Mac 系统相册 App。核心挑战是：OPPO 的 Live Photo（实况照片）是内嵌 MP4 的单一 JPEG 文件，而 Apple Live Photo 需要 JPEG+MOV 配对文件。必须完成格式转换，否则导入后变成静态图片。

## 技术概要

| 项 | 选型 |
|---|------|
| 应用类型 | macOS 原生 SwiftUI App |
| 最低系统 | macOS 14.0 (Sonoma) |
| ADB 通信 | 内嵌 adb 二进制 + Process 调用 |
| 相册导入 | PhotoKit (`PHPhotoLibrary` + `PHAssetCreationRequest`) |
| 界面语言 | 中文 |

## OPPO Live Photo → Apple Live Photo 转换关键原理

### OPPO 格式
- 单个 `.jpg` 文件，包含：JPEG 静态图 + 可选 HDR GainMap + 内嵌 MP4 视频
- 识别方式：XMP 命名空间 `http://ns.oplus.com/photos/1.0/camera/`、Exif 标记 `oplus_8388608`、MP4 标记 `ftypmp42`
- 视频紧接在 JPEG EOI (`FFD9`) 之后

### Apple 格式
- 需要 **两个文件**：JPEG/HEIC 静态图 + QuickTime MOV 视频
- 通过 **共享 UUID** 关联：
  - 图片侧：Apple MakerNote 字典 key `"17"` = UUID
  - 视频侧：顶层元数据 `com.apple.quicktime.content.identifier` = UUID
  - 视频侧：定时元数据轨道 `com.apple.quicktime.still-image-time` = 0xFF

### 转换流程
1. 从 OPPO jpg 中提取静态 JPEG 部分（到 FFD9 为止）
2. 从 OPPO jpg 中提取内嵌 MP4 视频（FFD9 之后的部分）
3. 生成共享 UUID
4. 将 UUID 写入 JPEG 的 MakerNote
5. 将 MP4 重新封装为 MOV，写入 content-identifier + still-image-time
6. 通过 PhotoKit 以 `.photo` + `.pairedVideo` 资源类型导入

## 项目结构

```
oppo_livephoto/
├── OPPO LivePhoto Importer.xcodeproj
├── Sources/
│   ├── App/
│   │   ├── AppMain.swift                   # @main 入口
│   │   └── RootView.swift                  # 主导航视图
│   ├── Models/
│   │   ├── PhotoItem.swift                 # 照片元数据模型
│   │   ├── ImportPreferences.swift         # 用户设置
│   │   └── DeviceInfo.swift                # ADB 设备信息
│   ├── Services/
│   │   ├── ADBService.swift                # ADB 命令执行、设备发现
│   │   ├── PhotoDiscoveryService.swift     # 扫描手机照片
│   │   ├── PhotoTransferService.swift      # 从手机传输文件
│   │   ├── LivePhotoDetector.swift         # 检测是否为 OPPO Live Photo
│   │   ├── LivePhotoConverter.swift        # OPPO → Apple Live Photo 转换
│   │   └── PhotosLibraryImportService.swift # PhotoKit 导入相册
│   ├── Utilities/
│   │   ├── XMPParser.swift                 # 轻量 XMP 解析
│   │   ├── BinaryDataScanner.swift         # 字节模式搜索
│   │   ├── AppleMakerNoteWriter.swift      # 写入 MakerNote UUID
│   │   └── AppleLivePhotoMetadataWriter.swift # 创建 Apple Live Photo MOV
│   ├── Views/
│   │   ├── WelcomeView.swift               # 设备连接状态
│   │   ├── PhotoBrowserView.swift          # 照片网格浏览
│   │   ├── ImportProgressView.swift        # 导入进度
│   │   ├── ImportCompleteView.swift        # 导入完成摘要
│   │   ├── SettingsView.swift              # 设置
│   │   └── Components/
│   │       ├── DeviceStatusBadge.swift
│   │       ├── PhotoThumbnail.swift
│   │       └── ErrorBanner.swift
│   └── ViewModels/
│       ├── DeviceViewModel.swift
│       ├── PhotoListViewModel.swift
│       └── ImportViewModel.swift
├── Resources/
│   ├── adb                                 # 内嵌 ADB 二进制
│   ├── Assets.xcassets/                    # 图标、颜色
│   └── Localizable.xcstrings               # 中文字符串
└── README.md
```

## 数据流（用户操作流程）

1. **启动** → 定位 ADB → 启动 ADB 服务 → 检测设备
2. **设备已连接** → 显示型号/序列号 → 用户选择天数 → 点击"扫描照片"
3. **扫描** → `adb shell find /sdcard/DCIM/Camera -mtime -N -type f` → 获取文件列表
4. **检测** → 对每个 jpg 文件快速检测是否为 Live Photo（读取前 128KB 扫描标记）→ 显示网格 + 实况标记
5. **预览与选择** → 用户勾选要导入的照片 → 点击"开始导入"
6. **导入管线**（逐张处理）：
   - `adb pull` 传输到本地临时目录
   - LivePhotoDetector 确认分类
   - 若是 Live Photo：LivePhotoConverter 提取 JPEG + MP4，写入 Apple 元数据
   - PhotosLibraryImportService 导入 Photos.app
   - 清理临时文件
7. **完成** → 显示成功/失败统计 → "打开照片应用"按钮

## 实施顺序（8个阶段）

### 阶段 1：项目基础
- 创建 Xcode 项目（macOS SwiftUI, target 14.0）
- 内嵌 ADB 二进制到 Resources
- 搭建 AppMain / RootView 骨架
- 设置中文本地化 (Localizable.xcstrings)

### 阶段 2：ADB 通信层
- Process+ADB 封装（同步执行，超时控制）
- ADBService: 定位 ADB、启动服务、列出设备
- DeviceInfo 模型 + WelcomeView 界面
- 全面的错误处理（设备未连接、未授权等）

### 阶段 3：照片扫描
- PhotoItem 模型、ImportPreferences
- PhotoDiscoveryService: 构造 find 命令、解析结果
- PhotoBrowserView: LazyVGrid 照片网格 + 复选框
- PhotoListViewModel: 选择逻辑、全选/反选

### 阶段 4：Live Photo 检测
- BinaryDataScanner: 字节模式搜索（FFD9, ftypmp42）
- XMPParser: 正则提取 XMP 键值对
- LivePhotoDetector: 三级检测（oplus 标记 → XMP → 二进制扫描）
- 在缩略图上显示"实况"标记

### 阶段 5：照片传输
- 临时目录管理
- PhotoTransferService: adb pull 单文件 + tar 批量传输
- ImportProgressView 进度界面
- 重试逻辑（3次尝试）

### 阶段 6：Live Photo 转换（核心）
- 从 OPPO jpg 提取静态 JPEG（到 FFD9）
- 从 OPPO jpg 提取内嵌 MP4（FFD9 之后）
- AppleMakerNoteWriter: 通过 CGImageDestination 写入 UUID
- AppleLivePhotoMetadataWriter: AVAssetReader→AVAssetWriter 封装 MOV，添加 metadata + timed metadata track
- LivePhotoConverter: 整合上述步骤

### 阶段 7：相册导入
- PhotosLibraryImportService: 请求权限 + PHAssetCreationRequest
- 普通照片：`.photo` 资源类型
- Live Photo：`.photo` + `.pairedVideo` 资源类型
- ImportViewModel: 导入管线编排

### 阶段 8：打磨
- ImportCompleteView 结果摘要
- SettingsView 配置界面
- 失败重试、取消操作
- 大文件流式处理
- 打包 & 签名 & 公证

## 关键技术挑战与对策

| 挑战 | 对策 |
|------|------|
| ADB 未找到 | 内嵌二进制 → Homebrew 路径 → 手动配置 |
| 手机未授权 | 检测 unauthorized 状态，显示中文图文教程 |
| toybox find 不支持 -mtime | 回退到宽泛列表 + Swift 本地过滤 |
| CGImageDestination 丢失 MakerNote | 先读取全部属性，叠加覆盖 MakerApple |
| 视频编码不兼容 MOV | 使用 AVAssetReader/Writer pass-through 模式 |
| 大文件内存压力 | FileHandle 随机访问，流式处理 |
| Photos 权限被拒 | 检测拒绝状态，提供系统偏好设置链接 |

## 验证方法

1. 连接 OPPO 手机 → 启动应用 → 确认设备识别
2. 扫描最近 7 天照片 → 确认 Live Photo 正确标记
3. 选择若干照片（含 Live Photo） → 导入
4. 打开 Photos.app → 确认照片已导入
5. 长按照片 → 确认 Live Photo 动效正常
6. 对比原图和导入图 → 确认画质无损
