FROM ubuntu:24.04

SHELL ["/bin/bash", "-c"]

ARG DEBIAN_FRONTEND=noninteractive
ARG NODE_VERSION=24.21.0
ARG NODE_SHA256=fd8e59d5a511510f6a298afb548f18c7d2b1be404d8b4a27d94fbe49f56cb2d6
ARG OPENCODE_VERSION=2.6.4
ARG FLUTTER_VERSION=3.47.7
ARG FLUTTER_SHA256=af7455f540df951184c7953fbe3cf884766e7541dacf8571f9f582db03dd6230
ARG ANDROID_CMD_LINE_TOOLS_VERSION=13114758
ARG ANDROID_CMD_LINE_TOOLS_SHA256=7ec965280a073311c339e571cd5de778b9975026cfcbe79f2b1cdcb1e15317ee
ARG ANDROID_COMPILE_SDK=36
ARG ANDROID_BUILD_TOOLS=36.0.0
ARG ANDROID_NDK_VERSION=28.2.13676358
ARG ANDROID_SDK_CMAKE_VERSION=3.22.1
ARG MUPDF_VERSION=1.26.3
ARG MUPDF_SHA256=ab467fc2d888cd8424cdce4bc6dd7ec61f34820582ddf3769a336e6909d9a48e

ENV TZ=Asia/Shanghai \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    HOME=/home/ubuntu \
    USER=ubuntu \
    FLUTTER_ROOT=/opt/flutter \
    FLUTTER=/opt/flutter/bin/flutter \
    PUB_CACHE=/home/ubuntu/.pub-cache \
    ANDROID_HOME=/opt/android-sdk \
    ANDROID_SDK_ROOT=/opt/android-sdk \
    ANDROID_NDK_HOME=/opt/android-sdk/ndk/28.2.13676358 \
    JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64 \
    GRADLE_USER_HOME=/home/ubuntu/.gradle \
    MEOWO_MUPDF_ROOT=/opt/mupdf/mupdf-1.26.3-source \
    PATH=/opt/flutter/bin:/opt/flutter/bin/cache/dart-sdk/bin:/opt/android-sdk/cmdline-tools/latest/bin:/opt/android-sdk/platform-tools:/opt/android-sdk/build-tools/36.0.0:/usr/lib/jvm/java-21-openjdk-amd64/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# ---------------------------------------------------------------------------
# System packages (C++23 toolchain, SQLite, GTest, Flutter Linux/Android deps,
# JDK 21, zsh/dev utilities)
# ---------------------------------------------------------------------------
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        ca-certificates curl wget gnupg2 xz-utils tar unzip zip p7zip-full file \
        build-essential make pkg-config gcc-14 g++-14 clang lld \
        cmake ninja-build libsqlite3-dev sqlite3 libgtest-dev \
        libgtk-3-dev liblzma-dev libglu1-mesa libgl1-mesa-dri mesa-utils \
        xvfb xauth x11-utils x11-apps \
        openjdk-21-jdk-headless \
        python3 python3-venv python3-pip python-is-python3 \
        git git-lfs openssh-client rsync sudo zsh bash-completion \
        less tree nano vim-tiny tmux screen htop procps jq ripgrep fzf fd-find \
        libusb-1.0-0; \
    ln -sf /usr/bin/gcc-14 /usr/bin/gcc; \
    ln -sf /usr/bin/g++-14 /usr/bin/g++; \
    apt-get clean; \
    rm -rf /var/lib/apt/lists/* /tmp/*

# ---------------------------------------------------------------------------
# Node.js + OpenCode CLI
# ---------------------------------------------------------------------------
RUN set -eux; \
    curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-x64.tar.xz" \
        -o /tmp/node.tar.xz; \
    echo "${NODE_SHA256}  /tmp/node.tar.xz" | sha256sum -c -; \
    tar -xJf /tmp/node.tar.xz -C /usr/local --strip-components=1; \
    rm -f /tmp/node.tar.xz; \
    node --version; \
    npm --version; \
    npm install -g "@opencode/cli@${OPENCODE_VERSION}"; \
    opencode --version; \
    npm cache clean --force; \
    rm -rf /root/.npm

# ---------------------------------------------------------------------------
# Flutter SDK (pinned stable) + pub cache warm-up
# ---------------------------------------------------------------------------
RUN set -eux; \
    mkdir -p /opt/flutter; \
    curl -fsSL "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
        -o /tmp/flutter.tar.xz; \
    echo "${FLUTTER_SHA256}  /tmp/flutter.tar.xz" | sha256sum -c -; \
    tar -xJf /tmp/flutter.tar.xz -C /opt/flutter --strip-components=1; \
    rm -f /tmp/flutter.tar.xz; \
    chown -R ubuntu:ubuntu /opt/flutter

# ---------------------------------------------------------------------------
# Android SDK / NDK
# ---------------------------------------------------------------------------
RUN set -eux; \
    mkdir -p "${ANDROID_HOME}/cmdline-tools"; \
    curl -fsSL "https://dl.google.com/android/repository/commandlinetools-linux-${ANDROID_CMD_LINE_TOOLS_VERSION}_latest.zip" \
        -o /tmp/cmdline-tools.zip; \
    echo "${ANDROID_CMD_LINE_TOOLS_SHA256}  /tmp/cmdline-tools.zip" | sha256sum -c -; \
    unzip -q /tmp/cmdline-tools.zip -d /tmp/cmdline-tools; \
    mv /tmp/cmdline-tools/cmdline-tools "${ANDROID_HOME}/cmdline-tools/latest"; \
    rm -rf /tmp/cmdline-tools /tmp/cmdline-tools.zip; \
    (yes | sdkmanager --sdk_root="${ANDROID_HOME}" --licenses >/dev/null) || true; \
    sdkmanager --sdk_root="${ANDROID_HOME}" --install \
        "platform-tools" \
        "platforms;android-${ANDROID_COMPILE_SDK}" \
        "build-tools;${ANDROID_BUILD_TOOLS}" \
        "ndk;${ANDROID_NDK_VERSION}" \
        "cmake;${ANDROID_SDK_CMAKE_VERSION}"; \
    chown -R ubuntu:ubuntu "${ANDROID_HOME}"; \
    test -x "${ANDROID_HOME}/platform-tools/adb"; \
    test -x "${ANDROID_HOME}/ndk/${ANDROID_NDK_VERSION}/ndk-build"; \
    test -d "${ANDROID_HOME}/build-tools/${ANDROID_BUILD_TOOLS}"; \
    rm -rf /root/.android /tmp/*

# ---------------------------------------------------------------------------
# User and directories (uid/gid 1000 matches the host user)
# ---------------------------------------------------------------------------
RUN set -eux; \
    if ! id ubuntu >/dev/null 2>&1; then \
        useradd -m -u 1000 -s /bin/zsh ubuntu; \
    fi; \
    usermod -s /bin/zsh ubuntu; \
    echo 'ubuntu ALL=(ALL:ALL) NOPASSWD:ALL' > /etc/sudoers.d/ubuntu; \
    chmod 0440 /etc/sudoers.d/ubuntu; \
    mkdir -p \
        /home/ubuntu/.config \
        /home/ubuntu/.local/share \
        /home/ubuntu/.local/state \
        /home/ubuntu/.cache \
        /home/ubuntu/.agents \
        /home/ubuntu/.pub-cache \
        /home/ubuntu/.gradle \
        /opt/mupdf \
        /workspaces/Meowo \
        /tmp/runtime-ubuntu; \
    chown -R ubuntu:ubuntu /home/ubuntu /opt/mupdf /workspaces /tmp/runtime-ubuntu; \
    chmod 700 /tmp/runtime-ubuntu

USER ubuntu
WORKDIR /home/ubuntu

# ---------------------------------------------------------------------------
# MuPDF 1.26.3 (Linux + Android arm64 static libs), matching scripts/build_mupdf.sh
# ---------------------------------------------------------------------------
RUN set -eux; \
    MUPDF_DIR="${MEOWO_MUPDF_ROOT}"; \
    mkdir -p "${MUPDF_DIR}"; \
    curl -fsSL "https://mupdf.com/downloads/archive/mupdf-${MUPDF_VERSION}-source.tar.gz" \
        -o /tmp/mupdf.tar.gz; \
    echo "${MUPDF_SHA256}  /tmp/mupdf.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/mupdf.tar.gz -C "${MUPDF_DIR}" --strip-components=1; \
    rm -f /tmp/mupdf.tar.gz; \
    cd "${MUPDF_DIR}"; \
    make generate; \
    "${ANDROID_NDK_HOME}/ndk-build" -j "$(nproc)" \
        APP_BUILD_SCRIPT=platform/java/Android.mk \
        APP_PROJECT_PATH="${MUPDF_DIR}/build/android" \
        APP_PLATFORM=android-31 APP_OPTIM=release APP_ABI=arm64-v8a \
        APP_MODULES="mupdf_core \
            mupdf_thirdparty_freetype mupdf_thirdparty_gumbo \
            mupdf_thirdparty_harfbuzz mupdf_thirdparty_jbig2dec \
            mupdf_thirdparty_lcms2 mupdf_thirdparty_libjpeg \
            mupdf_thirdparty_mujs mupdf_thirdparty_openjpeg \
            mupdf_thirdparty_extract mupdf_thirdparty_brotli"; \
    make -j "$(nproc)" build=release XCFLAGS=-fPIC libs; \
    test -f build/release/libmupdf.a; \
    test -f build/release/libmupdf-third.a; \
    test -f build/android/obj/local/arm64-v8a/libmupdf_core.a

# ---------------------------------------------------------------------------
# Flutter configuration, engine artifacts, and pub cache warm-up
# ---------------------------------------------------------------------------
RUN set -eux; \
    flutter --disable-analytics || true; \
    flutter config \
        --android-sdk "${ANDROID_HOME}" \
        --jdk-dir "${JAVA_HOME}" \
        --enable-linux-desktop; \
    flutter precache --linux --android; \
    flutter --version

COPY --chown=1000:1000 apps/meowo/pubspec.yaml apps/meowo/pubspec.lock /tmp/meowo-pub-warmup/
RUN set -eux; \
    cd /tmp/meowo-pub-warmup; \
    flutter pub get; \
    cd /home/ubuntu; \
    rm -rf /tmp/meowo-pub-warmup

# ---------------------------------------------------------------------------
# Oh My Zsh + theme/plugins
# ---------------------------------------------------------------------------
RUN set -eux; \
    RUNZSH=no CHSH=no KEEP_ZSHRC=yes sh -c \
        "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended; \
    ZSH_CUSTOM_DIR="/home/ubuntu/.oh-my-zsh/custom"; \
    rm -rf "${ZSH_CUSTOM_DIR}/plugins/example"; \
    git clone --depth 1 https://github.com/zsh-users/zsh-autosuggestions \
        "${ZSH_CUSTOM_DIR}/plugins/zsh-autosuggestions"; \
    git clone --depth 1 https://github.com/zsh-users/zsh-completions \
        "${ZSH_CUSTOM_DIR}/plugins/zsh-completions"; \
    git clone --depth 1 https://github.com/zsh-users/zsh-syntax-highlighting \
        "${ZSH_CUSTOM_DIR}/plugins/zsh-syntax-highlighting"; \
    test -f /home/ubuntu/.oh-my-zsh/themes/af-magic.zsh-theme; \
    for plugin in git z sudo colored-man-pages extract history flutter; do \
        test -d "/home/ubuntu/.oh-my-zsh/plugins/${plugin}"; \
    done

COPY --chown=1000:1000 .devcontainer/zshrc /home/ubuntu/.zshrc

RUN set -eux; \
    zsh -lic 'print -r -- "zsh=$ZSH_VERSION theme=$ZSH_THEME plugins=${(j:,:)plugins}"'; \
    zsh -lic 'test -n "$ZSH_THEME" && test -f "$ZSH/themes/${ZSH_THEME}.zsh-theme"'

WORKDIR /workspaces/Meowo

# Android SDK Platform 35 is required by the Flutter/AGP dependency graph in
# addition to compileSdk 36; installing it here avoids a first-build download.
RUN set -eux; \
    sdkmanager --sdk_root="${ANDROID_HOME}" --install "platforms;android-35"; \
    test -d "${ANDROID_HOME}/platforms/android-35"; \
    rm -rf /tmp/*; \
    mkdir -p /tmp/runtime-ubuntu; \
    chmod 700 /tmp/runtime-ubuntu
