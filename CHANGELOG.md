# Changelog

本项目遵循语义化版本编号。公开发布前的开发历史可通过 Git 提交记录查看。

## 2.2.0 - 2026-07-22

### Changed

- 项目与 macOS 应用正式更名为 **LiveMaoPo**
- Swift Package、可执行文件、应用包、README、下载文件和 GitHub 仓库统一使用新品牌
- 保留原 Bundle ID，确保现有用户的权限、设置和缓存可以延续

## 2.1.0 - 2026-07-22

### Added

- 原生 ImageCaptureCore/PTP 连接，无需 Android 开发者模式或 USB 调试
- 独立视频扫描、稀疏首帧预览与原文件导入
- 自定义日期范围与全部媒体扫描
- Google Play Supported Devices 的离线 OPPO 系设备型号目录
- PTP 会话打开前的 Preview/Image Capture 冲突检测和自动续接
- 媒体目录枚举数量、耗时与阶段心跳

### Changed

- 重构为单一长生命周期 PTP 会话，降低 PLG110 重开会话卡住的概率
- 优化缩略图、重复校验与导入传输路径
- 改进窗口自适应布局、扫描/导入按钮优先级和媒体卡片信息

### Fixed

- 修复 OPPO 截图缺少设备或 EXIF 缩略图时显示占位图的问题
- 修复视频未进入扫描列表及首帧预览过慢的问题
- 修复设备型号代码误判、连接状态闪烁和选择勾选不同步
- 修复 Finder 中应用图标显示异常
- 修复 ImageCaptureCore 后台委托回调可能触发的 Swift 并发隔离崩溃
