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

TOTAL_STEPS=32

apply_patch() {
  local idx="$1"
  local total="$2"
  local label="$3"
  local patch_file="$4"
  echo "==> [${idx}/${total}] Applying ${label}..."
  (
    cd "${KERNEL_DIR}"
    patch -p1 --no-backup-if-mismatch -i "${patch_file}"
  )
}

echo "==> [1/${TOTAL_STEPS}] Fetching BakaSU..."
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

echo "==> [2/${TOTAL_STEPS}] Fetching and applying SUSFS (gki-android15-6.6)..."
rm -rf /tmp/susfs4ksu
git clone --depth=1 --branch gki-android15-6.6 https://gitlab.com/simonpunk/susfs4ksu.git /tmp/susfs4ksu

cp -a /tmp/susfs4ksu/kernel_patches/fs/* "${KERNEL_DIR}/fs/"
cp -a /tmp/susfs4ksu/kernel_patches/include/linux/* "${KERNEL_DIR}/include/linux/"

(
  cd "${KERNEL_DIR}"
  patch -p1 --no-backup-if-mismatch -i /tmp/susfs4ksu/kernel_patches/50_add_susfs_in_gki-android15-6.6.patch
)

apply_patch 3 "${TOTAL_STEPS}" "susfs-fix-sus-type-hash-collision" "${SCRIPT_DIR}/0023-susfs-fix-sus-type-hash-collision.patch"

PATCH_ENTRIES=(
  "BORE 5.9.6 scheduler patch|0001-bore-5.9.6-android15-6.6.patch"
  "unicode-bypass-fix|0002-unicode-bypass-fix.patch"
  "optimise-memcmp|0003-optimise-memcmp.patch"
  "mem-opt-prefetch|0004-mem-opt-prefetch.patch"
  "adjust-cpu-scan-order|0005-adjust-cpu-scan-order.patch"
  "avoid-extra-s2idle-wake|0006-avoid-extra-s2idle-wake.patch"
  "minimise-wakeup-time|0007-minimise-wakeup-time.patch"
  "timeout-wakelocks|0008-timeout-wakelocks.patch"
  "f2fs-reduce-gc-sleep|0009-f2fs-reduce-gc-sleep.patch"
  "f2fs-enlarge-fsync|0010-f2fs-enlarge-fsync.patch"
  "reduce-cache-pressure|0011-reduce-cache-pressure.patch"
  "increase-ext4-commit-age|0012-increase-ext4-commit-age.patch"
  "silence-irq-logspam|0013-silence-irq-logspam.patch"
  "silence-sys-logspam|0014-silence-sys-logspam.patch"
  "ntsync-base|0015-ntsync-base.patch"
  "ntsync-compat-android15-6.6|0016-ntsync-compat-android15-6.6.patch"
  "disable-cache-hot-buddy|0017-disable-cache-hot-buddy.patch"
  "f2fs-reduce-congestion|0018-f2fs-reduce-congestion.patch"
  "increase-sk-mem-packets|0019-increase-sk-mem-packets.patch"
  "clear-page-16bytes-align|0020-clear-page-16bytes-align.patch"
  "reduce-freeze-timeout|0021-reduce-freeze-timeout.patch"
  "bbrv3-android15-6.6|0022-bbrv3-android15-6.6.patch"
  "le9uo-1.14a-android15-6.6|0024-le9uo-1.14a-android15-6.6.patch"
  "cambyses-0.7.2-android15-6.6|0025-cambyses-0.7.2-android15-6.6.patch"
  "adios-3.3.0-android15-6.6|0026-adios-3.3.0-android15-6.6.patch"
  "damon-reclaim-optimize-android|0027-damon-reclaim-optimize-android.patch"
)

step=4
for entry in "${PATCH_ENTRIES[@]}"; do
  label="${entry%%|*}"
  patch_name="${entry#*|}"
  apply_patch "${step}" "${TOTAL_STEPS}" "${label}" "${SCRIPT_DIR}/${patch_name}"
  step=$((step + 1))
done

if find "${KERNEL_DIR}" -name '*.rej' | grep -q .; then
  echo "error: patch produced reject (.rej) files:" >&2
  find "${KERNEL_DIR}" -name '*.rej' >&2
  exit 1
fi

echo "==> [${step}/${TOTAL_STEPS}] Configuring gki_defconfig for BakaSU + SUSFS + BORE + NTSync + BBRv3 + ADIOS..."
DEFCONFIG="${KERNEL_DIR}/arch/arm64/configs/gki_defconfig"
cat >> "${DEFCONFIG}" <<'EOF'

# BakaSU + SUSFS + BORE + NTSync + BBRv3 + ADIOS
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
CONFIG_NTSYNC=y
CONFIG_TCP_CONG_BBR3=y
CONFIG_DEFAULT_BBR3=y
CONFIG_MQ_IOSCHED_ADIOS=y
CONFIG_MQ_IOSCHED_DEFAULT_ADIOS=y
CONFIG_DAMON_PADDR=y
CONFIG_DAMON_RECLAIM=y
EOF

step=$((step + 1))
echo "==> [${step}/${TOTAL_STEPS}] Disabling check_defconfig for patched gki_defconfig..."
sed -i 's/check_defconfig//' "${KERNEL_DIR}/build.config.gki"

step=$((step + 1))
echo "==> [${step}/${TOTAL_STEPS}] Cleaning Kleaf -maybe-dirty stamp if present..."
if [ -f "${STAMP_BZL}" ]; then
  sed -i 's/-maybe-dirty//g' "${STAMP_BZL}"
fi

echo "==> Custom patches applied cleanly."
