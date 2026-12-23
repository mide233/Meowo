# 2026-12-19 · Alpha.10 打包与模拟器复测报告（历史）

- 状态：`Alpha.10 packaged + x86_64 emulator retest passed（历史记录：当时已覆盖重建 dist；Alpha.10 x86_64 模拟器关键项复测通过；未复测项与真机未验证见 §3/§4。Alpha.10 产物现已被 Alpha.11 覆盖并移出 dist，当前状态见 Alpha.11 报告与 HANDOFF）`
- 版本：`1.0.0-alpha.10+10`（core `1.0.0-alpha.10`）
- 说明：本报告记录并行审计加固后的版本升级、构建、打包与修复后模拟器复测；细节见 `2026-12-19-parallel-audit-hardening.md` 与 `testing.md`。

---

## 1. 产物

| 产物 | 路径 | 大小 | SHA256 |
|---|---|---:|---|
| Linux x64 包 | `dist/meowo-1.0.0-alpha.10-linux-x64.tar.gz` | 41,669,160 B | `83b22444119ca1d6fb18400b217491eb887535df0053aa8ac5dd0140e163fa6c` |
| Android arm64 APK | `dist/meowo-1.0.0-alpha.10-android-arm64.apk` | 31,853,354 B | `e57eb534d309e8a2b052cfb855dc0b6f0a5aab3ea546eaf90ed65d44865b771e` |

- 旧 Alpha.9 二进制已从 `dist/` 移除；当时 `dist/SHA256SUMS`、`dist/README.md` 已更新（**历史；现已被 Alpha.11 覆盖，旧 Alpha.10 二进制已移除**）。
- APK：package `app.meowo`，versionCode `10`，versionName `1.0.0-alpha.10`，minSdk 31，targetSdk 36；仅 `arm64-v8a`：`libapp.so` 7,668,616 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,555,720 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`。
- Linux 包解压结构 `meowo-1.0.0-alpha.10-linux-x64/bundle/meowo`；8 秒冒烟 `exit 124`（正常超时），仅 Impeller/光标主题提示，无崩溃。
- `scripts/build_android_apk.sh` 静态校验通过（`--verify-only` 检查包名/版本/单一 ABI/精确 `.so` 集合/签名）。

## 2. 自动门禁与性能回归（Alpha.10 源码）

- `scripts/verify.sh` exit 0：CTest **63/63**（7 套件）、`flutter analyze` 零问题、Flutter **86/86**、Android 文件桥静态校验、全部脚本 `bash -n` 通过。
- `scripts/bench.sh`（Release）：create 500 pages 20.27 ms；open 500-page doc 2.45 ms；load empty 0.37 ms；save 20k strokes 502.74 ms；load 20k 179.44 ms；save single avg 5.41 ms；add 64 MiB 130.43 ms；extract 64 MiB 25.84 ms；RSS after 500 pages 11.83 MiB；20k strokes / peak 144.54 MiB（含测试 JSON 夹具）。
- `scripts/stress_large_pdf.sh`：120 MiB 导入 430.41 ms、SVG 226.51 ms、矢量导出 2 页 226.49 ms（fallback 0）、峰值 RSS 16.10 MiB；329 MiB 导入 1216.71 ms、PNG 回退导出 2 页 8.82 ms、峰值 RSS 16.27 MiB。
- 构建：Linux release bundle 成功并冒烟无崩溃；Android arm64 release APK 构建成功（31,853,354 B，静态校验通过）。

## 3. 修复后模拟器复测（2026-12-19，Alpha.10 x86_64）

- 环境：AVD `meowo-audit`（Android 16/API36 x86_64，1080×2340）；临时审计 APK `/tmp/opencode/meowo-emulator/meowo-alpha10-emulator-x86_64.apk`（与 Alpha.10 源码一致，仅本地模拟器验证用；versionCode 10 / versionName 1.0.0-alpha.10；三库 libapp.so 7,930,760 B、libflutter.so 13,051,424 B、libmeowo_core.so 12,032,944 B）；证据目录 `/tmp/opencode/meowo-emulator/alpha10-shots/`（01..25 png/xml）；停止日志 `/tmp/opencode/meowo-emulator/kill-alpha10.log`。
- **通过：高亮笔 P0（绘制/保存/重开）**：Highlighter 选中后 Stroke width 14.0 pt；swipe (250,1200)→(700,1200) 800ms；绘制前目标区域黄色像素 0，绘制后 12976 px、bbox (240,1186)-(708,1213)；app CPU 0.0%、RES 222M（PID 3539），uiautomator 响应，无重影/裂图/卡死；logcat 无 FATAL/ANR/SIGSEGV/E/flutter/E/AndroidRuntime。保存后返回退出到 launcher→同进程重开（PID 3539）打开文档，区域像素 12976 且 bbox 相同；force-stop 重开（新 PID 4086）打开文档，区域像素 12976 且 bbox 相同。
- **通过：返回退出同进程重开可写 P1**：资料库按返回键退出到 launcher 后 `pidof app.meowo` 仍为 PID 3539；monkey 同进程重开进入 `app.meowo/.MainActivity`，无只读横幅；`All · 1 document`、Select/New/Import enabled+clickable=true，文档卡片仍在；之后 force-stop 重开（PID 4086）同样可写、文档仍在。
- **通过：附件 FileProvider 打开 P1**：编辑器顶栏 Export→Attachments→Add attachment，经 SAF DocumentsUI 选择 `/sdcard/Download/meowo-audit-note.txt`（44 B）；面板显示 `meowo-audit-note.txt | 44 B · Unused`；点击附件行进入系统 `com.android.intentresolver/.ChooserActivityLauncher`（可见 Chrome/HTML Viewer），无 `Unable to open attachment`/`Unexpected error`；按返回正常回到面板；附件元素也成功插入并处于 `1 selected`，选择上下文条 `Open with system app` 可用；logcat 无错误。
- **通过：SAF 同名实际文件名**：PNG 连续两次导出，Downloads 生成 `Untitled note-page-1.png`（28,150 B，16:15）与 `Untitled note-page-1 (1).png`（28,150 B，16:16）；PNG SnackBar 按设计只显示 `PNG exported`（`exportPngPage` 不含文件名，非缺陷）。`.meowo` 连续两次导出，生成 `Untitled note.meowo`（61,440 B，16:17）与 `Untitled note (1).meowo`（61,440 B，16:17）；SnackBar 第一次显示 `Exported to Untitled note.meowo`，第二次显示 **`Exported to Untitled note (1).meowo`**（实际重命名后的文件名，旧问题已修复）。PDF 报告代码同样传入 `destination.userVisiblePath`，但本次模拟器未重跑 PDF 两次。
- **模拟器已停止**：`adb -s emulator-5554 emu kill` 成功；`pgrep` 无 qemu-system/emulator/flutter_tester 残留；内存恢复（available 约 18 GiB）；AVD/系统镜像/临时目录保留，按 `testing.md` §5.2 清理。
- **未在修复后模拟器复测**：200% 字体/横屏布局、源页 PDF 批注/导出回归（由 widget/unit tests 覆盖）；PDF 导出两次同名报告 UI；完整 SAF 取消/云盘/system viewer；压感/延迟/完整掌拒。真实 Android 真机仍未验证。

## 4. 限制与诚实声明

- x86_64 模拟器仅为审计设施，不等同真实 Android arm64 真机验收；真实设备压感延迟、完整掌拒、SAF 云盘、系统 viewer、长时间稳定性仍未验证。
- APK 为 Android Debug 证书签名，不得用于商店/正式发布。
- 其余 Windows、OCR、PDF 文本层/书内搜索、完整 AGPL 文本、覆盖率/fuzz/独立安全审计等限制见 `docs/agent/README.md` 与加固报告。
