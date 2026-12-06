#!/bin/bash
# UI image hook, run by /start.sh before ComfyUI starts: frontend settings this image turns on by default, written into
# the default user's comfy.settings.json only where the user has no value for them, so a choice made in the Settings
# dialog always wins (on a volume that already has one too).
#   - pysssss.SnapToGrid: Settings > "Always snap to grid" (the core frontend kept the id of the ComfyUI-Custom-Scripts
#     setting it took over)
# A settings file that is not valid JSON stops the hook with Python's error, which /start.sh logs; ComfyUI still starts.
set -euo pipefail

python - "${COMFYUI_BASE:?}/user/default/comfy.settings.json" <<'PY'
import json
import os
import sys

DEFAULTS = {"pysssss.SnapToGrid": True}

path = sys.argv[1]
settings = {}
if os.path.exists(path):
    with open(path, encoding="utf-8") as f:
        settings = json.load(f)
missing = {key: value for key, value in DEFAULTS.items() if key not in settings}
if missing:
    settings.update(missing)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".tmp", "w", encoding="utf-8") as f:
        json.dump(settings, f, indent=4)
    os.replace(path + ".tmp", path)
    print("[ui] default settings: " + ", ".join(f"{key}={json.dumps(value)}" for key, value in missing.items()))
PY
