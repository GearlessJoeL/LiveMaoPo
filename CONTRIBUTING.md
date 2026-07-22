# Contributing

感谢你帮助改进 OPPO 实况照片导入助手。

## 开始之前

- 搜索现有 Issue，确认问题尚未被报告
- 不要上传真实照片、视频、手机序列号或包含个人信息的完整日志
- PTP 行为与手机系统版本密切相关，请记录准确的设备和环境信息

## 本地开发

```bash
swift test
make debug
```

提交 Pull Request 前请确保：

1. `swift test` 全部通过
2. Release 构建可通过 `make` 完成
3. 新增纯逻辑尽量放入 `SafetyCore` 并包含测试
4. 不提交 `.app`、`.build`、临时媒体、真机缓存或凭据
5. UI 变化在不同窗口宽度下完成检查

## 报告兼容问题

请提供：

- macOS 版本和 Mac 芯片类型
- 手机市场型号、型号代码与 ColorOS/OxygenOS/realme UI 版本
- USB 模式（应为照片传输/PTP）
- 问题发生时界面显示的阶段、数量和累计耗时
- 是否同时运行 Preview 或 Image Capture

日志中请移除设备序列号、文件名和本地路径。
