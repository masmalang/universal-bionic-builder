#!/usr/bin/env bash
# =============================================================================
# Universal Package-Agnostic Android Bionic Build Orchestrator
# Supports both single-pass builds and 3-Stage Layered Parallel Matrix CI:
#   --stage all          (default) build + package everything
#   --stage build-only   only compile .deb packages into ./output/
#   --stage package-only only merge ./output/*.deb into dist/ artifacts
#   --packages <a,b,c>   override package list for a specific CI shard
#
# Produces:
#   dist/<TARGET_APP_PACKAGE>/assets/bionic_bootstrap_<arch>.tar.gz
#   dist/<TARGET_APP_PACKAGE>/jniLibs/<abi>/lib*.so (W^X / targetSdk >= 29)
#   dist/<TARGET_APP_PACKAGE>/local-repo/ (offline APT repository + bundles)
#   dist/<TARGET_APP_PACKAGE>/android-module/ (BionicContainerEngine SDK)
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_APP_PACKAGE="kusnadi.ai.mcp.agent"
TARGET_ARCHS="aarch64"
CUSTOM_REPO_URL=""
BUILD_TIER="full"
BUILD_STAGE="all"
CUSTOM_PACKAGES=""
CUSTOM_EXTRA_PACKAGES="${CUSTOM_EXTRA_PACKAGES:-}"
NO_DOCKER="false"

CORE_BOOTSTRAP_PACKAGES="bash,coreutils,curl,wget,ca-certificates,apt,dpkg,tar,xz-utils,gzip,zip,unzip,7zip,grep,sed,gawk,findutils,procps,psmisc"
EXTENDED_RUNTIME_PACKAGES="nodejs-lts,python,php,lua54,ruby"
EXTENDED_MEDIA_DB_PACKAGES="ffmpeg,sqlite,openssh,imagemagick,jq,ripgrep,fd,tree,git,gh"
EXTENDED_ANDROID_PACKAGES="openjdk-17,openjdk-21,kotlin,gradle,maven,ant,aapt,aapt2,apksigner,dx,ecj,apktool,jadx,android-tools"
EXTENDED_NATIVE_PACKAGES="clang,llvm,lld,cmake,ninja,make,autoconf,automake,pkg-config,binutils,patchelf,ndk-sysroot,wasi-libc"
SUPER_LANG_EXTRA_PACKAGES="rust,golang,zig,perl,elixir,erlang,deno,bun,scala,groovy"
SUPER_RE_DECOMPILE_PACKAGES="radare2,rizin,gdb,strace,ltrace,binwalk,yara,capstone,upx,hexedit,dex2jar,jadx,apktool,patchelf"
SUPER_DB_DEVOPS_PACKAGES="postgresql,mariadb,redis,nginx,socat,netcat-openbsd,nmap,tmux,neovim,fzf,htop,bat,eza,caddy,haproxy"

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Options:
  --package <pkg>               Target Android application ID (default: kusnadi.ai.mcp.agent)
  --arch <archs>                Comma-separated arches: aarch64[,arm,x86_64,i686] (default: aarch64)
  --repo-url <url>              Optional secondary remote APT repository URL
  --tier <minimal|full|super-full>  Build tier (default: full)
  --stage <all|build-only|package-only>  Pipeline stage mode (default: all)
  --packages <list>             Comma-separated custom package list (for CI domain shards)
  --extra-packages <list>       Optional extra packages appended to tier & bundled separately
  --no-docker                   Build directly in current host environment (for CI/native)
  -h, --help                    Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --package) TARGET_APP_PACKAGE="$2"; shift 2 ;;
    --arch) TARGET_ARCHS="$2"; shift 2 ;;
    --repo-url) CUSTOM_REPO_URL="$2"; shift 2 ;;
    --tier) BUILD_TIER="$2"; shift 2 ;;
    --stage) BUILD_STAGE="$2"; shift 2 ;;
    --packages) CUSTOM_PACKAGES="$2"; shift 2 ;;
    --extra-packages) CUSTOM_EXTRA_PACKAGES="$2"; shift 2 ;;
    --no-docker) NO_DOCKER="true"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

case "$BUILD_STAGE" in
  all|build-only|package-only) ;;
  *) echo "[ERROR] Invalid --stage '${BUILD_STAGE}'. Must be all, build-only, or package-only." >&2; exit 1 ;;
esac

export TARGET_APP_PACKAGE
export TERMUX_APP__PACKAGE_NAME="$TARGET_APP_PACKAGE"
export TERMUX_APP__DATA_DIR="/data/data/${TARGET_APP_PACKAGE}"
export TERMUX_BASE_DIR="${TERMUX_APP__DATA_DIR}/files"
export TERMUX_PREFIX="${TERMUX_BASE_DIR}/usr"
export TERMUX_ANDROID_HOME="${TERMUX_BASE_DIR}/home"
export TERMUX_CACHE_DIR="${TERMUX_BASE_DIR}/cache"
export CUSTOM_REPO_URL
export TERMUX_USE_CCACHE=1

DIST_DIR="${SCRIPT_DIR}/dist/${TARGET_APP_PACKAGE}"
ASSETS_DIR="${DIST_DIR}/assets"
JNILIBS_DIR="${DIST_DIR}/jniLibs"
LOCAL_REPO_DIR="${DIST_DIR}/local-repo"
ANDROID_MODULE_DIR="${DIST_DIR}/android-module"
CACHE_ROOT="${SCRIPT_DIR}/.build-cache"
mkdir -p "${SCRIPT_DIR}/output" "${CACHE_ROOT}/ccache" "${CACHE_ROOT}/cargo" "${CACHE_ROOT}/rustup"

echo "┌──────────────────────────────────────────────┐"
echo "│         UNIVERSAL BIONIC BUILDER             │"
echo "├──────────────────────────────────────────────┤"
printf "│  Package : %-33s │\n" "${TARGET_APP_PACKAGE}"
printf "│  Archs   : %-33s │\n" "${TARGET_ARCHS}"
printf "│  Tier    : %-33s │\n" "${BUILD_TIER}"
printf "│  Stage   : %-33s │\n" "${BUILD_STAGE}"
echo "└──────────────────────────────────────────────┘"
[[ -n "$CUSTOM_PACKAGES" ]] && echo "  Shard    : ${CUSTOM_PACKAGES}"
echo "  Output   : ${DIST_DIR}"

arch_to_abi() {
  case "$1" in
    aarch64) echo "arm64-v8a" ;;
    arm) echo "armeabi-v7a" ;;
    x86_64) echo "x86_64" ;;
    i686) echo "x86" ;;
    *) echo "$1" ;;
  esac
}

run_builder() {
  local cmd="$1"
  if [[ "$NO_DOCKER" == "true" ]]; then
    export CCACHE_DIR="${CACHE_ROOT}/ccache"
    export CARGO_HOME="${CACHE_ROOT}/cargo"
    export RUSTUP_HOME="${CACHE_ROOT}/rustup"
    export TERMUX_USE_CCACHE=1
    bash -lc "$cmd"
  else
    if ! command -v docker >/dev/null 2>&1; then
      echo "[ERROR] docker is required on the build host (or pass --no-docker on a configured Linux/NDK host)." >&2
      exit 2
    fi
    TERMUX_BUILDER_IMAGE_NAME="${TERMUX_BUILDER_IMAGE_NAME:-ghcr.io/termux/package-builder}"

    local inner_script="${SCRIPT_DIR}/.ci-inner-build.sh"
    {
      echo '#!/usr/bin/env bash'
      echo 'set -euo pipefail'
      echo 'cd /home/builder/termux-packages'
      echo "export TARGET_APP_PACKAGE='${TARGET_APP_PACKAGE}'"
      echo "export TERMUX_APP__PACKAGE_NAME='${TARGET_APP_PACKAGE}'"
      echo "export CUSTOM_REPO_URL='${CUSTOM_REPO_URL}'"
      echo "export RUST_SKIP_WASM_AND_DEV='${RUST_SKIP_WASM_AND_DEV:-true}'"
      echo 'export TERMUX_USE_CCACHE=1'
      echo 'export CCACHE_DIR=/home/builder/.ccache'
      echo 'export CCACHE_MAXSIZE=4G'
      echo 'export CARGO_HOME=/home/builder/.cargo'
      echo 'export RUSTUP_HOME=/home/builder/.rustup'
      echo 'if command -v ccache >/dev/null 2>&1; then ccache -z || true; fi'
      echo "$cmd"
      echo 'if command -v ccache >/dev/null 2>&1; then ccache -s || true; fi'
    } > "$inner_script"
    chmod 0755 "$inner_script"

    docker run --rm -u 0:0 \
      --privileged \
      --device /dev/fuse \
      --cap-add SYS_ADMIN \
      --security-opt apparmor=unconfined \
      --security-opt seccomp=unconfined \
      -v "${SCRIPT_DIR}:/home/builder/termux-packages" \
      -v "${CACHE_ROOT}/ccache:/home/builder/.ccache" \
      -v "${CACHE_ROOT}/cargo:/home/builder/.cargo" \
      -v "${CACHE_ROOT}/rustup:/home/builder/.rustup" \
      -e "TARGET_APP_PACKAGE=${TARGET_APP_PACKAGE}" \
      -e "TERMUX_APP__PACKAGE_NAME=${TARGET_APP_PACKAGE}" \
      -e "CUSTOM_REPO_URL=${CUSTOM_REPO_URL}" \
      -e "RUST_SKIP_WASM_AND_DEV=${RUST_SKIP_WASM_AND_DEV:-true}" \
      -e "TERMUX_USE_CCACHE=1" \
      -w /home/builder/termux-packages \
      "${TERMUX_BUILDER_IMAGE_NAME}" \
      bash -lc "mkdir -p '/data/data/${TARGET_APP_PACKAGE}/files/usr' '/data/data/${TARGET_APP_PACKAGE}/files/home' '/data/data/${TARGET_APP_PACKAGE}/files/cache' '/home/builder/termux-packages/output' '/home/builder/.ccache' '/home/builder/.cargo' '/home/builder/.rustup' && chown -R builder:builder '/data/data/${TARGET_APP_PACKAGE}' '/home/builder/termux-packages/output' '/home/builder/.ccache' '/home/builder/.cargo' '/home/builder/.rustup' && exec su -s /bin/bash builder /home/builder/termux-packages/.ci-inner-build.sh"
    local rc=$?
    rm -f "$inner_script"
    return $rc
  fi
}

IFS=',' read -ra ARCH_LIST <<< "$TARGET_ARCHS"
if [[ -n "$CUSTOM_PACKAGES" ]]; then
  ALL_PACKAGES="${CUSTOM_PACKAGES}"
elif [[ "$BUILD_TIER" == "minimal" ]]; then
  ALL_PACKAGES="${CORE_BOOTSTRAP_PACKAGES}"
elif [[ "$BUILD_TIER" == "super-full" ]]; then
  ALL_PACKAGES="${CORE_BOOTSTRAP_PACKAGES},${EXTENDED_RUNTIME_PACKAGES},${EXTENDED_MEDIA_DB_PACKAGES},${EXTENDED_ANDROID_PACKAGES},${EXTENDED_NATIVE_PACKAGES},${SUPER_LANG_EXTRA_PACKAGES},${SUPER_RE_DECOMPILE_PACKAGES},${SUPER_DB_DEVOPS_PACKAGES}"
else
  ALL_PACKAGES="${CORE_BOOTSTRAP_PACKAGES},${EXTENDED_RUNTIME_PACKAGES},${EXTENDED_MEDIA_DB_PACKAGES},${EXTENDED_ANDROID_PACKAGES},${EXTENDED_NATIVE_PACKAGES}"
fi

if [[ -z "$CUSTOM_PACKAGES" && -n "$CUSTOM_EXTRA_PACKAGES" ]]; then
  ALL_PACKAGES="${ALL_PACKAGES},${CUSTOM_EXTRA_PACKAGES}"
fi

IFS=',' read -ra PKG_LIST <<< "$ALL_PACKAGES"

for arch in "${ARCH_LIST[@]}"; do
  abi="$(arch_to_abi "$arch")"

  # ---------------------------------------------------------------------------
  # BUILD STAGE (runs in `all` or `build-only`)
  # ---------------------------------------------------------------------------
  if [[ "$BUILD_STAGE" == "all" || "$BUILD_STAGE" == "build-only" ]]; then
    echo "[1/4] Building packages for arch=${arch} (abi=${abi})..."
    build_cmds="set -euo pipefail; BUILT=0; FAILED=''; "
    build_cmds+="export LDFLAGS=\"\${LDFLAGS:-} -Wl,-rpath,${TERMUX_PREFIX}/lib:\\\$ORIGIN -Wl,--enable-new-dtags\"; "
    for pkg in "${PKG_LIST[@]}"; do
      pkg="$(echo "$pkg" | tr -d '[:space:]')"
      [[ -z "$pkg" ]] && continue
      # Resolve subpackages (e.g. aapt2 lives under packages/aapt/aapt2.subpackage.sh)
      if [[ -d "${SCRIPT_DIR}/packages/${pkg}" ]]; then
        build_cmds+="echo '>>> Building ${pkg}'; if ./build-package.sh --reuse-built-packages -a ${arch} -o /home/builder/termux-packages/output ${pkg}; then BUILT=\$((BUILT+1)); else echo '[ERROR] Build failed: ${pkg}'; FAILED=\"\$FAILED ${pkg}\"; fi; rm -rf \"/home/builder/.termux-build/${pkg}/src\" \"/home/builder/.termux-build/${pkg}/build\" \"/home/builder/.termux-build/${pkg}/tmp\" \"/home/builder/.termux-build/${pkg}/massage\" \"/home/builder/.termux-build/${pkg}/package\" 2>/dev/null || true; echo \"    [DISK] \$(df -h / | awk 'NR==2 {print \$4\" free / \"\$5\" used\"}')\"; "
      elif [[ "$pkg" == "aapt2" && -d "${SCRIPT_DIR}/packages/aapt" ]]; then
        build_cmds+="echo '>>> Building aapt (includes aapt2)'; if ./build-package.sh --reuse-built-packages -a ${arch} -o /home/builder/termux-packages/output aapt; then BUILT=\$((BUILT+1)); else echo '[ERROR] Build failed: aapt2'; FAILED=\"\$FAILED aapt2\"; fi; rm -rf \"/home/builder/.termux-build/aapt/src\" \"/home/builder/.termux-build/aapt/build\" \"/home/builder/.termux-build/aapt/tmp\" \"/home/builder/.termux-build/aapt/massage\" \"/home/builder/.termux-build/aapt/package\" 2>/dev/null || true; echo \"    [DISK] \$(df -h / | awk 'NR==2 {print \$4\" free / \"\$5\" used\"}')\"; "
      else
        build_cmds+="echo '[WARN] Package recipe not found: ${pkg}'; "
      fi
    done
    build_cmds+="echo \"=== SUMMARY [${arch}]: built=\$BUILT failed=\$FAILED ===\"; test \"\$BUILT\" -gt 0"
    run_builder "$build_cmds"

    DEB_COUNT=$(find "${SCRIPT_DIR}/output" -maxdepth 1 -name "*.deb" | wc -l)
    echo "    Total .deb files currently in output/: ${DEB_COUNT}"
    if [[ "$DEB_COUNT" -eq 0 ]]; then
      echo "[FATAL] Zero .deb packages were produced in ${SCRIPT_DIR}/output! Aborting." >&2
      exit 1
    fi
  fi

  # Skip packaging if this run is a build-only shard
  if [[ "$BUILD_STAGE" == "build-only" ]]; then
    echo "[OK] Stage build-only finished for arch=${arch}."
    continue
  fi

  # ---------------------------------------------------------------------------
  # PACKAGE STAGE (runs in `all` or `package-only`)
  # ---------------------------------------------------------------------------
  mkdir -p "$ASSETS_DIR" "$JNILIBS_DIR" "$LOCAL_REPO_DIR" "$ANDROID_MODULE_DIR"

  DEB_COUNT=$(find "${SCRIPT_DIR}/output" -maxdepth 1 -name "*.deb" | wc -l)
  echo "    Merging ${DEB_COUNT} .deb files for arch=${arch}..."
  if [[ "$DEB_COUNT" -eq 0 ]]; then
    echo "[FATAL] Zero .deb packages found in ${SCRIPT_DIR}/output! Refusing to publish dummy output." >&2
    exit 1
  fi

  echo "[2/4] Packaging Artifact A (assets/bionic_bootstrap_${arch}.tar.gz)..."
  STAGE_DIR="${DIST_DIR}/.stage-${arch}"
  rm -rf "$STAGE_DIR"
  mkdir -p "${STAGE_DIR}/usr/bin" "${STAGE_DIR}/usr/lib" "${STAGE_DIR}/usr/etc/apt/apt.conf.d" "${STAGE_DIR}/usr/share" "${STAGE_DIR}/home" "${STAGE_DIR}/usr/tmp"

  for deb in "${SCRIPT_DIR}/output/"*_"${arch}.deb" "${SCRIPT_DIR}/output/"*"_all.deb"; do
    [[ -f "$deb" ]] || continue
    dpkg-deb -x "$deb" "${STAGE_DIR}/debroot" || true
    if [[ -d "${STAGE_DIR}/debroot${TERMUX_PREFIX}" ]]; then
      cp -a "${STAGE_DIR}/debroot${TERMUX_PREFIX}/." "${STAGE_DIR}/usr/" || true
    fi
    rm -rf "${STAGE_DIR}/debroot"
  done

  # Inject universal zero-root pkg wrapper
  if [[ -f "${SCRIPT_DIR}/scripts/universal-pkg" ]]; then
    install -m 0755 "${SCRIPT_DIR}/scripts/universal-pkg" "${STAGE_DIR}/usr/bin/pkg"
  fi

  # Write offline-first APT sources.list
  {
    echo "deb [trusted=yes] file://${TERMUX_BASE_DIR}/local-repo stable main"
    echo "deb [trusted=yes] file:///sdcard/Android/data/${TARGET_APP_PACKAGE}/files/repo stable main"
    if [[ -n "$CUSTOM_REPO_URL" ]]; then
      echo "deb [trusted=yes] ${CUSTOM_REPO_URL} stable main"
    fi
  } > "${STAGE_DIR}/usr/etc/apt/sources.list"

  # Build deterministic SYMLINKS.txt manifest
  : > "${STAGE_DIR}/SYMLINKS.txt"
  while IFS= read -r -d '' link; do
    rel="${link#${STAGE_DIR}/}"
    target="$(readlink "$link")"
    echo "${target}←${rel}" >> "${STAGE_DIR}/SYMLINKS.txt"
  done < <(find "${STAGE_DIR}/usr" -type l -print0 | sort -z)

  if [[ ! -f "${STAGE_DIR}/usr/bin/bash" ]]; then
    echo "[FATAL] usr/bin/bash missing from bootstrap staging — refusing to publish dummy output!" >&2
    exit 1
  fi
  tar -czf "${ASSETS_DIR}/bionic_bootstrap_${arch}.tar.gz" -C "${STAGE_DIR}" .

  echo "[3/4] Packaging Artifact B (jniLibs/${abi}/lib*.so for targetSdk >= 29 W^X)..."
  mkdir -p "${JNILIBS_DIR}/${abi}"
  PRIMARY_BINS=(bash node python3 git curl ffmpeg sqlite3 ssh php java ninja cmake clang)
  for bin in "${PRIMARY_BINS[@]}"; do
    src="${STAGE_DIR}/usr/bin/${bin}"
    if [[ -f "$src" && ! -L "$src" ]]; then
      dst="${JNILIBS_DIR}/${abi}/lib${bin}.so"
      cp -f "$src" "$dst"
      chmod 0755 "$dst"
      if command -v patchelf >/dev/null 2>&1; then
        patchelf --set-rpath '$ORIGIN' "$dst" 2>/dev/null || true
      fi
    fi
  done

  # Copy transitive .so libraries normalized without version suffixes
  if [[ -d "${STAGE_DIR}/usr/lib" ]]; then
    find "${STAGE_DIR}/usr/lib" -maxdepth 2 -type f -name "*.so*" | while read -r solib; do
      base="$(basename "$solib")"
      norm="$(echo "$base" | sed -E 's/\.so(\.[0-9]+)+$/.so/')"
      dst="${JNILIBS_DIR}/${abi}/${norm}"
      # Never overwrite a copied CLI executable (e.g. libcurl.so, libpython3.so, libsqlite3.so, libssh.so)
      if [[ -f "$dst" ]]; then
        continue
      fi
      cp -f "$solib" "$dst"
      chmod 0755 "$dst"
      if command -v patchelf >/dev/null 2>&1; then
        patchelf --set-rpath '$ORIGIN' "$dst" 2>/dev/null || true
      fi
    done
  fi

  # Remove any non-lib*.so files that Android Gradle rejects in jniLibs/<abi>/
  find "${JNILIBS_DIR}/${abi}" -type f ! -name "lib*.so" -delete

  rm -rf "$STAGE_DIR"

  # Ensure android-module is populated even when --package differs from default template
  if [[ ! -f "${ANDROID_MODULE_DIR}/BionicContainerEngine.kt" && -f "${SCRIPT_DIR}/dist/com.hiweny.dsagent/android-module/BionicContainerEngine.kt" ]]; then
    cp -f "${SCRIPT_DIR}/dist/com.hiweny.dsagent/android-module/BionicContainerEngine.kt" "${ANDROID_MODULE_DIR}/"
  fi

  echo "[4/4] Generating offline APT repository & modular bundles..."
  REPO_POOL="${LOCAL_REPO_DIR}/pool/main"
  REPO_DISTS="${LOCAL_REPO_DIR}/dists/stable/main/binary-${arch}"
  mkdir -p "$REPO_POOL" "$REPO_DISTS"
  cp -f "${SCRIPT_DIR}/output/"*_"${arch}.deb" "${REPO_POOL}/" 2>/dev/null || true
  cp -f "${SCRIPT_DIR}/output/"*"_all.deb" "${REPO_POOL}/" 2>/dev/null || true

  if command -v dpkg-scanpackages >/dev/null 2>&1; then
    (cd "${LOCAL_REPO_DIR}" && dpkg-scanpackages --multiversion pool/main /dev/null > "dists/stable/main/binary-${arch}/Packages")
    gzip -9c "${REPO_DISTS}/Packages" > "${REPO_DISTS}/Packages.gz"
  elif command -v apt-ftparchive >/dev/null 2>&1; then
    (cd "${LOCAL_REPO_DIR}" && apt-ftparchive packages pool/main > "dists/stable/main/binary-${arch}/Packages")
    gzip -9c "${REPO_DISTS}/Packages" > "${REPO_DISTS}/Packages.gz"
  fi

  RELEASE_DATE="$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S UTC')"
  {
    echo "Origin: Universal Bionic Repo (${TARGET_APP_PACKAGE})"
    echo "Label: universal-bionic"
    echo "Suite: stable"
    echo "Codename: stable"
    echo "Date: ${RELEASE_DATE}"
    echo "Architectures: ${arch} all"
    echo "Components: main"
    echo "Description: Offline APT repository for ${TARGET_APP_PACKAGE}"
    echo "MD5Sum:"
    for idx in "main/binary-${arch}/Packages" "main/binary-${arch}/Packages.gz"; do
      f="${LOCAL_REPO_DIR}/dists/stable/${idx}"
      [[ -f "$f" ]] && printf " %s %16d %s\n" "$(md5sum "$f" | awk '{print $1}')" "$(wc -c < "$f")" "$idx"
    done
    echo "SHA256:"
    for idx in "main/binary-${arch}/Packages" "main/binary-${arch}/Packages.gz"; do
      f="${LOCAL_REPO_DIR}/dists/stable/${idx}"
      [[ -f "$f" ]] && printf " %s %16d %s\n" "$(sha256sum "$f" | awk '{print $1}')" "$(wc -c < "$f")" "$idx"
    done
  } > "${LOCAL_REPO_DIR}/dists/stable/Release"

  # Modular sideload bundles
  for bundle in \
    "android-sdk-toolchain:${EXTENDED_ANDROID_PACKAGES}" \
    "multimedia-db:${EXTENDED_MEDIA_DB_PACKAGES}" \
    "web-runtimes:${EXTENDED_RUNTIME_PACKAGES}" \
    "lang-extra:${SUPER_LANG_EXTRA_PACKAGES}" \
    "re-decompile:${SUPER_RE_DECOMPILE_PACKAGES}" \
    "db-devops:${SUPER_DB_DEVOPS_PACKAGES}" \
    "custom-extra:${CUSTOM_EXTRA_PACKAGES}"; do
    bname="${bundle%%:*}"
    bpkgs="${bundle#*:}"
    IFS=',' read -ra BP <<< "$bpkgs"
    bfiles=()
    for p in "${BP[@]}"; do
      for f in "${REPO_POOL}/${p}_"*.deb; do
        [[ -f "$f" ]] && bfiles+=("$(basename "$f")")
      done
    done
    if [[ ${#bfiles[@]} -gt 0 ]]; then
      tar -cf "${LOCAL_REPO_DIR}/bundle-${bname}-${arch}.tar" -C "${REPO_POOL}" "${bfiles[@]}"
    fi
  done
done

echo "DONE! All artifacts generated under: ${DIST_DIR}"
