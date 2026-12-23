# dist/ — 本地内部测试产物

本目录存放本地构建产物，**不是正式发布**。二进制（`*.apk`、`*.tar.gz`、`android-symbols/`）被 `.gitignore` 忽略，版本库只跟踪本说明与 `SHA256SUMS`。

- 当前源码版本：`1.0.0-alpha.26`。
- 目录里残留的 `1.0.0-alpha.24` 产物及其 `SHA256SUMS` 是**过期**的，不对应当前源码；需要新包请重新构建：

```bash
scripts/build_android_core.sh      # 改 C++ 或版本号后先重编 jniLibs 里的 libmeowo_core.so
scripts/build_android_apk.sh       # -> apps/meowo/build/app/outputs/flutter-apk/app-release.apk
scripts/build_linux_app.sh && scripts/package_linux_bundle.sh
```

- APK 使用 Android Debug 证书签名，仅内部测试；arm64 Release APK 预算 `< 50 MB`（alpha.26 为 34.2 MB）。
- 生成新产物后，请用 `sha256sum` 更新 `SHA256SUMS`，并删除旧版本二进制。
