# 照片过滤与已管理照片面板 — 实施计划

## 目标

将照片列表重构为：
1. **主缩略图列表**：只显示待导入的照片（未导入且未排除）
2. **已管理照片面板**：独立 Sheet，显示已导入和已排除的照片，支持恢复为可导入状态

## 改动范围

### 1. PhotoListViewModel 新增属性和方法
- `pendingPhotos` — 待导入照片（未导入 + 未排除）
- `managedPhotos` — 已管理照片（已导入 + 已排除）
- `importedPhotos` — 仅已导入
- `excludedPhotosList` — 仅已排除
- `toggleSelection(phonePath:)` — 通过 ID 切换选中
- `excludePhoto(phonePath:)` — 通过 ID 排除
- `restorePhoto(phonePath:)` — 通过 ID 恢复
- `markAsNotImported(phonePath:)` — 清除已导入标记

### 2. RootView 改动
- 使用 `pendingPhotos` 替代 `photos` 渲染网格
- 点按/右键操作改为通过 phonePath 查找索引
- 新增「已管理照片」按钮 → 打开 ManagedPhotosSheet
- 更新工具栏统计显示

### 3. 新建 ManagedPhotosSheet
- 两个分区：「已导入」和「已排除」
- 每个分区显示缩略图列表
- 已排除照片：可恢复为可导入
- 已导入照片：可标记为未导入（重新变为可导入）
- 支持全选恢复操作

### 4. PhotoThumbnail 微调
- 已管理面板内的缩略图不需要选择圆圈
