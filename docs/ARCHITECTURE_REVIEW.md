# 架构与实现机制审查

## 1. 当前实现机制

应用采用 SwiftUI + Observation 的 MVVM 结构，主链路如下：

```text
DeviceViewModel
  └─ ADBService：定位 ADB、轮询设备

PhotoListViewModel
  ├─ PhotoDiscoveryService：远端 find/stat、图片 EXIF 预览、视频稀疏首帧
  ├─ PhotosLibraryImportService：读取 Photos 近期资产、重复性确认
  └─ PhotoItem：保存图片/视频类型、预览、选择和匹配状态

ImportViewModel
  ├─ PhotoTransferService：补拉未缓存的选中原图
  ├─ LivePhotoDetector：OPPO 标记 + XMP 分类
  ├─ LivePhotoConverter：拆 JPEG/MP4、写 Apple 配对元数据
  └─ PhotosLibraryImportService：普通照片、独立视频或 Live Photo 入库
```

OPPO 实况照片是 JPEG、可选 GainMap 与尾部 MP4 的单文件容器。转换器从 XMP 的 `Container:Directory` 读取各段长度，拆出 JPEG 和 MP4，给二者写入共享 asset identifier，再以 PhotoKit 的 `.photo` 和 `.pairedVideo` 资源类型创建 Apple Live Photo。

## 2. 本轮已修补的逻辑与技术问题

| 级别 | 问题 | 修补结果 |
|---|---|---|
| 严重 | 升级 Live Photo 前先删除 Photos 中的静态原图，转换或导入失败会丢数据 | 改为 Live Photo 成功入库后再删除静态图；删除失败时保留两份 |
| 严重 | 自定义目录、手机文件名直接拼接进 ADB shell | 所有远端路径统一进行 POSIX 单引号转义 |
| 高 | AppleScript 直接插入文件路径和 Photos ID | 改为 `on run argv` 参数传递，不再生成可注入的脚本文本 |
| 高 | 缓存只使用 basename，不同目录/设备的同名照片会串图甚至导错文件 | 缓存哈希加入设备序列号、完整路径、大小和修改时间 |
| 高 | Photos MD5 导出把目标当文件而非目录，校验可能始终失败 | 为每个资产建立独立导出目录，并对实际导出文件计算哈希 |
| 高 | XMP 长度可造成负索引或非法 Data 切片 | 在切片前验证 MP4、GainMap、JPEG 的完整范围和媒体签名 |
| 中 | `ls` 回退路径没有执行承诺的日期过滤 | 元数据返回后统一在 Swift 侧再次应用截止日期 |
| 中 | 设置里的自定义 ADB 路径没有传给设备服务 | 设置变化会更新设备服务并立即重新探测 |
| 中 | 取消按钮立即把 UI 标成结束，但后台当前任务仍运行 | 取消阶段保持 importing 状态，当前安全点退出后才结束 |
| 中 | Photos 大结果先 `waitUntilExit` 再读管道，可能因缓冲区填满死锁 | 复用持续排空 stdout/stderr 的进程执行器 |
| 中 | Swift 6 可观察对象跨线程修改 | ViewModel 统一主 actor 隔离，阻塞 ADB 操作移出 UI actor |
| 中 | 设备型号代码只能靠单条硬编码识别 | 内置 Google Play 官方 OPPO/OnePlus/realme 快照，共 1,941 个型号/设备代号，并提供 Python 手动更新器 |
| 中 | 视频的文件名+日期歧义重复错误进入 Live Photo 二次判断 | 独立视频直接进入 MD5 校验，不使用 Live Photo 升级语义 |

## 3. 缩略图不能展示的情况

即使代码正确，以下外部情况仍可能只显示占位图：

- USB 断开、设备变为 unauthorized/offline、ADB 服务重启或命令超过超时。
- 文件在 `stat` 后仍被相机应用写入，导致远端大小/修改时间变化；新缓存键会避免使用旧内容，但本次传输仍可能失败。
- JPEG/HEIC/DNG 本身损坏，或扩展名与实际编码不符。
- 文件损坏或系统 ImageIO 不支持该编码时，完整传输后仍无法生成缩略图。
- 独立视频的 MP4 元数据不在首尾 4 MiB 内、编码不受 AVFoundation 支持，或 2.8 秒预算耗尽时，视频保留占位图。
- 手机存储权限变化、目录不可读、文件在扫描后被删除或移走。
- 极慢 USB 链路在 90 秒完整拉取窗口内无法完成。

当前 UI 会保留文件卡片和基本信息，不会因单张解码失败中断整批扫描。后续可把内部失败原因细分为“传输失败 / 编码不支持 / 文件损坏”，并在卡片上提供单张重试。

## 4. 本轮传输性能优化

- 预览：对 JPEG 只拉取 256 KiB 文件头并安全解析 IFD1 中的 EXIF 内嵌缩略图；无内嵌预览时才回退完整文件。
- 视频预览：优先读取 Android MediaStore 小图；PLG110 的旧缩略图表为空时，只读取视频开头 3 MiB 与末尾 1 MiB，构造临时稀疏 MP4 后解码首帧。完整视频只在用户确认导入后传输。
- 并发：快速预览使用四路有界任务；完整文件传输对短暂的 ADB 断连最多重试两次。
- 选择后传输：仅在导入阶段补拉没有完整缓存的选中项，未选照片不再必然消耗完整传输流量。
- 缓存：完整缓存同时验证标识与期望大小，扫描、预览和导入之间安全复用。
- ADB：对已经压缩的图片使用 `adb pull -Z`，避免无收益的传输压缩；旧版 platform-tools 自动回退。
- 重复校验：手机端 MD5 每 30 条分批，避免远端 shell 命令长度溢出；Mac 端每次读取 1 MiB 做流式 MD5，降低峰值内存。
- Photos 查询：持续排空进程管道，避免大量近期资产输出时卡死。
- 导入：扫描预览已缓存完整文件时直接复用；会话结束自动清理临时转换文件，调试设置可选择保留。

### PLG110 真机结果（2026-07-21）

- 最近 7 天单目录扫描：5 个媒体文件、其中 1 个视频，耗时 2.599 秒。
- 最近一年单目录扫描：704 个媒体文件、其中 43 个视频，耗时 14.165 秒。
- 三个不同体积视频（约 5.5 MB、16.7 MB、925 MB）的首帧分别为 0.296、0.346、0.316 秒。
- 同批视频预览实测约 0.49 秒/个，均低于 3 秒上限；生成结果均通过 ImageIO/JPEG 校验。

## 5. 后续架构优化建议

### P1：可观测、可重试的传输任务

把当前 `ThumbnailResult` 扩展为带错误类型、重试次数、字节数和耗时的 `TransferOutcome`，由一个 `TransferCoordinator` actor 管理队列、并发度和设备断线恢复。这样可以做自适应并发：USB 3/高端设备提高到 4，连续超时则降到 1–2。

### P1：协议化服务与集成测试

为 ADB、Photos Library、文件系统抽象协议，通过依赖注入给 ViewModel。当前核心服务仍以具体类型创建，难以模拟“中途断线”“导入成功但删除失败”等关键故障。协议化后应加入升级顺序、取消、重复匹配和缓存失效的自动化测试。

### P2：持久化扫描索引

用 SQLite/SwiftData 保存 `(deviceSerial, path, size, mtime, hash, PhotosID)`。重复扫描时只处理发生变化的文件，避免每次重新执行全部 `stat`、缩略图和 Photos 比对。需要设计 Photos 资产被用户删除后的失效策略，因此不在本轮直接引入。

### P2：准备与入库流水线

对选中项采用最多两路并发的“传输/检测/转换”准备队列，Photos 写入保持串行。转换目前会把单个容器完整读入内存，所以并发度必须受内存预算约束；更进一步可把 JPEG/MP4 拆分改为 FileHandle 分段流式复制。

### P2：减少 AppleScript 依赖

普通照片导入和去重查询仍部分依赖 Photos AppleScript。长期可评估统一使用 PhotoKit，并用 `PHAssetResource` 获取原始资源信息。这样错误模型、权限和并发控制更一致，但需要重新验证原始文件名/大小语义以及 macOS Photos 的兼容性。
