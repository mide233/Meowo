#!/usr/bin/env bash
set -euo pipefail

# Installs the Android Emulator + Android 15 (API 35) x86_64 Google APIs image
# and creates a 2560x1600 tablet AVD (meowo_tablet_api35) for wide-screen,
# split-screen, Zoom Window, and stylus-event UI verification inside the devcontainer.

ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/opt/android-sdk}}"
export ANDROID_HOME
export ANDROID_SDK_ROOT="$ANDROID_HOME"

SDKMANAGER="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
AVDMANAGER="$ANDROID_HOME/cmdline-tools/latest/bin/avdmanager"

if [ ! -x "$SDKMANAGER" ] || [ ! -x "$AVDMANAGER" ]; then
  echo "Android cmdline-tools not found under $ANDROID_HOME" >&2
  exit 1
fi

AVD_NAME="${MEOWO_TABLET_AVD:-meowo_tablet_api35}"
SYS_IMG="${MEOWO_TABLET_IMAGE:-system-images;android-35;google_apis;x86_64}"

echo "Installing emulator and $SYS_IMG..."
yes | "$SDKMANAGER" --licenses >/dev/null || true
"$SDKMANAGER" --install "emulator" "$SYS_IMG"

if "$AVDMANAGER" list avd | grep -q "Name: $AVD_NAME"; then
  echo "AVD $AVD_NAME already exists."
else
  DEVICE_PROFILE="pixel_tablet"
  if ! "$AVDMANAGER" list device | grep -q '"pixel_tablet"'; then
    DEVICE_PROFILE="medium_tablet"
  fi
  echo "Creating AVD $AVD_NAME (device=$DEVICE_PROFILE)..."
  echo "no" | "$AVDMANAGER" create avd \
    --name "$AVD_NAME" \
    --package "$SYS_IMG" \
    --device "$DEVICE_PROFILE" \
    --force
fi

AVD_CFG="$HOME/.android/avd/${AVD_NAME}.avd/config.ini"
if [ -f "$AVD_CFG" ]; then
  # Ensure crisp 11" tablet landscape defaults + hardware keyboard + generous RAM.
  sed -i '/^hw\.ramSize=/d;/^hw\.keyboard=/d;/^hw\.lcd\.width=/d;/^hw\.lcd\.height=/d;/^hw\.lcd\.density=/d' "$AVD_CFG"
  cat >> "$AVD_CFG" <<'EOF'
hw.ramSize=4096
hw.keyboard=yes
hw.lcd.width=2560
hw.lcd.height=1600
hw.lcd.density=320
EOF
fi

echo "Tablet AVD ready: $AVD_NAME"
"$ANDROID_HOME/emulator/emulator" -list-avds
