#!/usr/bin/env bash
set -euo pipefail

if [[ -f release/kernel-source.env ]]; then
  # shellcheck disable=SC1091
  source release/kernel-source.env
fi
source config/builder.env

KERNEL_DIR="${KERNEL_DIR:-kernel-source}"
MANAGER="${MANAGER:-kernelsu-next}"
ENABLE_SUSFS="${ENABLE_SUSFS:-false}"
LTO="${LTO:-thin}"

release_dir="${KERNEL_DIR}/${RELEASE_DIR}"
mkdir -p "${release_dir}"
release_dir="$(cd "${release_dir}" && pwd)"
if [[ -f release/resolved-refs.env ]]; then
  # shellcheck disable=SC1091
  source release/resolved-refs.env
fi

KERNEL_SOURCE="${KERNEL_SOURCE:-custom}"
DEVICE_NAMES="${DEVICE_NAMES:-}"
KERNEL_STRING="${KERNEL_STRING:-Custom kernel}"

sanitize_token() {
  printf '%s' "$1" | sed -E 's/[^A-Za-z0-9._-]+/-/g; s/^-+//; s/-+$//'
}

case "${MANAGER}" in
  kernelsu)      manager_token="ksun" ;;
  kernelsu-next) manager_token="ksunext" ;;
  sukisu-ultra)  manager_token="sukisu" ;;
  resukisu)      manager_token="resukisu" ;;
  *)             manager_token="$(sanitize_token "${MANAGER}")" ;;
esac

# First device codename identifies the phone in the file name; fall back to "kernel".
read -r -a device_list <<< "${DEVICE_NAMES}"
device_tag="$(sanitize_token "${device_list[0]:-kernel}")"
preset_prefix="$(sanitize_token "${KERNEL_SOURCE}")-"

susfs_segment=""
if [[ "${ENABLE_SUSFS}" == "true" ]]; then
  susfs_segment="_susfs"
fi

build_date="${BUILD_DATE:-$(date -u '+%Y.%m.%d')}"
zip_name="${preset_prefix}${manager_token}${susfs_segment}-${device_tag}-${build_date}.zip"

if [[ "${PACKAGE_NAME_ONLY:-false}" == "true" ]]; then
  printf '%s\n' "${zip_name}"
  exit 0
fi

image_path="${release_dir}/Image"
if [[ ! -s "${image_path}" ]]; then
  echo "::error::Cannot package without ${image_path}"
  exit 1
fi

work_dir="$(mktemp -d)"
trap 'rm -rf "${work_dir}"' EXIT
rsync -a ak3/ "${work_dir}/ak3/"
cp LICENSE "${work_dir}/ak3/LICENSE"
cp "${image_path}" "${work_dir}/ak3/Image"

# Fill display-name and backup-path placeholders. This package deliberately
# does not gate installation by device codename or ROM branding.
DEVICE_LIST="${DEVICE_NAMES// /\/}"
KERNEL_STRING="${KERNEL_STRING}" DEVICE_TAG="${device_tag}" DEVICE_LIST="${DEVICE_LIST}" \
python3 - "${work_dir}/ak3/anykernel.sh" <<'PY'
import os
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
replacements = {
    "@KERNEL_STRING@": os.environ["KERNEL_STRING"].replace("'", ""),
    "@DEVICE_TAG@": os.environ["DEVICE_TAG"],
    "@DEVICE_LIST@": os.environ["DEVICE_LIST"] or "unspecified",
}
for key, value in replacements.items():
    text = text.replace(key, value)
open(path, "w", encoding="utf-8").write(text)
PY

# Add DTB/DTBO payloads when the source tree produced them. AnyKernel3's
# upstream write_boot() routes available payloads using the detected layout.
for dt_file in dtb dtbo; do
  if [[ -s "${release_dir}/${dt_file}" ]]; then
    cp "${release_dir}/${dt_file}" "${work_dir}/ak3/${dt_file}"
    echo "Included ${dt_file} in AnyKernel3 package" | tee -a "${release_dir}/build.log"
  fi
done

pushd "${work_dir}/ak3" >/dev/null
zip -r9 "${release_dir}/${zip_name}" . -x ".git/*" "README.md" "*placeholder*" "banner" "banner.txt"
popd >/dev/null

pushd "${release_dir}" >/dev/null
sha256sum "${zip_name}" > "${zip_name}.sha256"
printf 'zip_name=%s\n' "${zip_name}" > zip-name.env
printf 'zip_sha256=%s\n' "$(sha256sum "${zip_name}" | awk '{print $1}')" >> zip-name.env
popd >/dev/null

echo "Packaged AnyKernel3 zip with Image and available DTB/DTBO payloads: ${release_dir}/${zip_name}"
