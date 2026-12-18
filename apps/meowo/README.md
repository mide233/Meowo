# Meowo 喵记（Flutter 应用）

Flutter 端界面与交互层。项目说明、构建与完整文档见仓库根目录
[`README.md`](../../README.md) 与 [`docs/agent/`](../../docs/agent/README.md)。

## 目录

- `lib/app/`：应用外壳、主题、`WorkspaceController`
- `lib/core/`：FFI 客户端、错误、强类型模型、UUID
- `lib/data/`：仓库层、增量 `SaveBatch`、导出模型
- `lib/features/library/`：资料库
- `lib/features/editor/`：编辑器控制器、画布、绘制、面板、导出任务
- `lib/l10n/`：ARB 源文件与生成代码（运行 `flutter gen-l10n` 更新）
- `lib/platform/`：Android SAF / 文件桥接
- `lib/ui/`：主题令牌与通用对话框
- `test/`：单元、集成、Widget 测试

## 开发命令

```bash
flutter pub get
flutter gen-l10n
flutter analyze
flutter test
```

运行测试时需要真实核心库：

```bash
MEOWO_CORE_LIB=../../packages/meowo_core/native/build/libmeowo_core.so flutter test
```

构建与打包请使用仓库根目录的 `scripts/verify.sh`、`scripts/build_linux_app.sh`、
`scripts/build_android_apk.sh`。
