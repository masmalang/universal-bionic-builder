# AGENT_STATE: Global Build Acceleration & Interactive Extra-Package Console UI

## Target Scope
`workspace/termux-packages/` ONLY.

## Completed & Planned Architecture
1. **Build Acceleration & OOM/Multi-ABI Fixes (Done)**:
   - `packages/rust/bootstrap.toml` & `packages/rust/build.sh` tuned (`profile = "dist"`, `debuginfo-level = 0`, `codegen-units = 4`, RAM-aware `x.py -j`, dynamic `_rust_detect_host_triple`).
   - `build-universal-bionic.sh` updated with `--reuse-built-packages`, `TERMUX_USE_CCACHE=1`, `.build-cache/{ccache,cargo,rustup}`, and `wasi-libc` in `EXTENDED_NATIVE_PACKAGES`.
   - `.github/workflows/universal-bionic-build.yml` updated so `stage1-super-full` reuses `debs-shard-<arch>-llvm-native` + `debs-base-<arch>` and caches `ccache` + `rustup/cargo`.
2. **Interactive Extra-Package Selector in `deploy-github-builder.sh` Console UI (In Progress)**:
   - Add `--extra-packages` CLI flag and `[4/7] Paket Tambahan (2.260 Katalog Termux)` interactive wizard step with curated presets (AI/LLM, QEMU/Emulation, Pentest/Network, Media/Docs) + live `?keyword` search & validation against `packages/`.
   - Pass `extra_packages` to GitHub Actions `workflow_dispatch` API.
   - Add `extra_packages` input + parallel `stage1-custom-extra` job + `bundle-custom-extra-<arch>.tar` packaging across `.github/workflows/universal-bionic-build.yml`, `deploy-github-builder.sh` (embedded workflow & `git add` list including `packages/rust/bootstrap.toml`), and `build-universal-bionic.sh`.

## Execution Checklist
- [x] Phase 0: Updated `workspace/termux-packages/AGENT_STATE.md`
- [ ] Phase 2.1: Add `extra_packages` & `stage1-custom-extra` to `.github/workflows/universal-bionic-build.yml`
- [ ] Phase 2.2: Add `CUSTOM_EXTRA_PACKAGES` bundle support to `build-universal-bionic.sh`
- [ ] Phase 2.3: Upgrade `deploy-github-builder.sh` Console UI Wizard + live catalog search + `extra_packages` dispatch + `bootstrap.toml` git-add
- [ ] Phase 3: Validate Bash (`bash -n`), YAML, TOML, and non-interactive wizard dry-run (`exitCode=0`)
- [ ] Phase 4: Final report
