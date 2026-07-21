# OPPO 实况照片导入助手

将 OPPO 手机中的实况照片（Live Photo）导入 Mac 系统相册，并自动转换为 Apple Live Photo 格式。

## 功能

- 📱 **USB 连接**：通过 ADB 连接 OPPO 手机，自动检测设备热插拔
- 🔍 **智能扫描**：按天数扫描手机照片目录（DCIM/Camera、Screenshots 等）
- 🎬 **Live Photo 检测**：自动识别 OPPO 实况照片（内嵌 MP4 的 JPEG）
- 🔄 **格式转换**：OPPO Live Photo → Apple Live Photo（JPEG + MOV 配对）
- 📥 **导入相册**：导入 macOS 系统照片 App（Photos.app）
- ✅ **去重比对**：多维度检测相册已有照片（文件名 + 大小 + 日期 + MD5）
- 🏷️ **已管理面板**：已导入 / 已排除照片独立管理，支持恢复重导入
- 🔼 **静态升级**：自动检测相册中的静态图副本，替换为 Live Photo 版本

## 系统要求

- macOS 14.0 (Sonoma) 或更高版本
- OPPO 手机需开启「开发者选项」→「USB 调试」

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

1. USB 连接 OPPO 手机 → 开启「USB 调试」
2. 手机上弹出的授权对话框选择「允许」
3. 启动 App，等待设备自动识别（1 秒内）
4. 选择扫描天数（1/3/7/14/30 天），点击「扫描照片」
5. 在缩略图列表中勾选要导入的照片
6. 点击「开始导入」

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

1. 扫描阶段只读取远端元数据，不下载图片内容
2. JPEG 预览只读取 256 KiB 文件头，直接提取约 63 KiB 的 EXIF 内嵌缩略图
3. 完整原图延迟到用户开始导入后传输；已有完整缓存时仍直接复用
4. 导入只补拉选中且未缓存的原图，JPEG/HEIC 传输关闭无效的二次压缩
5. 缓存键绑定设备、路径、大小与修改时间，避免跨目录或跨设备串图

## 项目结构

```
oppo_livephoto/
├── Sources/
│   ├── App/                    # 应用入口 + 主视图
│   ├── Models/                 # 数据模型
│   ├── Services/               # 核心服务
│   │   ├── ADBService          # ADB 命令执行
│   │   ├── PhotoDiscoveryService  # 手机照片扫描
│   │   ├── PhotoTransferService   # 文件传输
│   │   ├── LivePhotoDetector      # Live Photo 检测
│   │   ├── LivePhotoConverter     # 格式转换
│   │   └── PhotosLibraryImportService  # 相册导入 + 去重
│   ├── Utilities/              # 工具类
│   ├── ViewModels/             # MVVM 视图模型
│   └── Views/                  # SwiftUI 视图
├── Resources/                  # 内嵌 ADB 二进制 + AppIcon
├── Makefile                    # 构建脚本
└── Package.swift               # Swift Package 配置
```

## 许可

MIT License
