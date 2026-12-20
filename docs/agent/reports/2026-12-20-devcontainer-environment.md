# 开发容器环境交付与验证报告（2026-12-20）

- 分支：`dev-agent`（已合并 `feat/alpha11-reading-studio`，基线 Alpha.16 `f1f1f4c`）
- 范围：仅开发环境与文档（`.devcontainer/`、根 `.dockerignore`、`README.md`、`AGENTS.md`、`docs/agent/{README,HANDOFF}.md`、本报告）；**不修改应用源码、schema v2、协议/ARB、`dist/` 产物或生成 l10n**
- 状态：容器镜像已构建并完成容器内主要验证；本地提交、未 push、未发布（push 由负责人处理）

## 1. 交付内容

`.devcontainer/` 提供 Ubuntu 24.04 开发容器，以 uid/gid `1000` 用户 `ubuntu` 运行：

| 文件 | 作用 |
| --- | --- |
| `Dockerfile` | 安装 zsh/Oh My Zsh、系统构建依赖、Node/OpenCode、Flutter、Android SDK/NDK/JDK、MuPDF，固定版本并校验 SHA256 |
| `docker-compose.yml` | 服务 `meowo-develop`：仓库绑定挂载、X11、`/dev`、宿主机网络、`pub`/`gradle` 命名缓存卷 |
| `devcontainer.json` | Dev Containers 配置：`initializeCommand` 生成本机 override/探测宿主工具，`postCreateCommand` 初始化历史/环境/对齐 CLI |
| `zshrc` | `af-magic` 主题、常用插件、持久历史与别名 |
| `scripts/generate-local-override.sh` | 生成不入库的 `.generated/docker-compose.local.override.yml`：DISPLAY/Xauthority、代理变量、宿主 OpenCode/技能/git/ssh 挂载，以及容器路径的 Android `local.properties` 覆盖挂载 |
| `scripts/probe-host-tools.sh` | 探测宿主 `opencode`/`node`/`npm` 版本，写入 `.generated/host-tools.manifest` |
| `scripts/bootstrap-tools.sh` | 对照 manifest 在容器内对齐 `@opencode/cli` 版本（本次探测 `opencode=2.6.4`） |
| `scripts/setup-shell-history.sh` | 将 `~/.zsh_history`、`~/.bash_history` 链接到仓库内被忽略的历史文件 |
| `scripts/post-create.sh` | 创建 XDG/运行目录、复制宿主 gitconfig、输出容器能力报告 |
| `README.md` | 容器构建/初始化/进入、验证命令、Android `local.properties` 与限制说明 |
| `.gitignore` | 忽略 `.generated/`、`.zsh_history`、`.bash_history` |

根 `.dockerignore` 限制构建上下文（排除 `.git`、`.tools`、构建目录、IDE/发布二进制等）。

### 1.1 镜像内固定工具链

- **Shell**：zsh 5.9 + Oh My Zsh，主题 `ZSH_THEME="af-magic"`；插件 `git z sudo colored-man-pages extract history flutter zsh-autosuggestions zsh-completions zsh-syntax-highlighting`（语法高亮最后加载）。`fzf` CLI 通过 apt 安装，但不启用 Oh My Zsh `fzf` 插件（Ubuntu 24.04 的 fzf 0.44.1 / 精简镜像缺 `/usr/share/doc/fzf/examples/key-bindings.zsh`，启用会产生告警/无效绑定）。
- **Flutter/Dart**：Flutter `3.47.7` stable（framework `abaf9c5237`，engine `d8a2d6c768c334d53e16277f837970ffa1e2de81`），Dart `3.13.5`，安装到 `/opt/flutter`；镜像构建期 `flutter precache --linux --android` 并用仓库 `pubspec.yaml`/`pubspec.lock` 预热 `/home/ubuntu/.pub-cache`。
- **C/C++**：GCC/G++ 14.2.0（默认 `/usr/bin/gcc`、`/usr/bin/g++` 指向 14）、clang 18、CMake 3.28.3、Ninja 1.11.1、pkg-config、SQLite3 3.45.1 + JSON1、GTest 1.14。
- **Java/Android**：OpenJDK 21.0.13.1；Android SDK 位于 `/opt/android-sdk`，包含 command-line tools `13114758`、platform-tools、`platforms;android-35` 与 `android-36`、build-tools `36.0.0`、NDK `28.2.13676358`、SDK CMake `3.22.1`。
- **MuPDF**：`1.26.3` 源码与静态库位于 `/opt/mupdf/mupdf-1.26.3-source`：Linux `build/release/libmupdf.a`、`libmupdf-third.a` 与 Android arm64 `build/android/obj/local/arm64-v8a/libmupdf_core.a` 等。
- **Agent CLI**：Node `24.21.0`（官方 tarball SHA256 校验）、`@opencode/cli@2.6.4`。
- **下载校验**：Dockerfile 对 Node、Flutter、Android command-line tools、MuPDF 归档执行 SHA256 校验后使用。

### 1.2 挂载与路径隔离

- 仓库绑定挂载到 `/workspaces/Meowo`；`docker-compose.yml` 显式设置 `FLUTTER=/opt/flutter/bin/flutter`、`MEOWO_MUPDF_ROOT=/opt/mupdf/mupdf-1.26.3-source`、`ANDROID_HOME=/opt/android-sdk`、`ANDROID_NDK_HOME=/opt/android-sdk/ndk/28.2.13676358`、`JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64` 等，避免误用绑定挂载中可能存在的宿主 `.tools/`。
- `generate-local-override.sh` 生成 `.generated/android-local.properties`（`sdk.dir=/opt/android-sdk`、`flutter.sdk=/opt/flutter`、release 与版本字段取自 `pubspec.yaml`），并只读挂载覆盖 `/workspaces/Meowo/apps/meowo/android/local.properties`；宿主原文件不被容器改写。
- 宿主可选挂载：`~/.config/opencode`、`~/.local/share/opencode`、只读 `~/.agents/skills`、只读 `~/.gitconfig`（由 `post-create.sh` 复制为可写 `~/.gitconfig`）、只读 `~/.ssh`；X11 socket 与固定 `.generated/.Xauthority`；代理环境变量原样传递。
- 命名卷 `meowo-pub-cache`、`meowo-gradle-cache` 持久化 `~/.pub-cache`、`~/.gradle`；`docker compose down` 不带 `-v` 不会删除它们。

## 2. 初始化与使用

```bash
bash .devcontainer/scripts/generate-local-override.sh
bash .devcontainer/scripts/probe-host-tools.sh
docker compose -f .devcontainer/docker-compose.yml \
  -f .devcontainer/.generated/docker-compose.local.override.yml build
docker compose -f .devcontainer/docker-compose.yml \
  -f .devcontainer/.generated/docker-compose.local.override.yml up -d
docker compose -f .devcontainer/docker-compose.yml \
  -f .devcontainer/.generated/docker-compose.local.override.yml \
  exec meowo-develop zsh
```

VS Code Dev Containers 打开仓库时会自动执行 `initializeCommand` 与 `postCreateCommand`（历史链接、能力报告、OpenCode 对齐）。`scripts/verify.sh`、`scripts/build_linux_app.sh`、`scripts/build_android_apk.sh` 在容器内直接使用上述容器工具链环境变量。

## 3. 实际验证结果

以下均为本机实际运行记录，日志位于 `/tmp/opencode/`（本机临时目录，不入库）。

### 3.1 镜像构建

- 工具：Docker client/server `29.10.1`、API `1.57`。
- 初版镜像 `meowo-develop:latest` 构建成功（`/tmp/opencode/meowo-devcontainer-build.log`、重建 `/tmp/opencode/meowo-devcontainer-rebuild.log`；修正了 `fzf` 插件告警与 `pubspec.lock` 预热拷贝）。
- 主要验证运行于镜像 ID `sha256:0abd2d684f01c44df5f3a6f80291b1ba6505df8f7de1738a5e149dd2e5cea6c6`（9,505,591,542 B）。
- 之后将 Android SDK Platform 35 加入 Dockerfile（Android 构建首次运行曾由 AGP 自动安装该平台），并在末层清理 `/tmp` 后重新创建 `0700` 的 `/tmp/runtime-ubuntu`。最终镜像重新构建 exit 0（`/tmp/opencode/meowo-devcontainer-rebuild3.log`）：
  - 镜像 ID `sha256:6446ee37e12128d6ea90d58c0112177b3c32495cb0db0fcc84d65751a79fdd47`
  - 大小 `9,611,898,926 B`（约 9.61 GB）
  - 最终镜像仅新增 platform-35 与运行目录层，其余层缓存复用；未在最终镜像上重复整套 `verify.sh`，做了最终冒烟（见 3.5）。

### 3.2 容器内 Shell、工具链与挂载

日志：`/tmp/opencode/meowo-devcontainer-evidence.log`（旧验证镜像）与 `/tmp/opencode/meowo-devcontainer-final-smoke.log`（最终镜像）。

- 用户与环境：`uid=1000(ubuntu) gid=1000`、`HOME=/home/ubuntu`；`FLUTTER=/opt/flutter/bin/flutter`、`MEOWO_MUPDF_ROOT=/opt/mupdf/mupdf-1.26.3-source`、`ANDROID_HOME=/opt/android-sdk`、`JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64` 等按预期生效。
- zsh/Oh My Zsh：`zsh=5.9 theme=af-magic`；插件列表完整为 `git,z,sudo,colored-man-pages,extract,history,flutter,zsh-autosuggestions,zsh-completions,zsh-syntax-highlighting`；`compdef`、自动建议（`_zsh_autosuggest_start`）、语法高亮（`_zsh_highlight`）加载成功；`ll` 别名可用；无插件告警。
- 版本实测：Flutter `3.47.7` stable（rev `abaf9c5237`，engine `d8a2d6c7...`）、Dart `3.13.5`、CMake `3.28.3`、Ninja `1.11.1`、G++ `14.2.0`、Clang `18.1.3`、OpenJDK `21.0.13.1`、Python `3.12.3`、Node `v24.21.0`、npm `11.19.0`、OpenCode `v2.6.4`、adb `1.0.41`。
- Android SDK/NDK：`/opt/android-sdk` 下 `build-tools/36.0.0`、`platforms/android-35`、`platforms/android-36`、`ndk/28.2.13676358/ndk-build`、`cmake/3.22.1` 存在；`local.properties` 在容器内显示容器路径（`sdk.dir=/opt/android-sdk`、`flutter.sdk=/opt/flutter`、`1.0.0-alpha.17` / `17`）。
- MuPDF 静态库存在：Linux `libmupdf.a` 55,367,352 B、`libmupdf-third.a` 9,888,298 B；Android arm64 `libmupdf_core.a` 29,988,632 B（及配套第三方库）。
- 初始化脚本：`setup-shell-history.sh`、`post-create.sh`、`bootstrap-tools.sh` 执行成功；历史和 shell 文件链接到仓库 `.devcontainer/.zsh_history` / `.bash_history`；`bootstrap-tools.sh` 输出 `OpenCode already matches host: 2.6.4`；宿主 OpenCode 配置与技能目录在容器内可见；`post-create.sh` 报告 `X11: ok (DISPLAY=:0)`。

### 3.3 容器内门禁与单元/Widget 测试

在旧验证镜像的容器内执行 `flutter pub get` 后运行 `scripts/verify.sh`，结果 **exit 0**，日志 `/tmp/opencode/meowo-devcontainer-verify.log`：

- Android bridge 静态检查及脚本语法检查通过；
- C++ Debug 构建成功（仅有既有编译告警：未使用函数/参数等）；
- CTest wrapper `100% tests passed, 0 tests failed out of 1`；
- GTest 直接运行（`meowo_core_tests --gtest_brief=1`，记录于 evidence 日志）：`123 tests from 9 test suites ran`、`[ PASSED ] 123 tests`；
- `flutter gen-l10n` 通过（无生成文件差异）；
- `flutter analyze`：`No issues found! (ran in 9.3s)`；
- Flutter 测试：`00:47 +513: All tests passed!`。

### 3.4 Linux 与 Android 构建

- **Linux 构建**：容器内 `scripts/build_linux_app.sh` **exit 0**（日志 `/tmp/opencode/meowo-devcontainer-build-linux.log`），输出 `✓ Built build/linux/x64/release/bundle/meowo`。未在容器内启动 GUI 做人工交互验收。
- **Android 构建**：容器内 `scripts/build_android_apk.sh` 最终 **exit 0**（日志 `/tmp/opencode/meowo-devcontainer-build-android2.log`）：
  - 原生核心以 NDK Clang 19 构建并链接 14/14 目标；
  - 首次 Gradle `assembleRelease` 因本机网络路径（容器与宿主共享网络；解析到 `198.18.x` fake-IP，并行 TLS 握手被中断）失败，报 `Remote host terminated the handshake` / TLS 版本错误；该次失败日志 `/tmp/opencode/meowo-devcontainer-build-android.log`。在容器内用 curl 与 Java 单独访问同一 Maven 地址返回 200，确认是此网络路径的并行连接/TLS 重置而非缺少工具链。
  - 使用下面的重试环境后构建成功（先停止 Gradle daemon）：

    ```bash
    JAVA_TOOL_OPTIONS='-Dorg.gradle.workers.max=2 -Dorg.gradle.internal.repository.max.tentatives=10 -Dorg.gradle.internal.repository.max.retries=10 -Dorg.gradle.internal.repository.initial.backoff=1000' \
      scripts/build_android_apk.sh
    ```

  - 日志显示 `✓ Built build/app/outputs/flutter-apk/app-release.apk (32.7MB)`，并自动校验通过：`Verified APK: /workspaces/Meowo/apps/meowo/build/app/outputs/flutter-apk/app-release.apk (arm64-v8a, 1.0.0-alpha.17+17)`；该次 APK 32,734,574 B（SHA256 `ec22eb1fd2616253a9f77824c17adc0d13e63ec5ababa668f4c3e303d0c8ccbf`），未用于真机安装，也未替换 `dist/` 的 Alpha.17 发布产物。
  - 首次成功的 Android 构建同时让 AGP 自动安装 Android SDK Platform 35；随后已将该平台加入 Dockerfile，最终镜像预装 `platforms;android-35`。
  - 该验证过程由 `build_android_core.sh` 覆盖过被 git 跟踪的 `apps/meowo/android/app/src/main/jniLibs/arm64-v8a/libmeowo_core.so`；验证结束后已从本机备份恢复并校验 SHA256 `88bf568e1f1d9572444b0e5a5065e3712ca557b451d0f0b7698b7adf865c7911`（11,714,056 B），仓库无该文件变更。

### 3.5 最终镜像冒烟与宿主状态恢复

- 最终镜像 `6446ee...` 冒烟（`/tmp/opencode/meowo-devcontainer-final-smoke.log`）：`uid=1000 gid=1000 user=ubuntu`、`/tmp/runtime-ubuntu` 为 `drwx------ ubuntu:ubuntu`、`platforms/android-35` 与 `android-36` 存在、zsh `af-magic` 与全部插件/自动建议/语法高亮/`ll` 加载正常、Flutter `3.47.7` / Dart `3.13.5` / CMake `3.28.3` / Ninja `1.11.1` / G++ `14.2.0` / OpenJDK `21.0.13.1` / Node `v24.21.0` / OpenCode `v2.6.4` / MuPDF 库文件检查正常。
- 测试容器已停止并移除（未带 `-v`，保留两个缓存卷）；未触碰其它项目的容器（如 `flyrat...`）。
- 因仓库为绑定挂载且 Flutter/Gradle 会写入被 `.gitignore` 忽略的构建产物，验证前将宿主原忽略产物移至 `/tmp/opencode/meowo-host-backup/`，验证后删除容器生成的忽略产物并恢复宿主备份（`.dart_tool`、`.flutter-plugins-dependencies`、`apps/meowo/build`、`apps/meowo/android/.gradle`、生成 Java 目录、Linux ephemeral、`packages/meowo_core/native/build` 与 `build-android`）。核对结果：
  - 宿主 `apps/meowo/android/local.properties` SHA256 仍为 `1a6a5c108519e39c9aebb0c02fdc074c3fd20028eda37e38480e89cdcc0c73ee`；
  - 被跟踪的原生核心副本 SHA256 恢复为 `88bf568e...`；
  - 仅 `.devcontainer/`、`.dockerignore` 与文档（`README.md`、`AGENTS.md`、`docs/agent/README.md`、`docs/agent/HANDOFF.md`、本报告）有变更；`dist/` 与源码/生成 l10n 未改。

## 4. 限制与未验证项

- **设备/模拟器**：容器内未运行 Android 真机、模拟器或 `adb` 安装/交互测试；真机结论仍仅限既有 Pixel 3 XL Android 15 验证报告。容器仅验证到 APK 构建与静态校验。
- **GUI**：容器内未启动 Linux 应用窗口做人工交互验证（仅构建通过；`xvfb-run` 已提供用于无头运行）。
- **镜像验证范围**：完整 `verify.sh` 与 Linux 构建跑在验证镜像 `0abd2d...` 上；最终镜像 `6446ee...` 仅增加 platform 35 与运行目录并做了冒烟，未在最终镜像重复整套测试；后续可随时在容器内重跑 `scripts/verify.sh`。
- **平台/体积**：镜像约 9.61 GB，Dockerfile 面向 Linux x86_64 宿主（下载固定 x64 归档）；首次构建需要网络且耗时。宿主机需 Docker 与对应内核能力（compose 使用 `network_mode: host`、`privileged: true`、`/dev`、X11 挂载，与兄弟项目模式一致）。
- **网络**：本机网络路径对并行 TLS 连接不稳定；若容器内 Gradle 再次遇到同类握手失败，按 3.4 的 `JAVA_TOOL_OPTIONS` 重试命令处理；Android 首次构建依赖 Gradle/Maven/Google 仓库网络（缓存卷会保留已下载依赖）。
- **绑定挂载共享构建产物**：容器与宿主共享仓库；容器生成的 `.dart_tool/`、`build/` 等忽略文件含容器路径，切回宿主开发时如遇路径问题重跑 `flutter pub get` 即可。不要提交 `.devcontainer/.generated/`、历史文件或构建产物。
- **未做**：真实设备/其它 Android 版本/OEM、容器内真机与模拟器 E2E、完整 GUI 交互、长期稳定性/性能、推送与发布。本报告不改变 Alpha.17 应用契约、schema v2 或 `dist/` 产物状态。
