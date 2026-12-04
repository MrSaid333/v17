#!/usr/bin/env bash

set -euo pipefail

# Resolve TOOLCHAIN. "auto" (or empty) uses the kernel preset's recommended
# toolchain; any explicit choice is honored as selected.

if [[ -n "${KERNEL_SOURCE:-}" ]]; then
    SOURCE_REF="${SOURCE_REF:-}"
    bash scripts/resolve-kernel-source.sh >/dev/null
elif [[ -f release/kernel-source.env ]]; then
    # shellcheck disable=SC1091
    source release/kernel-source.env
else
    echo "::error::KERNEL_SOURCE is not set and release/kernel-source.env is missing" >&2
    exit 1
fi

if [[ -f release/kernel-source.env ]]; then
    # shellcheck disable=SC1091
    source release/kernel-source.env
fi

# Source the file above overwrites SOURCE_REF etc. but never TOOLCHAIN, so the
# user's selection from the workflow environment is still intact here.
TOOLCHAIN="${TOOLCHAIN:-auto}"

if [[ "${TOOLCHAIN}" == "auto" || -z "${TOOLCHAIN}" ]]; then
    TOOLCHAIN="${RECOMMENDED_TOOLCHAIN:-android-r510928}"
fi

case "${TOOLCHAIN}" in
    android-r416183b|android-r510928|android-r530567|llvm-22.1.8) ;;
    *)
        echo "::error::Unsupported TOOLCHAIN=${TOOLCHAIN}" >&2
        exit 1
        ;;
esac

echo "TOOLCHAIN=${TOOLCHAIN}"

if [[ -n "${GITHUB_ENV:-}" ]]; then
    echo "TOOLCHAIN=${TOOLCHAIN}" >> "${GITHUB_ENV}"
fi
