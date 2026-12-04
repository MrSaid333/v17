#!/usr/bin/env bash
set -euo pipefail

# Resolve the kernel to build, either from a preset in config/kernel-sources.json
# or (KERNEL_SOURCE=custom) from the workflow's custom_* inputs, and export
# everything later steps need (repo, ref, defconfig, fragments, SUSFS branch,
# recommended toolchain, optional device metadata and extra checkouts).

KERNEL_SOURCE="${KERNEL_SOURCE:-lineage-24.0-marble}"
SOURCE_REF="${SOURCE_REF:-}"

if [[ ! -f config/kernel-sources.json ]]; then
  echo "::error::config/kernel-sources.json is missing"
  exit 1
fi

set +e
resolve_output="$(
  KERNEL_SOURCE="${KERNEL_SOURCE}" SOURCE_REF="${SOURCE_REF}" python3 - config/kernel-sources.json <<'PY'
import json
import os
import re
import shlex
import sys

config_path = sys.argv[1]
kernel_source = os.environ.get("KERNEL_SOURCE", "")
source_ref_override = os.environ.get("SOURCE_REF", "").strip()
susfs_input = (os.environ.get("SUSFS_BRANCH_INPUT", "") or "auto").strip()


def fail(message):
    print(f"::error::{message}", file=sys.stderr)
    sys.exit(1)


# Toolchain that matches each GKI generation when the user leaves toolchain=auto
# on a custom source. Presets carry their own recommendation.
TOOLCHAIN_BY_SUSFS_BRANCH = {
    "gki-android12-5.10": "android-r416183b",
    "gki-android13-5.10": "android-r416183b",
    "gki-android13-5.15": "android-r510928",
    "gki-android14-5.15": "android-r510928",
    "gki-android14-6.1": "android-r510928",
    "gki-android15-6.6": "android-r510928",
    "gki-android16-6.12": "android-r530567",
}

repo_re = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")
path_re = re.compile(r"^[A-Za-z0-9_./+-]+$")
device_re = re.compile(r"^[A-Za-z0-9_-]+$")


def split_words(text):
    return [w for w in re.split(r"[\s,]+", text or "") if w]


with open(config_path, encoding="utf-8") as fh:
    presets = json.load(fh)

additional_checkouts = []
dt_target = ""
dt_require_files = []
dtb_patterns = []

if kernel_source == "custom":
    source_repo = (os.environ.get("CUSTOM_REPO", "") or "").strip()
    if not repo_re.match(source_repo):
        fail("kernel_source=custom needs custom_repo as owner/repo, got: " + (source_repo or "(empty)"))
    if not source_ref_override:
        fail("kernel_source=custom needs source_ref (branch, tag or commit)")
    resolved_ref = source_ref_override
    defconfig = (os.environ.get("CUSTOM_DEFCONFIG", "") or "").strip() or "gki_defconfig"
    fragments = split_words(os.environ.get("CUSTOM_FRAGMENTS", ""))
    devices = split_words(os.environ.get("CUSTOM_DEVICES", ""))
    kernel_string = "Custom kernel"
    preset_status = "custom kernel source; build and device boot compatibility are not verified"
    susfs_branch = susfs_input if susfs_input != "auto" else "auto-unresolved"
    toolchain = TOOLCHAIN_BY_SUSFS_BRANCH.get(susfs_branch, "android-r510928")

    extra_raw = (os.environ.get("CUSTOM_EXTRA_CHECKOUTS", "") or "").strip()
    if extra_raw:
        try:
            extra = json.loads(extra_raw)
        except json.JSONDecodeError as exc:
            fail(f"custom_extra_checkouts is not valid JSON: {exc}")
        if not isinstance(extra, list):
            fail('custom_extra_checkouts must be a JSON list, e.g. [{"repo":"owner/name","ref":"main","target":"modules"}]')
        for entry in extra:
            if not isinstance(entry, dict):
                fail("custom_extra_checkouts entries must be objects with repo, ref and target")
            repo = str(entry.get("repo", "")).strip()
            ref = str(entry.get("ref", "")).strip()
            target = str(entry.get("target", "")).strip()
            if not repo_re.match(repo):
                fail(f"custom_extra_checkouts: invalid repo: {repo or '(empty)'}")
            if not ref or not re.match(r"^[A-Za-z0-9._/-]+$", ref):
                fail(f"custom_extra_checkouts: invalid ref for {repo}: {ref or '(empty)'}")
            if not target or not path_re.match(target) or target.startswith("/") or ".." in target.split("/"):
                fail(f"custom_extra_checkouts: unsafe target for {repo}: {target or '(empty)'}")
            additional_checkouts.append({"repo": repo, "ref": ref, "target": target})
else:
    if kernel_source not in presets:
        allowed = ", ".join(sorted(presets) + ["custom"])
        fail(f"Unknown kernel_source preset: {kernel_source} (allowed: {allowed})")

    preset = presets[kernel_source]
    org = kernel_source
    branch = preset.get("branch") or ""
    kernel = preset.get("kernel") or {}
    modules = preset.get("modules") or {}
    devicetrees = preset.get("devicetrees") or {}

    kernel_repo = kernel.get("repo") or ""
    if not branch:
        fail(f"kernel_source {kernel_source} has no branch")
    if not kernel_repo:
        fail(f"kernel_source {kernel_source} has no kernel.repo")

    # Repositories may be fully qualified (owner/repo) for cross-project presets.
    source_repo = kernel_repo if "/" in kernel_repo else f"{org}/{kernel_repo}"
    resolved_ref = source_ref_override or branch
    defconfig = kernel.get("defconfig") or "gki_defconfig"
    fragments = list(kernel.get("config_fragments") or [])
    toolchain = kernel.get("toolchain") or "android-r510928"
    dtb_patterns = list(preset.get("dtb_patterns") or [])
    preset_status = preset.get("status") or "not independently device-validated"
    devices = list(preset.get("devices") or [])
    kernel_string = preset.get("kernel_string") or kernel_source
    susfs_branch = susfs_input if susfs_input != "auto" else (preset.get("susfs_branch") or "gki-android12-5.10")

    if modules and modules.get("repo"):
        additional_checkouts.append({
            "repo": modules["repo"] if "/" in modules["repo"] else f"{org}/{modules['repo']}",
            "ref": branch,
            "target": "modules",
        })
    if devicetrees and devicetrees.get("repo"):
        # Keep the separate Device Tree repository outside the kernel checkout.
        # It is validated as source metadata only and is not compiled or flashed.
        dt_target = devicetrees.get("target") or "external/devicetrees"
        dt_require_files = list(devicetrees.get("require_files") or [])
        additional_checkouts.append({
            "repo": devicetrees["repo"] if "/" in devicetrees["repo"] else f"{org}/{devicetrees['repo']}",
            "ref": branch,
            "target": dt_target,
        })

for device in devices:
    if not device_re.match(device):
        fail(f"Invalid device name: {device}")
for fragment in fragments:
    if not path_re.match(fragment):
        fail(f"Invalid config fragment: {fragment}")
if not path_re.match(defconfig):
    fail(f"Invalid defconfig: {defconfig}")

# Fragments present -> GKI base defconfig + merged fragments. Otherwise the
# defconfig is used on its own.
if fragments:
    defconfig_mode = "gki_fragments"
    single_defconfig = ""
else:
    defconfig_mode = "single"
    single_defconfig = defconfig

values = {
    "KERNEL_SOURCE": kernel_source,
    "SOURCE_REPO": source_repo,
    "SOURCE_REF": resolved_ref,
    "DEFCONFIG_MODE": defconfig_mode,
    "BASE_DEFCONFIG": defconfig,
    "DEFCONFIG": single_defconfig,
    "CONFIG_FRAGMENTS": " ".join(fragments),
    "RECOMMENDED_TOOLCHAIN": toolchain,
    "KERNEL_SOURCE_STATUS": preset_status,
    "SUSFS_KERNEL_BRANCH": susfs_branch,
    "DEVICE_NAMES": " ".join(devices),
    "KERNEL_STRING": kernel_string,
    "DT_TARGET": dt_target,
    "DT_REQUIRE_FILES": " ".join(dt_require_files),
    "DTB_PATTERNS": " ".join(dtb_patterns),
    "ADDITIONAL_CHECKOUT_COUNT": str(len(additional_checkouts)),
}
for key, value in values.items():
    print(f"{key}={shlex.quote(value)}")
for i, checkout in enumerate(additional_checkouts, 1):
    print(f"ADDITIONAL_CHECKOUT_{i}_REPO={shlex.quote(checkout['repo'])}")
    print(f"ADDITIONAL_CHECKOUT_{i}_REF={shlex.quote(checkout['ref'])}")
    print(f"ADDITIONAL_CHECKOUT_{i}_TARGET={shlex.quote(checkout['target'])}")
PY
)"
resolve_exit=$?
set -e
if [[ $resolve_exit -ne 0 ]]; then
  exit "$resolve_exit"
fi
eval "${resolve_output}"

scalar_vars=(
  KERNEL_SOURCE SOURCE_REPO SOURCE_REF DEFCONFIG_MODE BASE_DEFCONFIG DEFCONFIG
  CONFIG_FRAGMENTS RECOMMENDED_TOOLCHAIN KERNEL_SOURCE_STATUS SUSFS_KERNEL_BRANCH
  DEVICE_NAMES KERNEL_STRING DT_TARGET DT_REQUIRE_FILES DTB_PATTERNS
)
count="${ADDITIONAL_CHECKOUT_COUNT:-0}"

mkdir -p release
{
  for var in "${scalar_vars[@]}"; do
    echo "${var}=$(printf '%q' "${!var}")"
  done
  echo "ADDITIONAL_CHECKOUT_COUNT=$(printf '%q' "${count}")"
  for i in $(seq 1 "${count}"); do
    for suffix in REPO REF TARGET; do
      var="ADDITIONAL_CHECKOUT_${i}_${suffix}"
      echo "${var}=$(printf '%q' "${!var}")"
    done
  done
} > release/kernel-source.env

if [[ -n "${GITHUB_ENV:-}" ]]; then
  {
    for var in "${scalar_vars[@]}"; do
      echo "${var}=${!var}"
    done
    echo "ADDITIONAL_CHECKOUT_COUNT=${count}"
    for i in $(seq 1 "${count}"); do
      for suffix in REPO REF TARGET; do
        var="ADDITIONAL_CHECKOUT_${i}_${suffix}"
        echo "${var}=${!var}"
      done
    done
  } >> "${GITHUB_ENV}"
fi

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    echo "source_repo=${SOURCE_REPO}"
    echo "source_ref=${SOURCE_REF}"
    echo "kernel_source=${KERNEL_SOURCE}"
  } >> "${GITHUB_OUTPUT}"
fi

echo "Resolved kernel source '${KERNEL_SOURCE}'"
echo "  repo=${SOURCE_REPO}"
echo "  ref=${SOURCE_REF}"
echo "  defconfig=${BASE_DEFCONFIG} (mode=${DEFCONFIG_MODE})"
echo "  fragments=${CONFIG_FRAGMENTS}"
echo "  susfs branch=${SUSFS_KERNEL_BRANCH}"
echo "  devices=${DEVICE_NAMES:-<none>}"
echo "  recommended toolchain=${RECOMMENDED_TOOLCHAIN}"
echo "  status=${KERNEL_SOURCE_STATUS}"
if [[ -n "${TOOLCHAIN:-}" && "${TOOLCHAIN}" != "auto" && "${TOOLCHAIN}" != "${RECOMMENDED_TOOLCHAIN}" ]]; then
  echo "::warning::kernel_source '${KERNEL_SOURCE}' recommends toolchain '${RECOMMENDED_TOOLCHAIN}' (selected: ${TOOLCHAIN}). A mismatched compiler can fail the build."
fi
