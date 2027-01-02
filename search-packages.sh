#!/usr/bin/env bash
# =============================================================================
# Package Search & Multi-Select Tool for Universal Bionic (brongkal.agent.ide)
# Searches packages/, x11-packages/, and root-packages/ by name or description.
#
# Usage:
#   bash search-packages.sh <query>              # search & display matches
#   bash search-packages.sh <query> --names-only # print matching names only
#   bash search-packages.sh <query> --limit 40   # limit results
#   bash search-packages.sh <query> --info       # show exact version + repo
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
QUERY=""
LIMIT=30
NAMES_ONLY="false"
SHOW_INFO="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --names-only) NAMES_ONLY="true"; shift ;;
    --info) SHOW_INFO="true"; shift ;;
    --limit) LIMIT="$2"; shift 2 ;;
    -h|--help)
      echo "Usage: bash $(basename "$0") <keyword> [--names-only] [--limit N] [--info]"
      exit 0
      ;;
    *)
      if [[ -z "$QUERY" ]]; then QUERY="$1"; else QUERY="$QUERY $1"; fi
      shift
      ;;
  esac
done

if [[ -z "$QUERY" ]]; then
  echo "Usage: bash $(basename "$0") <keyword> [--names-only] [--limit N] [--info]"
  echo "Example: bash $(basename "$0") kotlin"
  exit 1
fi

python3 - "$SCRIPT_DIR" "$QUERY" "$LIMIT" "$NAMES_ONLY" "$SHOW_INFO" <<'PY'
import os, re, sys

root, query, limit_s, names_only_s, info_s = sys.argv[1:6]
limit = max(1, int(limit_s))
names_only = names_only_s == "true"
show_info = info_s == "true"
q = query.strip().lower()

repos = ["packages", "x11-packages", "root-packages"]
name_hits = []
desc_hits = []

def extract_var(text, key):
    m = re.search(rf'^{key}=(?:"([^"]*)"|\'([^\']*)\'|([^\s#]+))', text, re.M)
    if not m:
        return ""
    return (m.group(1) or m.group(2) or m.group(3) or "").strip()

for repo in repos:
    rdir = os.path.join(root, repo)
    if not os.path.isdir(rdir):
        continue
    for pkg in sorted(os.listdir(rdir)):
        bsh = os.path.join(rdir, pkg, "build.sh")
        if not os.path.isfile(bsh):
            continue
        pkg_lower = pkg.lower()
        if q in pkg_lower:
            try:
                with open(bsh, "r", encoding="utf-8", errors="ignore") as f:
                    head = f.read(4096)
            except OSError:
                head = ""
            ver = extract_var(head, "TERMUX_PKG_VERSION")
            desc = extract_var(head, "TERMUX_PKG_DESCRIPTION")
            name_hits.append((pkg, repo, ver, desc))
        elif not names_only:
            try:
                with open(bsh, "r", encoding="utf-8", errors="ignore") as f:
                    head = f.read(4096)
            except OSError:
                continue
            desc = extract_var(head, "TERMUX_PKG_DESCRIPTION")
            if q in desc.lower():
                ver = extract_var(head, "TERMUX_PKG_VERSION")
                desc_hits.append((pkg, repo, ver, desc))

# Also check subpackages matching query (e.g. aapt2 inside packages/aapt/)
if len(name_hits) < limit:
    for repo in repos:
        rdir = os.path.join(root, repo)
        if not os.path.isdir(rdir):
            continue
        for pkg in sorted(os.listdir(rdir)):
            pdir = os.path.join(rdir, pkg)
            if not os.path.isdir(pdir):
                continue
            for fn in os.listdir(pdir):
                if fn.endswith(".subpackage.sh") and q in fn.lower():
                    sub = fn[:-len(".subpackage.sh")]
                    if all(h[0] != sub for h in name_hits):
                        name_hits.append((sub, f"{repo}/{pkg}", "subpkg", f"Subpackage of {pkg}"))

results = (name_hits + desc_hits)[:limit]
if not results:
    print(f"Tidak ditemukan package dengan kata kunci: '{query}'")
    sys.exit(0)

if names_only:
    for pkg, *_ in results:
        print(pkg)
    sys.exit(0)

total = len(name_hits) + len(desc_hits)
print(f"Ditemukan {total} hasil untuk '{query}' (menampilkan {len(results)}):")
print("-" * 56)
for i, (pkg, repo, ver, desc) in enumerate(results, 1):
    short_desc = desc if len(desc) <= 44 else desc[:41] + "..."
    if show_info:
        print(f"{i:2d}. {pkg}  [{ver or '?'}]  ({repo})")
        if desc:
            print(f"    {desc}")
    else:
        ver_tag = f" ({ver})" if ver else ""
        print(f"{i:2d}. {pkg}{ver_tag}")
        if short_desc:
            print(f"    {short_desc}")
PY
