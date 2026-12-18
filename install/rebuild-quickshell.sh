#!/usr/bin/env bash
# Invoked only after the installer detects a Qt mismatch.
set -euo pipefail
source "$(dirname "$0")/qt.sh"
expected=${1:?expected Qt version}
revision=4f508be500dea6e5732cc3d50382a0048b17e7b1
deps=(cmake ninja cli11 qt6-shadertools spirv-tools wayland-protocols vulkan-headers
      qt6-base qt6-declarative qt6-svg qt6-wayland libdrm cpptrace jemalloc
      libpipewire libxcb mesa libglvnd pam polkit wayland)
missing=$(pacman -T "${deps[@]}") || [[ $? == 127 && -n $missing ]]
if [[ -n $missing ]]; then
    mapfile -t packages <<< "$missing"
    sudo pacman -S --needed --noconfirm "${packages[@]}"
fi

# Keep the current executable intact until the replacement has passed its probe.
mkdir -p "$tide_qs_dir"
work=$(mktemp -d "$tide_qs_dir/build.XXXXXXXX")
trap 'rm -r -- "$work"' EXIT
git clone --quiet --depth 1 --branch v0.3.2 --no-checkout \
    https://github.com/quickshell-mirror/quickshell.git "$work/src"
if [[ $(git -C "$work/src" rev-parse HEAD) != "$revision" ]]; then
    echo "Unexpected Quickshell source revision. Refusing to build." >&2
    exit 1
fi
git -C "$work/src" checkout --quiet --detach "$revision"
cmake -S "$work/src" -B "$work/build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_CXX_FLAGS_RELEASE="-O2 -DNDEBUG" -DBUILD_TESTING=OFF \
    -DCMAKE_INSTALL_PREFIX="$tide_qs_dir"
jobs=$(nproc)
if (( jobs > 4 )); then jobs=4; fi
cmake --build "$work/build" --target quickshell --parallel "${CMAKE_BUILD_PARALLEL_LEVEL:-$jobs}"
install -m755 "$work/build/src/quickshell" "$work/quickshell"
if ! probe_qt "$work/quickshell" || [[ $qt_runtime != "$expected" || $qt_built != "$expected" ]]; then
    echo "Rebuilt Quickshell did not verify against Qt $expected." >&2
    exit 1
fi
mv -fT "$work/quickshell" "$tide_qs_local"
