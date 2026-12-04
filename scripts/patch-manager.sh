#!/usr/bin/env bash
set -euo pipefail

MANAGER="${MANAGER:-kernelsu-next}"
KERNEL_DIR="${KERNEL_DIR:-kernel-source}"

source release/resolved-refs.env

if [[ -z "${manager_repo}" || -z "${manager_commit}" || -z "${manager_setup_path}" ]]; then
  echo "::error::Manager resolution missing repo, commit, or setup path"
  exit 1
fi

pushd "${KERNEL_DIR}" >/dev/null

# Some kernel trees (including the Marble 6.6 source) already ship an in-tree
# drivers/kernelsu directory. The manager setup scripts link their own
# KernelSU source into this path with `ln -sf`, but GNU ln places the symlink
# INSIDE an existing directory instead of replacing that directory. Kconfig
# then keeps reading the stale in-tree Kconfig, which has no SUSFS symbols.
# Remove only a real directory; leave an existing symlink for the setup script
# to replace normally.
driver_dir=""
for candidate in common/drivers aosp/drivers drivers; do
  if [[ -d "${candidate}" ]]; then
    driver_dir="${candidate}"
    break
  fi
done

if [[ -z "${driver_dir}" ]]; then
  echo "::error::Could not find drivers directory for KernelSU integration"
  exit 1
fi

if [[ -d "${driver_dir}/kernelsu" && ! -L "${driver_dir}/kernelsu" ]]; then
  echo "Replacing pre-existing in-tree ${driver_dir}/kernelsu with ${MANAGER} source"
  rm -rf -- "${driver_dir}/kernelsu"
fi

setup_url="https://raw.githubusercontent.com/${manager_repo}/${manager_commit}/${manager_setup_path}"
echo "Applying ${MANAGER} from ${manager_repo}@${manager_commit}"
curl -fsSL "${setup_url}" -o /tmp/manager-setup.sh

bash /tmp/manager-setup.sh "${manager_commit}"
popd >/dev/null
