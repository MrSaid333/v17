#!/usr/bin/env bash

set -euo pipefail

MANAGER="${MANAGER:-kernelsu-next}"

ENABLE_SUSFS="${ENABLE_SUSFS:-false}"

BUILD_SCOPE="${BUILD_SCOPE:-image-only}"

SOURCE_REPO="${SOURCE_REPO:-}"

SOURCE_REF="${SOURCE_REF:-}"

KERNEL_SOURCE="${KERNEL_SOURCE:-}"

MANAGER_REF="${MANAGER_REF:-}"

case "${MANAGER}" in
    kernelsu|kernelsu-next|sukisu-ultra|resukisu) ;;
    *) echo "::error::Unsupported manager: ${MANAGER}"; exit 1 ;;
esac

if [[ -n "${KERNEL_SOURCE}" ]]; then
    if [[ ! -f config/kernel-sources.json ]]; then
        echo "::error::config/kernel-sources.json is missing"
        exit 1
    fi
    if ! KERNEL_SOURCE="${KERNEL_SOURCE}" python3 - config/kernel-sources.json <<'PY'
import json
import os
import sys
with open(sys.argv[1], encoding="utf-8") as fh:
    presets = json.load(fh)
    kernel_source = os.environ["KERNEL_SOURCE"]
    if kernel_source != "custom" and kernel_source not in presets:
        print(f"::error::Unsupported kernel_source: {kernel_source}", file=sys.stderr)
        print("Allowed: custom, " + ", ".join(sorted(presets)), file=sys.stderr)
        sys.exit(1)
PY
    then
        exit 1
    fi
fi

case "${ENABLE_SUSFS}" in
    true|false) ;;
    *) echo "::error::ENABLE_SUSFS must be true or false, got ${ENABLE_SUSFS}"; exit 1 ;;
esac

ENABLE_NOMOUNT="${ENABLE_NOMOUNT:-false}"

case "${ENABLE_NOMOUNT}" in
    true|false) ;;
    *) echo "::error::ENABLE_NOMOUNT must be true or false, got ${ENABLE_NOMOUNT}"; exit 1 ;;
esac

case "${BUILD_SCOPE}" in
    image-only|full) ;;
    *) echo "::error::BUILD_SCOPE must be image-only or full, got ${BUILD_SCOPE}"; exit 1 ;;
esac

LTO="${LTO:-thin}"

case "${LTO}" in
    none|thin|full) ;;
    *) echo "::error::LTO must be none, thin, or full, got ${LTO}"; exit 1 ;;
esac

if [[ "${LTO}" == "full" ]]; then
    echo "::warning::LTO=full is memory-heavy on free GitHub-hosted runners (~7GiB). Prefer thin unless on high-RAM hosts."
fi

if [[ -z "${SOURCE_REPO}" || ! "${SOURCE_REPO}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
    echo "::error::SOURCE_REPO must look like owner/repo, got ${SOURCE_REPO}"
    exit 1
fi

if [[ -z "${SOURCE_REF}" || ! "${SOURCE_REF}" =~ ^[A-Za-z0-9._/-]+$ ]]; then
    echo "::error::SOURCE_REF contains invalid characters: ${SOURCE_REF}"
    exit 1
fi

if [[ "${ENABLE_SUSFS}" == "true" && "${MANAGER}" == "kernelsu" ]]; then
    echo "::error::Official tiann/KernelSU does not support SUSFS."
    exit 1
fi

SUSFS_KERNEL_BRANCH="${SUSFS_KERNEL_BRANCH:-}"

if [[ "${ENABLE_SUSFS}" == "true" ]]; then
    if [[ "${SUSFS_KERNEL_BRANCH}" == "auto-unresolved" || -z "${SUSFS_KERNEL_BRANCH}" ]]; then
        echo "::error::SUSFS needs to know the kernel's GKI generation. Pick susfs_branch (e.g. gki-android15-6.6) for custom kernel sources, or turn enable_susfs off."
        exit 1
    fi
    if [[ ! "${SUSFS_KERNEL_BRANCH}" =~ ^gki-android[0-9]+-[0-9]+\.[0-9]+$ ]]; then
        echo "::error::SUSFS branch must look like gki-android15-6.6, got: ${SUSFS_KERNEL_BRANCH}"
        exit 1
    fi
fi

# Manual version overrides: branch, tag or full commit SHA.
for var in MANAGER_REF SUSFS_COMMIT_OVERRIDE NOMOUNT_REF_OVERRIDE; do
    value="${!var:-}"
    if [[ -n "${value}" && ! "${value}" =~ ^[A-Za-z0-9._/-]+$ ]]; then
        echo "::error::${var} contains invalid characters: ${value}"
        exit 1
    fi
done

echo "Input validation passed"
