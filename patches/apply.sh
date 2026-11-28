#!/usr/bin/env bash
set -euo pipefail

BUILD_ROOT="${1:-$(pwd)}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
KERNEL_DIR="${BUILD_ROOT}/kernel-6.6"
STAMP_BZL="${BUILD_ROOT}/build/kernel/kleaf/impl/stamp.bzl"

if [ ! -d "${KERNEL_DIR}/drivers" ]; then
  echo "error: kernel-6.6 directory not found at ${KERNEL_DIR}" >&2
  exit 1
fi

echo "==> [1/19] Fetching BakaSU..."
rm -rf /tmp/BakaSU
git clone --filter=blob:none --branch main https://github.com/Baka-SU/BakaSU.git /tmp/BakaSU

KSU_LOCAL_VERSION="$(git -C /tmp/BakaSU rev-list --count HEAD)"
KSU_VERSION="$((30000 + KSU_LOCAL_VERSION + 700))"
KSU_TAG_NAME="$(git -C /tmp/BakaSU describe --abbrev=0 --tags 2>/dev/null || echo 'v4.1.0')"
KSU_COMMIT_SHA="$(git -C /tmp/BakaSU rev-parse --short=8 HEAD)"
KSU_BRANCH_NAME="main"

echo "    BakaSU version=${KSU_VERSION} tag=${KSU_TAG_NAME} sha=${KSU_COMMIT_SHA} branch=${KSU_BRANCH_NAME}"

rm -rf "${KERNEL_DIR}/drivers/kernelsu"
# Dereference symlinks (kernel/include/uapi -> ../../uapi) so Bazel sandbox sees real files.
cp -rL /tmp/BakaSU/kernel "${KERNEL_DIR}/drivers/kernelsu"

python3 - "${KERNEL_DIR}/drivers/kernelsu/Kbuild" \
  "${KSU_VERSION}" "${KSU_TAG_NAME}" "${KSU_COMMIT_SHA}" "${KSU_BRANCH_NAME}" <<'PY'
import re, sys

kbuild_path, ver, tag, sha, branch = sys.argv[1:6]
with open(kbuild_path, "r", encoding="utf-8") as f:
    text = f.read()

p1 = re.compile(
    r"LOCAL_GIT_EXISTS\s*:=.*?endif\n",
    re.DOTALL,
)
p2 = re.compile(
    r"\$\(shell[^\n]*shallow[^\n]*\)\n.*?KSU_BRANCH_NAME\s*:=\s*\$\(shell[^\n]+\)\n",
    re.DOTALL,
)
if not p1.search(text) or not p2.search(text):
    raise SystemExit("error: failed to locate git metadata block in BakaSU Kbuild")

text = p1.sub("", text, count=1)
replacement = (
    f"KSU_VERSION := {ver}\n"
    f"KSU_TAG_NAME := {tag}\n"
    f"KSU_COMMIT_SHA := {sha}\n"
    f"KSU_BRANCH_NAME := {branch}\n"
)
text = p2.sub(replacement, text, count=1)

with open(kbuild_path, "w", encoding="utf-8") as f:
    f.write(text)
PY

grep -qF 'kernelsu/' "${KERNEL_DIR}/drivers/Makefile" || \
  printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "${KERNEL_DIR}/drivers/Makefile"

if ! grep -qF 'source "drivers/kernelsu/Kconfig"' "${KERNEL_DIR}/drivers/Kconfig"; then
  python3 - "${KERNEL_DIR}/drivers/Kconfig" <<'PY'
import sys
p = sys.argv[1]
with open(p, "r", encoding="utf-8") as f:
    s = f.read()
idx = s.rfind("endmenu")
if idx == -1:
    raise SystemExit("error: endmenu not found in drivers/Kconfig")
s = s[:idx] + 'source "drivers/kernelsu/Kconfig"\n\n' + s[idx:]
with open(p, "w", encoding="utf-8") as f:
    f.write(s)
PY
fi

echo "==> [2/19] Fetching and applying SUSFS (gki-android15-6.6)..."
rm -rf /tmp/susfs4ksu
git clone --depth=1 --branch gki-android15-6.6 https://gitlab.com/simonpunk/susfs4ksu.git /tmp/susfs4ksu

cp -a /tmp/susfs4ksu/kernel_patches/fs/* "${KERNEL_DIR}/fs/"
cp -a /tmp/susfs4ksu/kernel_patches/include/linux/* "${KERNEL_DIR}/include/linux/"

(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i /tmp/susfs4ksu/kernel_patches/50_add_susfs_in_gki-android15-6.6.patch
)

echo "==> [3/19] Applying BORE 5.9.6 scheduler patch..."
(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i "${SCRIPT_DIR}/0001-bore-5.9.6-android15-6.6.patch"
)

echo "==> [4/19] Applying unicode-bypass-fix..."
(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i "${SCRIPT_DIR}/0002-unicode-bypass-fix.patch"
)

echo "==> [5/19] Applying optimise-memcmp..."
(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i "${SCRIPT_DIR}/0003-optimise-memcmp.patch"
)

echo "==> [6/19] Applying mem-opt-prefetch..."
(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i "${SCRIPT_DIR}/0004-mem-opt-prefetch.patch"
)

echo "==> [7/19] Applying adjust-cpu-scan-order..."
(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i "${SCRIPT_DIR}/0005-adjust-cpu-scan-order.patch"
)

echo "==> [8/19] Applying avoid-extra-s2idle-wake..."
(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i "${SCRIPT_DIR}/0006-avoid-extra-s2idle-wake.patch"
)

echo "==> [9/19] Applying minimise-wakeup-time..."
(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i "${SCRIPT_DIR}/0007-minimise-wakeup-time.patch"
)

echo "==> [10/19] Applying timeout-wakelocks..."
(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i "${SCRIPT_DIR}/0008-timeout-wakelocks.patch"
)

echo "==> [11/19] Applying f2fs-reduce-gc-sleep..."
(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i "${SCRIPT_DIR}/0009-f2fs-reduce-gc-sleep.patch"
)

echo "==> [12/19] Applying f2fs-enlarge-fsync..."
(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i "${SCRIPT_DIR}/0010-f2fs-enlarge-fsync.patch"
)

echo "==> [13/19] Applying reduce-cache-pressure..."
(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i "${SCRIPT_DIR}/0011-reduce-cache-pressure.patch"
)

echo "==> [14/19] Applying increase-ext4-commit-age..."
(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i "${SCRIPT_DIR}/0012-increase-ext4-commit-age.patch"
)

echo "==> [15/19] Applying silence-irq-logspam..."
(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i "${SCRIPT_DIR}/0013-silence-irq-logspam.patch"
)

echo "==> [16/19] Applying silence-sys-logspam..."
(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i "${SCRIPT_DIR}/0014-silence-sys-logspam.patch"
)


if find "${KERNEL_DIR}" -name '*.rej' | grep -q .; then
  echo "error: patch produced reject (.rej) files:" >&2
  find "${KERNEL_DIR}" -name '*.rej' >&2
  exit 1
fi

echo "==> [17/19] Configuring gki_defconfig for BakaSU + SUSFS + BORE..."
DEFCONFIG="${KERNEL_DIR}/arch/arm64/configs/gki_defconfig"
cat >> "${DEFCONFIG}" <<'EOF'

# BakaSU + SUSFS + BORE
CONFIG_TMPFS_XATTR=y
CONFIG_TMPFS_POSIX_ACL=y
CONFIG_KSU=y
# CONFIG_KSU_TRACEPOINT_HOOK is not set
# CONFIG_KSU_MANUAL_HOOK is not set
CONFIG_KSU_SUSFS=y
CONFIG_KSU_SUSFS_SUS_PATH=y
CONFIG_KSU_SUSFS_SUS_MOUNT=y
CONFIG_KSU_SUSFS_SUS_KSTAT=y
CONFIG_KSU_SUSFS_SPOOF_UNAME=y
CONFIG_KSU_SUSFS_ENABLE_LOG=y
CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y
CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG=y
CONFIG_KSU_SUSFS_OPEN_REDIRECT=y
CONFIG_KSU_SUSFS_SUS_MAP=y
CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER=y
CONFIG_SCHED_BORE=y
CONFIG_MIN_BASE_SLICE_NS=2000000
EOF

echo "==> [18/19] Disabling check_defconfig for patched gki_defconfig..."
sed -i 's/check_defconfig//' "${KERNEL_DIR}/build.config.gki"

echo "==> [19/19] Cleaning Kleaf -maybe-dirty stamp if present..."
if [ -f "${STAMP_BZL}" ]; then
  sed -i 's/-maybe-dirty//g' "${STAMP_BZL}"
fi

echo "==> Custom patches applied cleanly."
