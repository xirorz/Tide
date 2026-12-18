#!/usr/bin/env bash
# The installer can install dependencies. Login and update repairs never use sudo.
set -euo pipefail
here=$(dirname "$(readlink -f "$0")")
source "$here/qt.sh"
mode=${1:?expected Qt version or automatic repair mode}
revision=4f508be500dea6e5732cc3d50382a0048b17e7b1
automatic=0
case "$mode" in
    --after-update|--login) automatic=1 ;;
esac

# A pacman transaction changes many files before releasing its lock.
if [[ $mode == --after-update ]]; then sleep 2; fi
mkdir -p "$tide_qs_dir"
exec 9>"$tide_qs_dir/build.lock"
if (( automatic )); then
    # Share one login budget across pacman and any concurrent rebuild.
    # The background service has its own 45-minute runtime limit.
    deadline=$((SECONDS + 15))
    while :; do
        if [[ ! -e /var/lib/pacman/db.lck ]]; then
            if flock -n -E 75 9; then break; else status=$?; fi
            (( status == 75 )) || exit "$status"
        fi
        if [[ $mode == --login ]] && (( SECONDS >= deadline )); then
            exit 75 # Temporary contention. Let the launcher queue a retry.
        fi
        sleep 1
    done
else
    flock 9
fi
# Another installer or the update watcher may already have fixed this.
select_qs || { echo "Cannot inspect Quickshell" >&2; exit 1; }
if [[ $qt_runtime == "$qt_built" ]]; then exit 0; fi
expected=$qt_runtime
if (( automatic )); then
    export GIT_TERMINAL_PROMPT=0
    exec >"$tide_qs_dir/rebuild.log" 2>&1
    echo "Building Quickshell for Qt $expected at $(date -Is)"
else
    [[ $mode == "$expected" ]] || exit 1
fi

# Keep the current executable intact until the replacement has passed its probe.
work=$(mktemp -d "$tide_qs_dir/build.XXXXXXXX")
trap 'rm -r -- "$work"' EXIT
deps=(cmake ninja cli11 qt6-shadertools spirv-tools wayland-protocols vulkan-headers
      qt6-base qt6-declarative qt6-svg qt6-wayland libdrm cpptrace jemalloc
      libpipewire libxcb mesa libglvnd pam polkit wayland)
missing=$(pacman -T "${deps[@]}") || [[ $? == 127 && -n $missing ]]
if [[ -n $missing ]]; then
    mapfile -t packages <<< "$missing"
    if (( automatic )); then
        source "$here/qt-build-tools.sh"
        stage_build_tools "$work/tools" "${packages[@]}"
    else
        sudo pacman -S --needed --noconfirm "${packages[@]}"
    fi
fi
git clone --quiet --depth 1 --branch v0.3.2 --no-checkout \
    https://github.com/quickshell-mirror/quickshell.git "$work/src"
if [[ $(git -C "$work/src" rev-parse HEAD) != "$revision" ]]; then
    echo "Unexpected Quickshell source revision. Refusing to build." >&2
    exit 1
fi
git -C "$work/src" checkout --quiet --detach "$revision"
(
    # Do not let temporary libraries affect the verification or installed shell.
    if [[ -d $work/tools/usr ]]; then
        prefix="$work/tools/usr"
        export PATH="$prefix/bin:$PATH"
        export CMAKE_PREFIX_PATH="$prefix${CMAKE_PREFIX_PATH:+:$CMAKE_PREFIX_PATH}"
        export LD_LIBRARY_PATH="$prefix/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
        export PKG_CONFIG_PATH="$prefix/lib/pkgconfig:$prefix/share/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
    fi
    cmake -S "$work/src" -B "$work/build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_CXX_FLAGS_RELEASE="-O2 -DNDEBUG" -DBUILD_TESTING=OFF \
        -DCMAKE_INSTALL_PREFIX="$tide_qs_dir"
    jobs=$(nproc)
    if (( jobs > 4 )); then jobs=4; fi
    cmake --build "$work/build" --target quickshell --parallel "${CMAKE_BUILD_PARALLEL_LEVEL:-$jobs}"
)
install -m755 "$work/build/src/quickshell" "$work/quickshell"
if ! probe_qt "$work/quickshell" || [[ $qt_runtime != "$expected" || $qt_built != "$expected" ]]; then
    echo "Rebuilt Quickshell did not verify against Qt $expected." >&2
    exit 1
fi
mv -fT "$work/quickshell" "$tide_qs_local"
echo "Verified Quickshell for Qt $expected."
