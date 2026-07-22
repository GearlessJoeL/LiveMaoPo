# OPPO 实况照片导入助手

将 OPPO 手机中的照片、视频和实况照片（Live Photo）导入 Mac 系统相册，并自动转换实况照片格式。

## 2.1 更新摘要

- 完全使用 macOS 原生 PTP 连接，不需要 Android 开发者模式或 USB 调试
- 打开 PTP 会话前检测“预览”和“图像捕捉”，冲突应用退出后自动继续
- 修复部分 OPPO 截图缺少设备/EXIF 缩略图时只能显示占位图的问题
- 扫描阶段每秒显示系统枚举数量、累计耗时和日期筛选阶段，避免长时间显示“0 项”却无法判断状态
- 支持独立视频扫描、快速首帧预览和原文件导入

## 功能

- 📱 **原生 USB 连接**：通过 macOS ImageCaptureCore/PTP 自动检测设备热插拔，不需要开发者模式
- 🔍 **智能扫描**：按天数扫描手机照片目录（DCIM/Camera、Screenshots 等）
- 🎬 **Live Photo 检测**：自动识别 OPPO 实况照片（内嵌 MP4 的 JPEG）
- 🔄 **格式转换**：OPPO Live Photo → Apple Live Photo（JPEG + MOV 配对）
- 📥 **导入相册**：导入 macOS 系统照片 App（Photos.app）
- 🎞️ **独立视频**：扫描 MP4/MOV/M4V/3GP、快速显示首帧并延迟到导入时传输原视频
- ✅ **去重比对**：多维度检测相册已有照片（文件名 + 大小 + 日期 + MD5）
- 🏷️ **已管理面板**：已导入 / 已排除照片独立管理，支持恢复重导入
- 🔼 **静态升级**：自动检测相册中的静态图副本，替换为 Live Photo 版本

## 系统要求

- macOS 14.0 (Sonoma) 或更高版本
- OPPO 手机支持 USB「照片传输 (PTP)」模式

## 安装与运行

### 编译

```bash
cd oppo_livephoto
make
open OPPO实况照片导入助手.app
```

### 调试编译

```bash
make debug
```

## 使用步骤

1. USB 连接并解锁 OPPO 手机
2. USB 用途选择「照片传输 (PTP)」或「传输照片」
3. macOS 询问是否允许配件连接时选择「允许」
4. 启动 App，等待设备自动识别和系统媒体目录准备完成；如果“预览”或“图像捕捉”正在运行，按提示安全退出，App 会自动继续连接
5. 选择扫描天数（1/3/7/14/30 天），点击「扫描媒体」
6. 在缩略图列表中勾选要导入的照片或视频
7. 点击「开始导入」

## 技术原理

完整的实现链路、漏洞修补记录、缩略图失败场景与后续优化建议见
[架构与实现机制审查](docs/ARCHITECTURE_REVIEW.md)。

### OPPO Live Photo 格式

OPPO 实况照片是一个**单一 JPEG 文件**，文件结构：

```
| JPEG 静态图 | GainMap (可选) | MP4 视频 |
```

通过 XMP 元数据中的 `Container:Directory` 标记各部分的偏移和长度。

### Apple Live Photo 格式

需要**两个独立文件**：
- JPEG/HEIC 静态图（MakerNote 中写入 UUID）
- QuickTime MOV 视频（元数据中包含相同 UUID + still-image-time 轨道）

### 转换流程

1. 从 OPPO JPEG 中提取静态图部分（到 GainMap 之前）
2. 从 OPPO JPEG 中提取内嵌 MP4 视频
3. 生成共享 UUID → 写入 JPEG MakerNote + MOV 元数据
4. 通过 PhotoKit 以 `.photo` + `.pairedVideo` 资源类型导入

### 传输与预览优化

1. 每次物理连接只建立一个长生命周期 PTP 会话，避免 PLG110 重开会话卡住
2. 发现设备后等待约 2 秒，再检查“预览”和“图像捕捉”是否占用 PTP；存在冲突时不打开会话，也不会强制退出应用，待用户安全退出后自动继续
3. 扫描阶段使用系统媒体目录元数据，不下载图片内容，并实时显示目录枚举进度
   - PTP 不支持按日期向手机查询；首次连接需先读取完整媒体目录，再筛选“最近 7 天”等范围
   - 目录准备期间每秒显示已枚举数量和累计耗时，即使手机尚未返回首批项目也会明确显示会话仍在工作
4. 优先请求设备原生缩略图；JPEG 回退最多读取 512 KiB 文件头并提取 EXIF 预览；PNG 等截图没有可用缩略图时仅下载该文件一次，在本地生成预览并复用于导入
5. 完整原图和视频延迟到用户开始导入后传输
6. 缓存键绑定设备、路径、大小与修改时间，避免跨目录或跨设备串图
7. 独立视频预览固定只读取开头 3 MiB 和末尾 1 MiB，以稀疏 MP4 解码首帧，不会在预览阶段传输完整视频
8. 只有文件名/大小/日期仍无法判断的少量重复候选才下载并进行 MD5 校验

### 设备型号目录

App 内置 Google Play Supported Devices 的 OPPO、OnePlus、realme 系设备快照，
用于将 USB/PTP 返回的型号代码或设备代号转换为市场名称。运行时完全离线，不会自动联网更新。

需要手动更新时运行：

```bash
python3 scripts/update_oppo_device_catalog.py
```

脚本从 Google 官方 `supported_devices.csv` 下载数据，裁剪并生成
`Sources/SafetyCore/OPPODeviceModels.generated.swift`。生成文件应和代码一起提交。
数据来源：[Google Play supported devices](https://support.google.com/googleplay/answer/1727131)。

## 项目结构

```
oppo_livephoto/
├── Sources/
│   ├── App/                    # 应用入口 + 主视图
│   ├── Models/                 # 数据模型
│   ├── Services/               # 核心服务
│   │   ├── PTPMediaService        # USB 设备发现、媒体扫描、预览与传输
│   │   ├── LivePhotoDetector      # Live Photo 检测
│   │   ├── LivePhotoConverter     # 格式转换
│   │   └── PhotosLibraryImportService  # 相册导入 + 去重
│   ├── Utilities/              # 工具类
│   ├── ViewModels/             # MVVM 视图模型
│   └── Views/                  # SwiftUI 视图
├── Resources/                  # AppIcon 与应用资源
├── scripts/                    # 手动更新设备型号目录
├── Makefile                    # 构建脚本
└── Package.swift               # Swift Package 配置
```

## 许可

MIT License
