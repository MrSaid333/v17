#!/usr/bin/env bash
set -euo pipefail

# Early sanity checks on the checked-out kernel so a wrong branch, SUSFS branch,
# toolchain or defconfig is reported in seconds instead of after a long build.

if [[ -f release/kernel-source.env ]]; then
  # shellcheck disable=SC1091
  source release/kernel-source.env
fi
source config/builder.env

KERNEL_DIR="${KERNEL_DIR:-kernel-source}"
ENABLE_SUSFS="${ENABLE_SUSFS:-false}"
TOOLCHAIN="${TOOLCHAIN:-}"

if [[ ! -f "${KERNEL_DIR}/Makefile" ]]; then
  echo "::error::${KERNEL_DIR}/Makefile missing; this does not look like a Linux kernel tree"
  exit 1
fi

read_make_var() {
  sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*([0-9]+).*/\1/p" "${KERNEL_DIR}/Makefile" | head -n1
}
major="$(read_make_var VERSION)"
minor="$(read_make_var PATCHLEVEL)"
patch="$(read_make_var SUBLEVEL)"
if [[ -z "${major}" || -z "${minor}" ]]; then
  echo "::error::Could not read the kernel version from ${KERNEL_DIR}/Makefile"
  exit 1
fi
kernel_version="${major}.${minor}.${patch:-0}"
echo "Kernel version: Linux ${kernel_version}"

# Defconfig and fragments must exist.
cfg_dir="${KERNEL_DIR}/arch/${ARCH}/configs"
case "${DEFCONFIG_MODE:-gki_fragments}" in
  gki_fragments) base="${BASE_DEFCONFIG:-gki_defconfig}" ;;
  *)             base="${DEFCONFIG:-${BASE_DEFCONFIG:-gki_defconfig}}" ;;
esac
if [[ ! -f "${cfg_dir}/${base}" ]]; then
  echo "::error::Defconfig not found: arch/${ARCH}/configs/${base}"
  exit 1
fi
for fragment in ${CONFIG_FRAGMENTS:-}; do
  if [[ ! -f "${cfg_dir}/${fragment}" ]]; then
    echo "::error::Config fragment not found: arch/${ARCH}/configs/${fragment}"
    exit 1
  fi
done

# SUSFS branch should match the kernel's major.minor (gki-androidNN-X.Y).
if [[ "${ENABLE_SUSFS}" == "true" && "${SUSFS_KERNEL_BRANCH:-}" =~ -([0-9]+\.[0-9]+)$ ]]; then
  susfs_kernel="${BASH_REMATCH[1]}"
  if [[ "${susfs_kernel}" != "${major}.${minor}" ]]; then
    echo "::error::SUSFS branch ${SUSFS_KERNEL_BRANCH} is for Linux ${susfs_kernel}, but this kernel is ${major}.${minor}. Choose the matching susfs_branch."
    exit 1
  fi
fi

# Compiler recorded by the kernel tree vs. the selected toolchain (advisory).
constants="${KERNEL_DIR}/build.config.constants"
if [[ -f "${constants}" ]]; then
  wanted="$(sed -nE 's/^CLANG_VERSION=(r[0-9a-z]+).*/\1/p' "${constants}" | head -n1)"
  if [[ -n "${wanted}" ]]; then
    echo "Kernel tree expects Android clang ${wanted}"
    case "${TOOLCHAIN}" in
      android-r*)
        if [[ "${TOOLCHAIN#android-}" != "${wanted}" ]]; then
          echo "::warning::Kernel tree expects clang ${wanted}, selected toolchain is ${TOOLCHAIN}."
        fi
        ;;
      llvm-*)
        echo "::notice::Using upstream ${TOOLCHAIN} instead of the tree's clang ${wanted}."
        ;;
    esac
  fi
fi

echo "Kernel source inspection passed"
