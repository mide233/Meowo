# Dev Container

Self-contained Ubuntu 24.04 development container for Meowo. It keeps the host
clean while providing the full Flutter + C++23 + Android + MuPDF toolchain, and
a configured zsh environment:

- **Shell**: zsh with Oh My Zsh, `af-magic` theme, and plugins
  `git`, `z`, `sudo`, `colored-man-pages`, `extract`, `history`,
  `flutter`, `zsh-autosuggestions`, `zsh-completions`, and
  `zsh-syntax-highlighting` (`fzf` is installed as a CLI, not an
  Oh My Zsh plugin). History is persisted in
  `.devcontainer/.zsh_history` / `.bash_history` (gitignored).
- **Flutter**: 3.47.7 stable at `/opt/flutter` (Dart 3.13.5), Linux engine
  artifacts and a warmed pub cache.
- **Native core**: GCC 14/G++ 14 (C++23), clang, CMake, Ninja, pkg-config,
  SQLite3 + JSON1, GTest.
- **MuPDF**: 1.26.3 source built for Linux (`libmupdf.a`, `libmupdf-third.a`)
  and Android arm64 static libs at `/opt/mupdf/mupdf-1.26.3-source`.
- **Android**: SDK at `/opt/android-sdk` with platform-tools, platforms 35 and
  36, build-tools 36.0.0, NDK 28.2.13676358, SDK CMake 3.22.1, and OpenJDK 21.
- **Agent CLI**: Node 24.21.0 and `@opencode/cli` 2.6.4; the host config and
  skills are mounted, and `bootstrap-tools.sh` can align the CLI to the host
  version.
- **Host conveniences**: host OpenCode config/data, `~/.agents/skills`,
  `~/.gitconfig`, `~/.ssh`, X11 socket/authority, and proxy env vars. The
  container runs as uid/gid `1000` (`ubuntu`) so bind mounts keep ownership.
- **Caches**: named Docker volumes `meowo-pub-cache` (`~/.pub-cache`) and
  `meowo-gradle-cache` (`~/.gradle`) survive container recreation.

## Layout

```
.devcontainer/
  Dockerfile
  docker-compose.yml
  devcontainer.json
  zshrc
  README.md
  .gitignore
  scripts/
    generate-local-override.sh   # host paths, X11, proxies, mounts, Android local.properties
    probe-host-tools.sh          # records host opencode/node/npm versions
    bootstrap-tools.sh           # aligns opencode inside the container
    setup-shell-history.sh       # persists zsh/bash history in the repo
    post-create.sh               # runtime dirs + capability report
```

`.devcontainer/.generated/` contains machine-local generated files and is
ignored by git.

## Build and start (CLI)

From the repository root:

```bash
bash .devcontainer/scripts/generate-local-override.sh
bash .devcontainer/scripts/probe-host-tools.sh

docker compose \
  -f .devcontainer/docker-compose.yml \
  -f .devcontainer/.generated/docker-compose.local.override.yml \
  build

docker compose \
  -f .devcontainer/docker-compose.yml \
  -f .devcontainer/.generated/docker-compose.local.override.yml \
  up -d
```

Run the one-time container setup (VS Code runs this automatically through
`postCreateCommand`):

```bash
docker compose \
  -f .devcontainer/docker-compose.yml \
  -f .devcontainer/.generated/docker-compose.local.override.yml \
  exec meowo-develop bash -lc \
  'bash .devcontainer/scripts/setup-shell-history.sh && bash .devcontainer/scripts/post-create.sh && bash .devcontainer/scripts/bootstrap-tools.sh'
```

Enter the container:

```bash
docker compose \
  -f .devcontainer/docker-compose.yml \
  -f .devcontainer/.generated/docker-compose.local.override.yml \
  exec meowo-develop zsh
```

Or open the repository in VS Code with the Dev Containers extension; the
`initializeCommand` and `postCreateCommand` run automatically.

## Quick checks

Inside the container:

```bash
zsh -lic 'echo "theme=$ZSH_THEME"; echo "plugins=${(j:,:)plugins}"'
flutter --version
dart --version
cmake --version
g++ --version
java -version
adb version
scripts/verify.sh
```

Useful build commands (see the repository README for the full list):

```bash
scripts/verify.sh --bench
scripts/stress_large_pdf.sh
scripts/build_linux_app.sh
scripts/build_android_apk.sh
```

The container sets `FLUTTER=/opt/flutter/bin/flutter` and
`MEOWO_MUPDF_ROOT=/opt/mupdf/mupdf-1.26.3-source`, so the repository scripts use
the container toolchain instead of a host `.tools/` directory that may be
visible through the bind-mounted workspace.

For headless GUI runs use `xvfb-run`; for example:

```bash
xvfb-run -a scripts/build_linux_app.sh
```

## Android local.properties

`generate-local-override.sh` writes
`.devcontainer/.generated/android-local.properties` with container paths:

```properties
sdk.dir=/opt/android-sdk
flutter.sdk=/opt/flutter
flutter.buildMode=release
flutter.versionName=<from apps/meowo/pubspec.yaml>
flutter.versionCode=<from apps/meowo/pubspec.yaml>
```

The generated file is bind-mounted over
`/workspaces/Meowo/apps/meowo/android/local.properties`, so host paths never
leak into the container and the host file is not modified.

## Notes and limitations

- The Dockerfile targets Linux x86_64 hosts and downloads pinned x64 archives
  for Node, Flutter, and Android command-line tools. `docker-compose.yml` uses
  `network_mode: host`, `/dev`, and `/tmp/.X11-unix` like the sibling
  devcontainer projects. On a host without an X11 socket, create
  `/tmp/.X11-unix` or remove that bind mount.
- Host `opencode`, `~/.config/opencode`, `~/.local/share/opencode`,
  `~/.agents/skills`, `~/.gitconfig`, and `~/.ssh` are optional; missing paths
  are skipped or ignored. `bootstrap-tools.sh` installs the host OpenCode
  version inside the container if it differs from the pinned image version
  (requires network and passwordless sudo, which the `ubuntu` user has).
- The repository is bind-mounted read-write. Flutter/Dart commands in the
  container write ignored files such as `.dart_tool/`,
  `.flutter-plugins-dependencies`, `build/`, and generated Android/Linux
  intermediate files into the workspace. Those files contain container-specific
  paths; rerun `flutter pub get` when switching back to the host if needed.
  Host `.tools/` is not used by the configured container toolchain.
- Container verification is separate from physical Android device testing.
  `adb` is installed and shares the host network namespace (and `/dev` is
  mounted), but real-device/GUI behavior must be verified explicitly when
  needed.
- On networks that reset many parallel TLS handshakes (for example a local
  proxy), the first Android Gradle dependency download may need retries with
  reduced workers, e.g.:
  `JAVA_TOOL_OPTIONS='-Dorg.gradle.workers.max=2 -Dorg.gradle.internal.repository.max.tentatives=10 -Dorg.gradle.internal.repository.max.retries=10' scripts/build_android_apk.sh`.
- `.generated/`, `.zsh_history`, and `.bash_history` are ignored; do not commit
  them. Run `docker compose down` (without `-v`) to keep the named pub/Gradle
  cache volumes.
