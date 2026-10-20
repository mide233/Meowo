# Meowo 1.0.0-alpha.8 构建产物

本目录中的二进制是 2026-10-20 在本机生成的 Alpha 构建，**不是正式发布包**。

## 最新：alpha.8（PDF 叠加方向修复、主页多选）

- Android：`meowo-1.0.0-alpha.8-android-arm64.apk`
  - Android 12+ / arm64-v8a；debug 签名（不可用于商店发布）。
  - versionCode 8，versionName `1.0.0-alpha.8`。
  - PDF 与 EPUB 均通过 MuPDF 导入为固定页书籍。
- Linux：`meowo-1.0.0-alpha.8-linux-x64.tar.gz`
  - 解压后运行 `meowo-1.0.0-alpha.8-linux-x64/bundle/meowo`。
  - 需要 GTK3、SQLite3；PDF/EPUB 不依赖 Poppler、Python 或 Chrome。

alpha.8 相对 alpha.7 新增与修复：

- 修复导入 PDF 编辑后导出时，源页背景正常但笔迹、荧光笔、文本/图片叠加层整体上下颠倒的问题；补充旋转、裁切页面的方向回归测试。
- 修复笔记页导出读取空 `sourceIndex`/`sourceAssetId` 时报 `type must be string` 的问题。
- 导出报告使用实际文档页码；普通书页和无极画布的 PDF 笔迹改为矢量。
- 导入取消 500 页硬限制，超过 500 页先提示；新增导入阶段进度条；降低页面快照 DPI 并批量写入，减少导入耗时与峰值内存。
- 预览缩略图串行渲染，降低页选择器卡顿。
- 主页支持长按/多选、批量收藏、移动、移入回收站、恢复、永久删除和清空回收站。
- 修复切换文档时 native 图像/矢量资源提前释放导致的 peer 已回收错误。
- 更新框选、荧光笔、橡皮工具图标；导入的 PDF/EPUB 源页使用白色底，不再透出笔记纸纹理。

## 已知限制

- 当前工作区锁是**独占拒绝**，不是只读第二实例；与 Q-120 的约定存在偏差（D-032）。
- Windows 的 `LockFileEx` 等价锁尚未实现。
- Android arm64 APK 未在真实设备上运行验证；当前没有连接设备。导入、导出、SAF 保存与 300 DPI 叠加耗时仍需真机验收。
- 真实手写笔、压感、掌拒、两指手势与 P95 延迟未验证。
- MuPDF 为 AGPL 依赖；发布前需完成许可证清单、源码提供方式与 CVE 跟进。
- `.meowo` 仍为预发布 JSON payload；无格式迁移、崩溃恢复、文档级锁。
- PDF 搜索/目录/链接/权限、缩略图、章节、FTS5、Windows 构建仍未完成。

校验和见 `SHA256SUMS`。
