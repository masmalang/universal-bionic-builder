#!/usr/bin/env bash
# =============================================================================
# All-in-One GitHub Cloud Builder Deployer
# Satu perintah: Input Token GitHub -> Buat Repo -> Push -> Trigger Build
# -> Upload & Publish Hasil ke GitHub Releases (siap diunduh).
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_NAME="universal-bionic-builder"
TARGET_PACKAGE="kusnadi.ai.mcp.agent"
TARGET_ARCHS="aarch64"
BUILD_TIER="full"
EXTRA_PACKAGES=""
RELEASE_TAG="repo-latest"
VISIBILITY="public"
GITHUB_TOKEN="${GITHUB_TOKEN:-}"
BRANCH="main"

usage() {
  cat <<EOF
Usage: bash $(basename "$0") [OPTIONS]

Options:
  --token <ghp_xxx>     GitHub Personal Access Token (scopes: repo, workflow)
  --repo <name>         Nama repo GitHub yang akan dibuat/dipakai (default: universal-bionic-builder)
  --package <pkg>       Target Android applicationId (default: kusnadi.ai.mcp.agent)
  --arch <archs>        Arsitektur: aarch64 atau aarch64,arm (default: aarch64)
  --tier <minimal|full|super-full>  Tier build (default: full)
  --extra-packages <a,b> Paket tambahan opsional dari 2.260 katalog Termux
  --tag <tag>           Tag GitHub Release hasil unduhan (default: repo-latest)
  --private             Buat repo sebagai private (default: public)
  -h, --help            Tampilkan bantuan ini
EOF
}

INTERACTIVE="auto"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --token) GITHUB_TOKEN="$2"; shift 2 ;;
    --repo) REPO_NAME="$2"; INTERACTIVE="false"; shift 2 ;;
    --package) TARGET_PACKAGE="$2"; INTERACTIVE="false"; shift 2 ;;
    --arch) TARGET_ARCHS="$2"; INTERACTIVE="false"; shift 2 ;;
    --tier) BUILD_TIER="$2"; INTERACTIVE="false"; shift 2 ;;
    --extra-packages) EXTRA_PACKAGES="$2"; INTERACTIVE="false"; shift 2 ;;
    --tag) RELEASE_TAG="$2"; INTERACTIVE="false"; shift 2 ;;
    --private) VISIBILITY="private"; shift ;;
    --no-wizard) INTERACTIVE="false"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "[x] Opsi tidak dikenal: $1" >&2; usage; exit 1 ;;
  esac
done

# Interactive Console Menu Wizard (compact mobile-friendly 54-col UI)
if [[ "$INTERACTIVE" == "auto" && -t 0 ]]; then
  C_RESET='\033[0m'
  C_CYAN='\033[1;36m'
  C_GREEN='\033[1;32m'
  C_YELLOW='\033[1;33m'
  C_DIM='\033[2m'
  if [[ ! -t 1 ]]; then C_RESET=''; C_CYAN=''; C_GREEN=''; C_YELLOW=''; C_DIM=''; fi

  printf "\n%b╔══════════════════════════════════════════════╗%b\n" "$C_CYAN" "$C_RESET"
  printf "%b║     UNIVERSAL BIONIC BUILDER  •  WIZARD      ║%b\n" "$C_CYAN" "$C_RESET"
  printf "%b║    3-Stage Parallel Matrix (GitHub Cloud)    ║%b\n" "$C_CYAN" "$C_RESET"
  printf "%b╚══════════════════════════════════════════════╝%b\n\n" "$C_CYAN" "$C_RESET"

  # 1. Target Package Name
  while true; do
    printf "%b[1/6] Package Android%b %b[%s]%b\n" "$C_YELLOW" "$C_RESET" "$C_DIM" "$TARGET_PACKAGE" "$C_RESET"
    read -r -p "  > " input_pkg
    input_pkg="${input_pkg:-$TARGET_PACKAGE}"
    if [[ "$input_pkg" =~ ^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$ ]]; then
      TARGET_PACKAGE="$input_pkg"
      break
    fi
    printf "  %b! Format tidak valid (mis: com.app.id)%b\n" "$C_YELLOW" "$C_RESET"
  done

  # 2. Target ABI Selection
  printf "\n%b[2/6] Target ABI Android%b\n" "$C_YELLOW" "$C_RESET"
  printf "  1) arm64-v8a    %b(64-bit modern, cepat)%b\n" "$C_DIM" "$C_RESET"
  printf "  2) armeabi-v7a  %b(32-bit HP lama)%b\n" "$C_DIM" "$C_RESET"
  printf "  3) mobile-all   %b(aarch64 + arm)%b\n" "$C_DIM" "$C_RESET"
  printf "  4) x86_64       %b(emulator PC)%b\n" "$C_DIM" "$C_RESET"
  printf "  5) all-abi      %b(4 arsitektur lengkap)%b\n" "$C_DIM" "$C_RESET"
  read -r -p "  Pilih [1-5, default 1]: " abi_choice
  case "${abi_choice:-1}" in
    1) TARGET_ARCHS="aarch64" ;;
    2) TARGET_ARCHS="arm" ;;
    3) TARGET_ARCHS="aarch64,arm" ;;
    4) TARGET_ARCHS="x86_64" ;;
    5) TARGET_ARCHS="aarch64,arm,x86_64,i686" ;;
    *) TARGET_ARCHS="aarch64" ;;
  esac

  # 3. Package Tier Selection
  printf "\n%b[3/6] Tier Paket Build%b\n" "$C_YELLOW" "$C_RESET"
  printf "  1) minimal      %b(core shell + apt/git)%b\n" "$C_DIM" "$C_RESET"
  printf "  2) full         %b(6 shard: JDK/Node/Clang)%b\n" "$C_DIM" "$C_RESET"
  printf "  3) super-full   %b(12 shard: +Rust/Go/RE/DB)%b\n" "$C_DIM" "$C_RESET"
  read -r -p "  Pilih [1-3, default 2]: " tier_choice
  case "${tier_choice:-2}" in
    1) BUILD_TIER="minimal" ;;
    2) BUILD_TIER="full" ;;
    3) BUILD_TIER="super-full" ;;
    *) BUILD_TIER="full" ;;
  esac

  # 4. Extra Add-on Packages from 2,260+ Termux Catalog
  TOTAL_CATALOG=$(python3 -c 'import os,sys; d=sys.argv[1]; print(sum(1 for x in os.listdir(d) if os.path.isdir(os.path.join(d,x))) if os.path.isdir(d) else 0)' "${SCRIPT_DIR}/packages" 2>/dev/null || echo 2260)
  printf "\n%b[4/7] Paket Tambahan (%s Katalog Termux)%b\n" "$C_YELLOW" "${TOTAL_CATALOG:-2260}" "$C_RESET"
  printf "  1) Tidak ada    %b(standar tier terpilih)%b\n" "$C_DIM" "$C_RESET"
  printf "  2) AI & Vision  %b(llama-cpp,whisper-cpp,tesseract,opencv)%b\n" "$C_DIM" "$C_RESET"
  printf "  3) Emulasi VM   %b(qemu-system-x86-64-headless,qemu-user-x86-64)%b\n" "$C_DIM" "$C_RESET"
  printf "  4) Pentest/Net  %b(hydra,sqlmap,nikto,gobuster,tcpdump,proxychains-ng)%b\n" "$C_DIM" "$C_RESET"
  printf "  5) Media & PDF  %b(pandoc,poppler,ghostscript,yt-dlp,sox,exiftool)%b\n" "$C_DIM" "$C_RESET"
  printf "  6) Cari & Ketik %b(cari dari %s paket / input bebas koma)%b\n" "$C_DIM" "${TOTAL_CATALOG:-2260}" "$C_RESET"
  read -r -p "  Pilih [1-6, default 1]: " extra_choice
  RAW_EXTRA=""
  case "${extra_choice:-1}" in
    1) RAW_EXTRA="" ;;
    2) RAW_EXTRA="llama-cpp,whisper-cpp,tesseract,opencv,python-numpy" ;;
    3) RAW_EXTRA="qemu-system-x86-64-headless,qemu-user-x86-64" ;;
    4) RAW_EXTRA="hydra,sqlmap,nikto,gobuster,tcpdump,proxychains-ng" ;;
    5) RAW_EXTRA="pandoc,poppler,ghostscript,yt-dlp,sox,exiftool" ;;
    6)
      printf "  %bKetik '?kata' untuk mencari paket (mis: ?qemu), atau ketik nama paket dipisah koma.%b\n" "$C_DIM" "$C_RESET"
      printf "  %bTekan Enter kosong jika selesai.%b\n" "$C_DIM" "$C_RESET"
      while true; do
        read -r -p "  paket> " custom_in
        [[ -z "$custom_in" ]] && break
        if [[ "$custom_in" == \?* ]]; then
          q="${custom_in#\?}"
          q="$(echo "$q" | tr -d '[:space:]')"
          if [[ -n "$q" && -d "${SCRIPT_DIR}/packages" ]]; then
            matches=$(python3 -c 'import os,sys; d,q=sys.argv[1],sys.argv[2].lower(); res=sorted([x for x in os.listdir(d) if os.path.isdir(os.path.join(d,x)) and q in x.lower()]); print(" ".join(res[:30]))' "${SCRIPT_DIR}/packages" "$q" 2>/dev/null || true)
            if [[ -n "$matches" ]]; then
              printf "  %bHasil (%s):%b %s\n" "$C_CYAN" "$q" "$C_RESET" "$matches"
            else
              printf "  %bTidak ditemukan paket yang cocok dengan '%s'%b\n" "$C_YELLOW" "$q" "$C_RESET"
            fi
          else
            printf "  %b! Masukkan kata kunci setelah '?' (contoh: ?qemu)%b\n" "$C_YELLOW" "$C_RESET"
          fi
          continue
        fi
        if [[ -n "$RAW_EXTRA" ]]; then
          RAW_EXTRA="${RAW_EXTRA},${custom_in}"
        else
          RAW_EXTRA="${custom_in}"
        fi
        printf "  %bDitambahkan:%b %s (ketik lagi atau Enter untuk lanjut)\n" "$C_GREEN" "$C_RESET" "$RAW_EXTRA"
      done
      ;;
    *) RAW_EXTRA="$extra_choice" ;;
  esac

  if [[ -n "$RAW_EXTRA" ]]; then
    VALID_LIST=()
    IFS=',' read -ra CAND_ARR <<< "$RAW_EXTRA"
    for cand in "${CAND_ARR[@]}"; do
      cand="$(echo "$cand" | tr -d '[:space:]')"
      [[ -z "$cand" ]] && continue
      if [[ -d "${SCRIPT_DIR}/packages/${cand}" ]]; then
        VALID_LIST+=("$cand")
        printf "  %b✓%b %s\n" "$C_GREEN" "$C_RESET" "$cand"
      else
        sug=$(python3 -c 'import os,sys; d,q=sys.argv[1],sys.argv[2][:4].lower(); res=sorted([x for x in os.listdir(d) if os.path.isdir(os.path.join(d,x)) and q and q in x.lower()]); print(" ".join(res[:6]))' "${SCRIPT_DIR}/packages" "$cand" 2>/dev/null || true)
        printf "  %b! Paket '%s' tidak ada di packages/ (dilewati).%b" "$C_YELLOW" "$cand" "$C_RESET"
        [[ -n "$sug" ]] && printf " Mirip: %s" "$sug"
        printf "\n"
      fi
    done
    EXTRA_PACKAGES="$(IFS=','; echo "${VALID_LIST[*]}")"
  fi

  # 5. Repository Name
  printf "\n%b[5/7] Nama Repo GitHub%b %b[%s]%b\n" "$C_YELLOW" "$C_RESET" "$C_DIM" "$REPO_NAME" "$C_RESET"
  read -r -p "  > " input_repo
  REPO_NAME="${input_repo:-$REPO_NAME}"

  # 6. Repository Visibility
  printf "\n%b[6/7] Visibilitas Repo%b\n" "$C_YELLOW" "$C_RESET"
  printf "  1) public       %b(unduhan bebas login)%b\n" "$C_DIM" "$C_RESET"
  printf "  2) private      %b(khusus akun kamu)%b\n" "$C_DIM" "$C_RESET"
  read -r -p "  Pilih [1-2, default 1]: " vis_choice
  case "${vis_choice:-1}" in
    2) VISIBILITY="private" ;;
    *) VISIBILITY="public" ;;
  esac

  # 7. Release Tag
  printf "\n%b[7/7] Release Tag%b %b[%s]%b\n" "$C_YELLOW" "$C_RESET" "$C_DIM" "$RELEASE_TAG" "$C_RESET"
  read -r -p "  > " input_tag
  RELEASE_TAG="${input_tag:-$RELEASE_TAG}"

  # Summary Confirmation
  DISPLAY_EXTRA="${EXTRA_PACKAGES:-none}"
  if [[ ${#DISPLAY_EXTRA} -gt 31 ]]; then
    DISPLAY_EXTRA="${DISPLAY_EXTRA:0:28}..."
  fi
  printf "\n%b┌──────────────────────────────────────────────┐%b\n" "$C_GREEN" "$C_RESET"
  printf "%b│%b  Package : %-33s %b│%b\n" "$C_GREEN" "$C_RESET" "$TARGET_PACKAGE" "$C_GREEN" "$C_RESET"
  printf "%b│%b  ABI     : %-33s %b│%b\n" "$C_GREEN" "$C_RESET" "$TARGET_ARCHS" "$C_GREEN" "$C_RESET"
  printf "%b│%b  Tier    : %-33s %b│%b\n" "$C_GREEN" "$C_RESET" "$BUILD_TIER" "$C_GREEN" "$C_RESET"
  printf "%b│%b  Extra   : %-33s %b│%b\n" "$C_GREEN" "$C_RESET" "$DISPLAY_EXTRA" "$C_GREEN" "$C_RESET"
  printf "%b│%b  Repo    : %-33s %b│%b\n" "$C_GREEN" "$C_RESET" "${REPO_NAME} (${VISIBILITY})" "$C_GREEN" "$C_RESET"
  printf "%b│%b  Tag     : %-33s %b│%b\n" "$C_GREEN" "$C_RESET" "$RELEASE_TAG" "$C_GREEN" "$C_RESET"
  printf "%b└──────────────────────────────────────────────┘%b\n" "$C_GREEN" "$C_RESET"
  read -r -p "Lanjutkan deploy & build? [Y/n]: " confirm
  case "${confirm:-Y}" in
    [Yy]*|"") ;;
    *) echo "Dibatalkan oleh user."; exit 0 ;;
  esac
fi

for tool in curl git python3; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "[x] Tool wajib tidak ditemukan: $tool (install via pkg install $tool)" >&2
    exit 1
  fi
done

for req_file in build-universal-bionic.sh scripts/universal-pkg scripts/properties.sh; do
  if [[ ! -f "${SCRIPT_DIR}/${req_file}" ]]; then
    echo "[x] File wajib tidak ditemukan di ${SCRIPT_DIR}: ${req_file}" >&2
    echo "    Salin dulu dari /storage/emulated/0/MIUI/bionic-builder/termux-packages/${req_file}" >&2
    exit 1
  fi
done

if [[ -z "$GITHUB_TOKEN" ]]; then
  read -r -s -p "Masukkan GitHub Personal Access Token (scopes: repo, workflow): " GITHUB_TOKEN
  echo ""
fi
[[ -n "$GITHUB_TOKEN" ]] || { echo "[x] Token GitHub tidak boleh kosong." >&2; exit 1; }

api() {
  local method="$1"
  local url="$2"
  local data="${3:-}"
  if [[ -n "$data" ]]; then
    curl -sS -X "$method" \
      -H "Authorization: Bearer ${GITHUB_TOKEN}" \
      -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: 2022-11-28" \
      -d "$data" "$url"
  else
    curl -sS -X "$method" \
      -H "Authorization: Bearer ${GITHUB_TOKEN}" \
      -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: 2022-11-28" \
      "$url"
  fi
}

echo "==> [1/4] Memverifikasi token GitHub..."
USER_JSON="$(api GET "https://api.github.com/user")"
GH_USER="$(printf '%s' "$USER_JSON" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d.get("login",""))')"
if [[ -z "$GH_USER" ]]; then
  echo "[x] Token GitHub tidak valid atau gagal membaca akun." >&2
  printf '%s\n' "$USER_JSON" | head -c 300 >&2
  exit 1
fi
echo "    Login sebagai: ${GH_USER}"

echo "==> [2/4] Mengecek / membuat repository ${GH_USER}/${REPO_NAME} (${VISIBILITY})..."
IS_PRIVATE="false"
[[ "$VISIBILITY" == "private" ]] && IS_PRIVATE="true"
REPO_CHECK="$(api GET "https://api.github.com/repos/${GH_USER}/${REPO_NAME}")"
EXISTS="$(printf '%s' "$REPO_CHECK" | python3 -c 'import sys,json; d=json.load(sys.stdin); print("yes" if d.get("full_name") else "no")')"

if [[ "$EXISTS" == "no" ]]; then
  CREATE_PAYLOAD="$(printf '{"name":"%s","private":%s,"auto_init":false,"description":"Universal Bionic Android Builder (automated GitHub Actions pipeline)"}' "$REPO_NAME" "$IS_PRIVATE")"
  CREATE_RES="$(api POST "https://api.github.com/user/repos" "$CREATE_PAYLOAD")"
  CREATED_NAME="$(printf '%s' "$CREATE_RES" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d.get("full_name",""))')"
  if [[ -z "$CREATED_NAME" ]]; then
    echo "[x] Gagal membuat repo ${GH_USER}/${REPO_NAME}:" >&2
    printf '%s\n' "$CREATE_RES" | head -c 400 >&2
    exit 1
  fi
  echo "    Repo berhasil dibuat: https://github.com/${CREATED_NAME}"
else
  echo "    Repo sudah ada: https://github.com/${GH_USER}/${REPO_NAME}"
fi

echo "==> [3/4] Push source & GitHub Actions workflow ke ${GH_USER}/${REPO_NAME}..."
cd "$SCRIPT_DIR"
export GIT_CONFIG_NOSYSTEM=1
git config --global --add safe.directory "$SCRIPT_DIR" || true
if [[ ! -d .git ]]; then
  git init -b "$BRANCH"
fi
git config user.name "${GH_USER}"
git config user.email "${GH_USER}@users.noreply.github.com"

# Pastikan workflow GitHub Actions ada (self-contained jika file belum ikut tersalin)
if [[ ! -f ".github/workflows/universal-bionic-build.yml" ]]; then
  echo "    Membuat .github/workflows/universal-bionic-build.yml otomatis..."
  mkdir -p ".github/workflows"
  cat > ".github/workflows/universal-bionic-build.yml" <<'WFEOF'
name: Universal Bionic Builder (3-Stage Parallel Matrix)

on:
  workflow_dispatch:
    inputs:
      target_package:
        description: "Target Android applicationId (e.g. kusnadi.ai.mcp.agent)"
        required: true
        default: "kusnadi.ai.mcp.agent"
      target_archs:
        description: "Comma-separated architectures (aarch64, aarch64,arm, or aarch64,arm,x86_64,i686)"
        required: true
        default: "aarch64"
      build_tier:
        description: "Build tier (minimal, full, or super-full)"
        required: true
        type: choice
        options:
          - minimal
          - full
          - super-full
        default: "full"
      release_tag:
        description: "GitHub Release tag for downloadable artifacts"
        required: true
        default: "repo-latest"

permissions:
  contents: write

jobs:
  # ---------------------------------------------------------------------------
  # Prep: Convert comma-separated target_archs into JSON array for matrix jobs
  # ---------------------------------------------------------------------------
  prepare-matrix:
    runs-on: ubuntu-latest
    outputs:
      archs_json: ${{ steps.set.outputs.archs_json }}
    steps:
      - id: set
        env:
          TARGET_ARCHS: ${{ inputs.target_archs }}
        run: |
          JSON="$(python3 -c '
          import json, os
          archs = [a.strip() for a in os.environ["TARGET_ARCHS"].split(",") if a.strip()]
          print(json.dumps(archs))
          ')"
          echo "archs_json=${JSON}" >> "$GITHUB_OUTPUT"
          echo "Matrix arches: ${JSON}"

  # ---------------------------------------------------------------------------
  # Stage 0: Base & Core Foundation (compiled once per arch, reused by all shards)
  # ---------------------------------------------------------------------------
  stage0-base:
    needs: prepare-matrix
    runs-on: ubuntu-latest
    timeout-minutes: 240
    strategy:
      fail-fast: false
      matrix:
        arch: ${{ fromJson(needs.prepare-matrix.outputs.archs_json) }}
    steps:
      - name: Maximize runner free disk space
        run: |
          sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache /usr/local/share/boost /usr/local/julia* /usr/share/swift /usr/share/miniconda || true
          sudo apt-get clean || true
          sudo docker system prune -af || true
          df -h

      - name: Checkout repository
        uses: actions/checkout@v4
        with:
          fetch-depth: 1

      - name: Pull official Termux Docker builder image
        run: docker pull ghcr.io/termux/package-builder

      - name: Build Stage 0 Core & Base Libraries (${{ matrix.arch }})
        env:
          TARGET_PACKAGE: ${{ inputs.target_package }}
          ARCH: ${{ matrix.arch }}
          REPO_URL: "https://github.com/${{ github.repository }}/releases/download/${{ inputs.release_tag }}"
        run: |
          chmod +x build-universal-bionic.sh scripts/universal-pkg || true
          bash ./build-universal-bionic.sh \
            --package "$TARGET_PACKAGE" \
            --arch "$ARCH" \
            --stage build-only \
            --packages "bash,coreutils,curl,wget,ca-certificates,apt,dpkg,tar,xz-utils,gzip,zip,unzip,7zip,grep,sed,gawk,findutils,procps,psmisc" \
            --repo-url "$REPO_URL"

      - name: Archive Stage 0 .deb packages (preserves Debian ':' epoch filenames)
        run: |
          mkdir -p /tmp/stage-artifacts
          tar -cf "/tmp/stage-artifacts/debs-base-${{ matrix.arch }}.tar" -C output .
          ls -lh "/tmp/stage-artifacts/debs-base-${{ matrix.arch }}.tar"

      - name: Upload Stage 0 .deb archive (${{ matrix.arch }})
        uses: actions/upload-artifact@v4
        with:
          name: debs-base-${{ matrix.arch }}
          path: /tmp/stage-artifacts/debs-base-${{ matrix.arch }}.tar
          if-no-files-found: error
          retention-days: 7

  # ---------------------------------------------------------------------------
  # Stage 1A: 6 Balanced Parallel Domain Shards (for `full` and `super-full`)
  # ---------------------------------------------------------------------------
  stage1-shards:
    needs: [prepare-matrix, stage0-base]
    if: inputs.build_tier == 'full' || inputs.build_tier == 'super-full'
    runs-on: ubuntu-latest
    timeout-minutes: 330
    strategy:
      fail-fast: false
      matrix:
        arch: ${{ fromJson(needs.prepare-matrix.outputs.archs_json) }}
        shard:
          - name: runtimes
            pkgs: "nodejs-lts,python,php,lua54,ruby"
          - name: multimedia-db
            pkgs: "ffmpeg,sqlite,openssh,imagemagick,jq,ripgrep,fd,tree,git,gh"
          - name: llvm-native
            pkgs: "clang,llvm,lld,cmake,ninja,make,autoconf,automake,pkg-config,binutils,patchelf,ndk-sysroot"
          - name: jdk-17
            pkgs: "libsndfile,pulseaudio,openjdk-17"
          - name: jdk-21
            pkgs: "libsndfile,pulseaudio,openjdk-21"
          - name: android-tools
            pkgs: "gradle,kotlin,maven,ant,aapt,aapt2,apksigner,dx,ecj,apktool,jadx,android-tools"
    steps:
      - name: Maximize runner free disk space
        run: |
          sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache /usr/local/share/boost /usr/local/julia* /usr/share/swift /usr/share/miniconda || true
          sudo apt-get clean || true
          sudo docker system prune -af || true
          df -h

      - name: Checkout repository
        uses: actions/checkout@v4
        with:
          fetch-depth: 1

      - name: Download & extract Stage 0 Base .deb packages (${{ matrix.arch }})
        uses: actions/download-artifact@v4
        with:
          name: debs-base-${{ matrix.arch }}
          path: /tmp/base-debs

      - name: Unpack Stage 0 .deb packages into output/
        run: |
          mkdir -p output
          tar -xf "/tmp/base-debs/debs-base-${{ matrix.arch }}.tar" -C output/
          echo "Loaded $(find output -maxdepth 1 -name '*.deb' | wc -l) base .deb packages."

      - name: Pull official Termux Docker builder image
        run: docker pull ghcr.io/termux/package-builder

      - name: Build Shard ${{ matrix.shard.name }} (${{ matrix.arch }})
        env:
          TARGET_PACKAGE: ${{ inputs.target_package }}
          ARCH: ${{ matrix.arch }}
          SHARD_PKGS: ${{ matrix.shard.pkgs }}
          REPO_URL: "https://github.com/${{ github.repository }}/releases/download/${{ inputs.release_tag }}"
        run: |
          chmod +x build-universal-bionic.sh scripts/universal-pkg || true
          bash ./build-universal-bionic.sh \
            --package "$TARGET_PACKAGE" \
            --arch "$ARCH" \
            --stage build-only \
            --packages "$SHARD_PKGS" \
            --repo-url "$REPO_URL"

      - name: Archive Shard .deb packages (preserves Debian ':' epoch filenames)
        run: |
          mkdir -p /tmp/stage-artifacts
          tar -cf "/tmp/stage-artifacts/debs-shard-${{ matrix.arch }}-${{ matrix.shard.name }}.tar" -C output .
          ls -lh "/tmp/stage-artifacts/debs-shard-${{ matrix.arch }}-${{ matrix.shard.name }}.tar"

      - name: Upload Shard .deb archive (${{ matrix.arch }}-${{ matrix.shard.name }})
        uses: actions/upload-artifact@v4
        with:
          name: debs-shard-${{ matrix.arch }}-${{ matrix.shard.name }}
          path: /tmp/stage-artifacts/debs-shard-${{ matrix.arch }}-${{ matrix.shard.name }}.tar
          if-no-files-found: warn
          retention-days: 7

  # ---------------------------------------------------------------------------
  # Stage 1B: 6 Balanced Super-Full Parallel Domain Shards (ONLY for `super-full` tier)
  # Splits heavy toolchains (Rust, Go/Zig/Perl, Deno/Bun/Elixir/Erlang, Scala/Groovy,
  # Reverse Engineering / Decompilers, Databases / DevOps) so no runner runs out of disk.
  # ---------------------------------------------------------------------------
  stage1-super-full:
    needs: [prepare-matrix, stage0-base]
    if: inputs.build_tier == 'super-full'
    runs-on: ubuntu-latest
    timeout-minutes: 360
    strategy:
      fail-fast: false
      matrix:
        arch: ${{ fromJson(needs.prepare-matrix.outputs.archs_json) }}
        shard:
          - name: rust-toolchain
            pkgs: "rust"
          - name: lang-systems
            pkgs: "golang,zig,perl"
          - name: lang-js-beam
            pkgs: "deno,bun,elixir,erlang"
          - name: lang-jvm-extra
            pkgs: "libsndfile,pulseaudio,scala,groovy"
          - name: re-decompile
            pkgs: "radare2,rizin,gdb,strace,ltrace,binwalk,yara,capstone,upx,hexedit,dex2jar,jadx,apktool,patchelf"
          - name: db-devops
            pkgs: "postgresql,mariadb,redis,nginx,socat,netcat-openbsd,nmap,tmux,neovim,fzf,htop,bat,eza,caddy,haproxy"
    steps:
      - name: Maximize runner free disk space
        run: |
          sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache /usr/local/share/boost /usr/local/julia* /usr/share/swift /usr/share/miniconda || true
          sudo apt-get clean || true
          sudo docker system prune -af || true
          df -h

      - name: Checkout repository
        uses: actions/checkout@v4
        with:
          fetch-depth: 1

      - name: Download & extract Stage 0 Base .deb packages (${{ matrix.arch }})
        uses: actions/download-artifact@v4
        with:
          name: debs-base-${{ matrix.arch }}
          path: /tmp/base-debs

      - name: Unpack Stage 0 .deb packages into output/
        run: |
          mkdir -p output
          tar -xf "/tmp/base-debs/debs-base-${{ matrix.arch }}.tar" -C output/
          echo "Loaded $(find output -maxdepth 1 -name '*.deb' | wc -l) base .deb packages."

      - name: Pull official Termux Docker builder image
        run: docker pull ghcr.io/termux/package-builder

      - name: Build Super-Full Shard ${{ matrix.shard.name }} (${{ matrix.arch }})
        env:
          TARGET_PACKAGE: ${{ inputs.target_package }}
          ARCH: ${{ matrix.arch }}
          SHARD_PKGS: ${{ matrix.shard.pkgs }}
          RUST_SKIP_WASM_AND_DEV: "true"
          REPO_URL: "https://github.com/${{ github.repository }}/releases/download/${{ inputs.release_tag }}"
        run: |
          chmod +x build-universal-bionic.sh scripts/universal-pkg || true
          bash ./build-universal-bionic.sh \
            --package "$TARGET_PACKAGE" \
            --arch "$ARCH" \
            --stage build-only \
            --packages "$SHARD_PKGS" \
            --repo-url "$REPO_URL"

      - name: Archive Super-Full Shard .deb packages
        run: |
          mkdir -p /tmp/stage-artifacts
          tar -cf "/tmp/stage-artifacts/debs-super-${{ matrix.arch }}-${{ matrix.shard.name }}.tar" -C output .
          ls -lh "/tmp/stage-artifacts/debs-super-${{ matrix.arch }}-${{ matrix.shard.name }}.tar"

      - name: Upload Super-Full Shard .deb archive
        uses: actions/upload-artifact@v4
        with:
          name: debs-super-${{ matrix.arch }}-${{ matrix.shard.name }}
          path: /tmp/stage-artifacts/debs-super-${{ matrix.arch }}-${{ matrix.shard.name }}.tar
          if-no-files-found: warn
          retention-days: 7

  # ---------------------------------------------------------------------------
  # Stage 2: Merge, Deduplicate, Verify & Publish GitHub Release
  # ---------------------------------------------------------------------------
  stage2-merge-release:
    needs: [prepare-matrix, stage0-base, stage1-shards, stage1-super-full]
    if: always() && needs.stage0-base.result == 'success'
    runs-on: ubuntu-latest
    timeout-minutes: 90
    steps:
      - name: Maximize runner free disk space
        run: |
          sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache /usr/local/share/boost /usr/local/julia* /usr/share/swift /usr/share/miniconda || true
          sudo apt-get clean || true
          sudo docker system prune -af || true
          df -h

      - name: Checkout repository
        uses: actions/checkout@v4
        with:
          fetch-depth: 1

      - name: Install host packaging tools
        run: |
          sudo apt-get update -qq
          sudo apt-get install -y -qq dpkg-dev apt-utils patchelf jq tar gzip xz-utils

      - name: Download & merge all .deb artifacts (Stage 0 + Stage 1A + Stage 1B)
        uses: actions/download-artifact@v4
        with:
          pattern: debs-*
          path: /tmp/all-debs
          merge-multiple: true

      - name: Consolidate merged .deb files into output/
        run: |
          mkdir -p output
          find /tmp/all-debs -type f -name "*.tar" | while read -r t; do
            echo "Extracting & cleaning: $t"
            tar -xf "$t" -C output/
            rm -f "$t"
          done
          find /tmp/all-debs -type f -name "*.deb" -exec mv -n {} output/ \;
          rm -rf /tmp/all-debs
          DEB_TOTAL=$(find output -maxdepth 1 -name "*.deb" | wc -l)
          echo "Total merged .deb packages: ${DEB_TOTAL}"
          df -h /
          test "$DEB_TOTAL" -gt 0

      - name: Package artifacts (bootstrap, jniLibs, offline APT repo, modular bundles)
        env:
          TARGET_PACKAGE: ${{ inputs.target_package }}
          TARGET_ARCHS: ${{ inputs.target_archs }}
          BUILD_TIER: ${{ inputs.build_tier }}
          REPO_URL: "https://github.com/${{ github.repository }}/releases/download/${{ inputs.release_tag }}"
        run: |
          chmod +x build-universal-bionic.sh scripts/universal-pkg || true
          bash ./build-universal-bionic.sh \
            --package "$TARGET_PACKAGE" \
            --arch "$TARGET_ARCHS" \
            --tier "$BUILD_TIER" \
            --stage package-only \
            --repo-url "$REPO_URL"
          # Free raw output/ space immediately after packaging
          rm -rf output
          df -h /

      - name: Archive dist bundles for download (GitHub 2GB asset-limit safe)
        env:
          TARGET_PACKAGE: ${{ inputs.target_package }}
        run: |
          mkdir -p release-assets
          DIST_DIR="dist/${TARGET_PACKAGE}"
          if [ -d "${DIST_DIR}/assets" ]; then
            mv -f "${DIST_DIR}/assets/"* release-assets/ || true
          fi
          if [ -d "${DIST_DIR}/jniLibs" ]; then
            tar -czf "release-assets/jniLibs-${TARGET_PACKAGE}.tar.gz" -C "${DIST_DIR}" jniLibs
            rm -rf "${DIST_DIR}/jniLibs"
          fi
          if [ -d "${DIST_DIR}/local-repo" ]; then
            mv -f "${DIST_DIR}/local-repo/bundle-"*.tar release-assets/ 2>/dev/null || true
            tar -czf "release-assets/local-repo-${TARGET_PACKAGE}.tar.gz" -C "${DIST_DIR}" local-repo
            rm -rf "${DIST_DIR}/local-repo"
          fi
          if [ -d "${DIST_DIR}/android-module" ]; then
            tar -czf "release-assets/android-module-${TARGET_PACKAGE}.tar.gz" -C "${DIST_DIR}" android-module
            rm -rf "${DIST_DIR}/android-module"
          fi
          # Split any archive > 1900 MB to respect GitHub Releases' 2 GB per-asset limit
          for f in release-assets/*; do
            [ -f "$f" ] || continue
            size_mb=$(du -m "$f" | awk '{print $1}')
            if [ "$size_mb" -gt 1900 ]; then
              echo "Splitting large asset (${size_mb} MB): $f"
              split -b 1900M "$f" "${f}.part-"
              rm -f "$f"
            fi
          done
          ls -lh release-assets/
          df -h /

      - name: Upload merged GitHub Actions Artifacts
        uses: actions/upload-artifact@v4
        with:
          name: universal-bionic-${{ inputs.target_package }}-${{ inputs.build_tier }}
          path: release-assets/*
          if-no-files-found: error
          retention-days: 30

      - name: Publish GitHub Release
        uses: softprops/action-gh-release@v2
        with:
          tag_name: ${{ inputs.release_tag }}
          name: "Universal Bionic (${{ inputs.target_package }} - ${{ inputs.build_tier }})"
          body: |
            Automated **3-Stage Layered Parallel Matrix** Universal Bionic build.
            - **Package:** `${{ inputs.target_package }}`
            - **Archs:** `${{ inputs.target_archs }}`
            - **Tier:** `${{ inputs.build_tier }}`
            - **Stage 0 (Base):** `${{ needs.stage0-base.result }}`
            - **Stage 1A (Core Shards):** `${{ needs.stage1-shards.result }}`
            - **Stage 1B (Super-Full Shards):** `${{ needs.stage1-super-full.result }}`
          files: release-assets/*
          draft: false
          prerelease: false
          make_latest: "true"
        env:
          GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}
WFEOF
fi

# Atasi error shallow clone ("did not receive expected object") dengan branch orphan bersih
PUSH_BRANCH="$BRANCH"
IS_SHALLOW="$(git rev-parse --is-shallow-repository 2>/dev/null || echo false)"
if [[ "$IS_SHALLOW" == "true" ]]; then
  echo "    Terdeteksi shallow clone — membuat snapshot commit bersih agar push ke GitHub sukses..."
  PUSH_BRANCH="ci-deploy-$(date +%s)"
  git checkout --orphan "$PUSH_BRANCH"
  git add -A
  git commit -m "Universal Bionic Builder & GitHub Actions pipeline (${TARGET_PACKAGE})"
else
  for p in \
    build-universal-bionic.sh \
    deploy-github-builder.sh \
    .github/workflows/universal-bionic-build.yml \
    scripts/properties.sh \
    scripts/universal-pkg \
    packages/apt/build.sh \
    packages/gradle/build.sh \
    packages/kotlin/build.sh \
    packages/apksigner/build.sh \
    packages/rust/build.sh \
    packages/rust/bootstrap.toml \
    dist/; do
    [[ -e "$p" ]] && git add "$p" || true
  done
  if ! git diff --cached --quiet; then
    git commit -m "Universal Bionic Builder & GitHub Actions pipeline (${TARGET_PACKAGE})"
  fi
fi

# Push menggunakan header Authorization tanpa menyimpan token ke .git/config
AUTH_B64="$(printf 'x-access-token:%s' "$GITHUB_TOKEN" | base64 | tr -d '\n')"
git -c http.extraheader="AUTHORIZATION: basic ${AUTH_B64}" push -u "https://github.com/${GH_USER}/${REPO_NAME}.git" "${PUSH_BRANCH}:${BRANCH}" --force

if [[ "$PUSH_BRANCH" != "$BRANCH" ]]; then
  git checkout -f "$BRANCH" >/dev/null 2>&1 || true
  git branch -D "$PUSH_BRANCH" >/dev/null 2>&1 || true
fi

echo "==> [4/4] Memicu GitHub Actions workflow universal-bionic-build.yml..."
sleep 3
DISPATCH_PAYLOAD="$(python3 -c '
import json, sys
print(json.dumps({
  "ref": sys.argv[1],
  "inputs": {
    "target_package": sys.argv[2],
    "target_archs": sys.argv[3],
    "build_tier": sys.argv[4],
    "extra_packages": sys.argv[5],
    "release_tag": sys.argv[6],
  }
}))
' "$BRANCH" "$TARGET_PACKAGE" "$TARGET_ARCHS" "$BUILD_TIER" "$EXTRA_PACKAGES" "$RELEASE_TAG")"

RESP_FILE="$(mktemp 2>/dev/null || echo "${PREFIX:-$SCRIPT_DIR}/tmp_gh_dispatch_out.txt")"
HTTP_CODE="$(curl -sS -o "$RESP_FILE" -w "%{http_code}" -X POST \
  -H "Authorization: Bearer ${GITHUB_TOKEN}" \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  -d "$DISPATCH_PAYLOAD" \
  "https://api.github.com/repos/${GH_USER}/${REPO_NAME}/actions/workflows/universal-bionic-build.yml/dispatches" || echo "000")"

if [[ "$HTTP_CODE" == "204" ]]; then
  echo "    [OK] Workflow berhasil dipicu!"
else
  echo "    [WARN] Response dispatch HTTP ${HTTP_CODE}:"
  cat "$RESP_FILE" 2>/dev/null || true
  echo ""
fi
rm -f "$RESP_FILE"

echo ""
echo "============================================================"
echo " SEMUA SELESAI! Build sedang berjalan di GitHub Actions Cloud"
echo " Repo      : https://github.com/${GH_USER}/${REPO_NAME}"
echo " Actions   : https://github.com/${GH_USER}/${REPO_NAME}/actions"
echo " Unduhan   : https://github.com/${GH_USER}/${REPO_NAME}/releases/tag/${RELEASE_TAG}"
echo "============================================================"
