#!/usr/bin/env bash
set -euo pipefail

# Build the job matrix from the single "manager" choice
# (kernelsu-next | kernelsu | sukisu-ultra | resukisu | all).

python3 - config/managers.json "${GITHUB_OUTPUT:-}" <<'PY'
import json
import os
import sys

config_path = sys.argv[1]
github_output = sys.argv[2]

with open(config_path, encoding="utf-8") as fh:
    managers = json.load(fh)

choice = (os.environ.get("MANAGER_CHOICE", "") or "kernelsu-next").strip()
enable_susfs_override = os.environ.get("ENABLE_SUSFS", "")

if choice == "all":
    selected = list(managers)
elif choice in managers:
    selected = [choice]
else:
    print(f"::error::Unknown manager '{choice}'. Allowed: all, " + ", ".join(managers), file=sys.stderr)
    sys.exit(1)

include = []
for manager in selected:
    meta = managers[manager]
    susfs = meta.get("susfs")
    manager_susfs = bool(susfs) and susfs is not False
    if enable_susfs_override == "false":
        manager_susfs = False
    label = f"{manager}-susfs" if manager_susfs else manager
    include.append({
        "manager": manager,
        "enable_susfs": "true" if manager_susfs else "false",
        "label": label,
    })

matrix = json.dumps({"include": include}, separators=(",", ":"))
if github_output and github_output != "/dev/null":
    with open(github_output, "a", encoding="utf-8") as fh:
        fh.write(f"matrix={matrix}\n")
print(matrix)
PY
