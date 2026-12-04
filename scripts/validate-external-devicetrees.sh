#!/usr/bin/env bash
set -euo pipefail

# Optional sanity check for a separately checked-out device-tree repository.
# Presets may declare devicetrees.target and devicetrees.require_files; custom
# sources usually have none, in which case this step does nothing.

if [[ -f release/kernel-source.env ]]; then
  # shellcheck disable=SC1091
  source release/kernel-source.env
fi

DT_ROOT="${DT_TARGET:-}"

if [[ -z "${DT_ROOT}" ]]; then
  echo "No external device-tree repository for this kernel source; skipping"
  exit 0
fi

if [[ ! -d "${DT_ROOT}" ]]; then
  echo "::error::External device-tree checkout missing: ${DT_ROOT}"
  exit 1
fi

for rel in ${DT_REQUIRE_FILES:-}; do
  if [[ ! -f "${DT_ROOT}/${rel}" ]]; then
    echo "::error::External device-tree source file missing: ${DT_ROOT}/${rel}"
    exit 1
  fi
done

if git -C "${DT_ROOT}" rev-parse HEAD >/dev/null 2>&1; then
  echo "Device-tree checkout: $(git -C "${DT_ROOT}" rev-parse HEAD)"
fi
echo "Verified external device-tree source at ${DT_ROOT} (validation only; not overlaid into kernel-source or packaged)"
