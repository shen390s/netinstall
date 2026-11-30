# anatomy.md

> Auto-maintained by OpenWolf. Last scanned: 2026-11-29T03:28:08.645Z
> Files: 90 tracked | Anatomy hits: 0 | Misses: 0

> Project structure index. Pending initial scan.

## ./

- `.gitignore` — Git ignore rules (~11 tok)
- `build.conf.example` — Build settings for stage0-netboot-image. (~452 tok)
- `CLAUDE.md` — OpenWolf (~1287 tok)
- `README.md` — Project documentation (~937 tok)

## .github/workflows/

- `ci.yml` — CI: CI (~130 tok)

## .kiro/settings/templates/specs/

- `design.md` — Design Document Template (~3303 tok)
- `init.json` (~125 tok)
- `requirements-init.md` — Requirements Document (~40 tok)
- `requirements.md` — Requirements Document (~325 tok)
- `research.md` — Research & Design Decisions Template (~586 tok)
- `tasks.md` — Implementation Plan (~323 tok)

## .kiro/settings/templates/steering-custom/

- `api-standards.md` — API Standards (~415 tok)
- `authentication.md` — Authentication & Authorization Standards (~523 tok)
- `database.md` — Database Standards (~377 tok)
- `deployment.md` — Deployment Standards (~441 tok)
- `error-handling.md` — Error Handling Standards (~549 tok)
- `security.md` — Security Standards (~523 tok)
- `testing.md` — Testing Standards (~325 tok)

## .kiro/settings/templates/steering/

- `product.md` — Product Overview (~89 tok)
- `structure.md` — Project Structure (~218 tok)
- `tech.md` — Technology Stack (~198 tok)

## .kiro/specs/stage0-netboot-image/

- `design.md` — Design Document — stage0-netboot-image (~6001 tok)
- `requirements.md` — Requirements Document (~2083 tok)
- `research.md` — Research & Design Decisions Template (~2900 tok)
- `spec.json` (~129 tok)
- `tasks.md` — Implementation Plan (~2102 tok)

## boot/

- `dnsmasq.conf` — stage0 netboot — dnsmasq DHCP + TFTP configuration (task 3.4, stage0-netboot-image). (~759 tok)
- `grub.cfg` — stage0 ISO/USB boot menu — GRUB configuration (task 3.4, stage0-netboot-image). (~378 tok)
- `menu.ipxe` — stage0 netboot menu — iPXE script (task 3.4, stage0-netboot-image). (~358 tok)

## build/

- `build.sh` — build — assemble the stage0 payload into three bootable forms (~2855 tok)

## docs/

- `user-guide.md` — netinstall — User Guide (~2816 tok)

## reinstall/

- `initrd-network.sh` — shellcheck shell=dash (~5665 tok)
- `reinstall.sh` — shellcheck shell=bash (~55173 tok)
- `SHA256SUMS` (~64 tok)
- `trans.sh` — shellcheck shell=dash (~82285 tok)
- `verify.sh` — Verify the pinned reinstall bundle (task 1.2). (~613 tok)
- `VERSION` (~11 tok)

## reinstall/patches/

- `proxy-env.patch` — - a/reinstall/reinstall.sh	2026-11-25 20:12:17.132295447 +0800 (~126 tok)

## stage0/

- `build-initramfs.sh` — build-initramfs — build the stage0 initramfs from the mkinitfs feature (~1940 tok)

## stage0/features.d/

- `stage0.files` — stage0.files — mkinitfs feature: bake the stage0 apkovl into the initramfs (~215 tok)
- `stage0.modules` — Kernel modules for the stage0 runtime (mkinitfs feature <name>.modules). (~93 tok)

## stage0/payload/etc/

- `inittab` — /etc/inittab — stage0 override: autologin the console into the installer. (~244 tok)

## stage0/payload/etc/local.d/

- `stage0.start` — stage0 boot hook (OpenRC local.d): take over the console and launch the (~675 tok)

## stage0/payload/etc/netinstall/

- `config.schema.json` (~1300 tok)
- `defaults.conf` — Build-time defaults for the stage0 menu. build.sh can override these by (~135 tok)
- `os-catalog.json` (~1543 tok)

## stage0/payload/usr/local/sbin/

- `disk-prep` — disk-prep — Disk Provisioner (stage0-netboot-image, task 2.3) (~2007 tok)
- `menu` — menu — Configuration Menu (stage0-netboot-image, task 2.1) (~5623 tok)
- `reinstall-adapter` — reinstall-adapter — DeploymentConfig → reinstall.sh argv + proxy env (task 2.2) (~1929 tok)
- `rescue` — rescue — Rescue & Observability (stage0-netboot-image, task 2.5) (~1906 tok)
- `stage0-login` — stage0-login — getty login replacement (invoked via `getty -n -l`). (~395 tok)
- `stage0-main` — stage0-main — Stage0 Orchestrator (stage0-netboot-image, task 3.2) (~2198 tok)
- `stage1-install` — stage1-install — Stage1 Installer (stage0-netboot-image, task 3.1) (~1744 tok)

## stage0/payload/usr/local/sbin/lib/

- `disk.sh` — disk.sh — disk enumeration, identity, and stable-id helpers (stage0-netboot-image). (~1435 tok)
- `net.sh` — net.sh — network bring-up helpers (stage0-netboot-image). (~587 tok)
- `proxy.sh` — proxy.sh — proxy environment construction helpers (stage0-netboot-image). (~1049 tok)

## stage1/etc/

- `inittab` — /etc/inittab — stage1 minimal system (plain text console, no autologin). (~246 tok)

## stage1/etc/local.d/

- `stage1.start` — stage1.start — Stage1 Firstboot (stage0-netboot-image, task 2.6) (~1553 tok)

## stage1/etc/profile.d/

- `99-proxy.sh` — 99-proxy.sh — stage1 proxy environment profile (stage0-netboot-image, task 2.4). (~673 tok)

## tests/

- `run-unit.sh` — Unit test runner for stage0-netboot-image (task 4.1). (~749 tok)

## tests/e2e/

- `lib.sh` — tests/e2e/lib.sh — shared helpers for the stage0-netboot-image E2E tests (~2154 tok)
- `run-e2e.sh` — End-to-end test runner for stage0-netboot-image (task 4.3). (~1394 tok)
- `run-in-container.sh` — Wrapper: run the end-to-end suite inside the privileged build container. (~387 tok)
- `test-chain.sh` — E2E: menu -> disk-prep -> stage1 -> firstboot chain (stage0-netboot-image, (~1193 tok)
- `test-iso-uefi.sh` — E2E: ISO boot under UEFI (stage0-netboot-image, task 4.3 — requirement 1.3). (~1012 tok)
- `test-netboot.sh` — E2E: netboot boot (stage0-netboot-image, task 4.3 — requirement 1.2). (~1205 tok)
- `test-proxy.sh` — E2E: proxy traversal (stage0-netboot-image, task 4.3 — requirements 8.2, 8.3). (~1901 tok)
- `test-runner.sh` — E2E tests for the end-to-end test runner itself (task 4.3 — (~1339 tok)
- `test-unsupported-os.sh` — E2E: unsupported OS rejection (stage0-netboot-image, task 4.3 — req 4.3). (~1323 tok)

## tests/integration/

- `run-in-container.sh` — Wrapper: run the integration suite inside the privileged build container. (~394 tok)
- `run-integration.sh` — Integration test runner for stage0-netboot-image (task 4.2). (~1047 tok)
- `test-diskinstall.sh` — Integration test: disk-prep setup-disk command (task 4.2 — stage0-netboot-image). (~1357 tok)
- `test-isolayout.sh` — Integration test: ISO file layout (stage0-netboot-image, follow-up fix). (~919 tok)
- `test-proxypatch.sh` — Integration test: proxy patch application (task 4.2 — stage0-netboot-image). (~1054 tok)
- `test-runner.sh` — Integration tests for the integration-test runner itself (task 4.2 — (~1353 tok)
- `test-stage1inject.sh` — Integration test: stage1 artifact injection (task 4.2 — stage0-netboot-image). (~1874 tok)

## tests/unit/

- `test-adapter.sh` — Unit tests for the Reinstall Adapter (task 2.2 — stage0-netboot-image). (~2820 tok)
- `test-bootcfg.sh` — Unit tests for the boot configurations (task 3.4 — stage0-netboot-image). (~1619 tok)
- `test-buildassembly.sh` — Unit tests for the build assembly (task 3.5 — stage0-netboot-image). (~2867 tok)
- `test-config.py` — Self-contained validation for the DeploymentConfig schema and the OS catalog. (~4382 tok)
- `test-diskprep.sh` — Unit tests for the Disk Provisioner non-interactive core (task 2.3 — (~2154 tok)
- `test-firstboot.sh` — Unit tests for the Stage1 Firstboot component (task 2.6 — stage0-netboot-image). (~2272 tok)
- `test-helpers.sh` — Unit tests for the shared helper libraries (task 1.4 — stage0-netboot-image). (~2660 tok)
- `test-initramfs.sh` — Unit tests for the stage0 initramfs feature (task 3.3 — stage0-netboot-image). (~2142 tok)
- `test-menu.sh` — Unit tests for the Configuration Menu non-interactive core (task 2.1 — (~3451 tok)
- `test-proxyprop.sh` — Unit tests for the Proxy Network Propagator (task 2.4 — stage0-netboot-image). (~1842 tok)
- `test-rescue.sh` — Unit tests for the Rescue & Observability component (task 2.5 — (~2413 tok)
- `test-runner.sh` — Unit tests for the unit-test runner itself (task 4.1 — stage0-netboot-image). (~1070 tok)
- `test-stage0main.sh` — Unit tests for the Stage0 Orchestrator (task 3.2 — stage0-netboot-image). (~2538 tok)
- `test-stage1install.sh` — Unit tests for the Stage1 Installer (task 3.1 — stage0-netboot-image). (~3324 tok)
