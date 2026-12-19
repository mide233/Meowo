# 2026-12-19 · Alpha.10 打包与模拟器复测报告

- 状态：`Alpha.10 packaged（已覆盖重建 dist；模拟器复测待步骤 3 执行）`
- 版本：`1.0.0-alpha.10+10`（core `1.0.0-alpha.10`）
- 说明：本报告记录并行审计加固后的版本升级、构建、打包与修复后模拟器复测；细节见 `2026-12-19-parallel-audit-hardening.md` 与 `testing.md`。

---

## 1. 产物

| 产物 | 路径 | 大小 | SHA256 |
|---|---|---:|---|
| Linux x64 包 | `dist/meowo-1.0.0-alpha.10-linux-x64.tar.gz` | 41,669,160 B | `83b22444119ca1d6fb18400b217491eb887535df0053aa8ac5dd0140e163fa6c` |
| Android arm64 APK | `dist/meowo-1.0.0-alpha.10-android-arm64.apk` | 31,853,354 B | `e57eb534d309e8a2b052cfb855dc0b6f0a5aab3ea546eaf90ed65d44865b771e` |

- 旧 Alpha.9 二进制已从 `dist/` 移除；`dist/SHA256SUMS`、`dist/README.md` 已更新。
- APK：package `app.meowo`，versionCode `10`，versionName `1.0.0-alpha.10`，minSdk 31，targetSdk 36；仅 `arm64-v8a`：`libapp.so` 7,668,616 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,555,720 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`。
- Linux 包解压结构 `meowo-1.0.0-alpha.10-linux-x64/bundle/meowo`；8 秒冒烟 `exit 124`（正常超时），仅 Impeller/光标主题提示，无崩溃。
- `scripts/build_android_apk.sh` 静态校验通过（`--verify-only` 检查包名/版本/单一 ABI/精确 `.so` 集合/签名）。

## 2. 自动门禁与性能回归（Alpha.10 源码）

- `scripts/verify.sh` exit 0：CTest **63/63**（7 套件）、`flutter analyze` 零问题、Flutter **86/86**、Android 文件桥静态校验、全部脚本 `bash -n` 通过。
- `scripts/bench.sh`（Release）：create 500 pages 20.27 ms；open 500-page doc 2.45 ms；load empty 0.37 ms；save 20k strokes 502.74 ms；load 20k 179.44 ms；save single avg 5.41 ms；add 64 MiB 130.43 ms；extract 64 MiB 25.84 ms；RSS after 500 pages 11.83 MiB；20k strokes / peak 144.54 MiB（含测试 JSON 夹具）。
- `scripts/stress_large_pdf.sh`：120 MiB 导入 430.41 ms、SVG 226.51 ms、矢量导出 2 页 226.49 ms（fallback 0）、峰值 RSS 16.10 MiB；329 MiB 导入 1216.71 ms、PNG 回退导出 2 页 8.82 ms、峰值 RSS 16.27 MiB。
- 构建：Linux release bundle 成功并冒烟无崩溃；Android arm64 release APK 构建成功（31,853,354 B，静态校验通过）。

## 3. 修复后模拟器复测

**待步骤 3 执行。** 计划使用保留的 AVD `meowo-audit` 与临时构建的 x86_64 审计 APK（与 Alpha.10 源码一致，仅本地模拟器验证用）复测：高亮笔不再卡死/重影、返回退出同进程重开可写、附件打开、SAF 同名导出实际显示文件名，并回归 200% 字体/横屏布局与源页批注。复测结果、日志/截图位置与模拟器停止状态将在完成后补入本节。

## 4. 限制与诚实声明

- x86_64 模拟器仅为审计设施，不等同真实 Android arm64 真机验收；真实设备压感延迟、完整掌拒、SAF 云盘、系统 viewer、长时间稳定性仍未验证。
- APK 为 Android Debug 证书签名，不得用于商店/正式发布。
- 其余 Windows、OCR、PDF 文本层/书内搜索、完整 AGPL 文本、覆盖率/fuzz/独立安全审计等限制见 `docs/agent/README.md` 与加固报告。
