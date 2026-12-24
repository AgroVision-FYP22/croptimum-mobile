"""Fails when the phone's disease knowledge no longer matches the cloud's.

Compares the hash of every cloud file recorded in a pack's manifest with the same
file at a commit or branch of the cloud repository, and the app's list of banned
pesticides with the cloud's.
"""

import argparse
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

DATA = "agentic-engine/src/agents/workers/disease_agent/data/"
# Files the manifest names without a folder.
FOLDERS = {
    "chunks.jsonl": DATA + "knowledge/chunks.jsonl",
    "diseases.yaml": DATA + "ontology/diseases.yaml",
}
BANNED = "agentic-engine/data/regulatory/banned.json"
APP_LIST = (
    Path(__file__).resolve().parents[2]
    / "packages/croptimum_agents/lib/src/safety/restricted_pesticides.dart"
)


def cloud_names(data: bytes) -> set[str]:
    return {
        name.lower()
        for entry in json.loads(data)["entries"]
        for name in (entry["active_ingredient"], *entry["aliases"])
    }


def app_names(source: str) -> set[str]:
    body = source.split("const restrictedPesticides = {", 1)[1].split("};", 1)[0]
    return set(re.findall(r"^  '(.+)',$", body, re.MULTILINE))


def differences(manifest: dict, app_list: str, read) -> list[str]:
    """What differs. [read] returns a cloud file's bytes, or None without one."""
    found = []
    checked = 0
    for entry in manifest["inputs"]["files"]:
        path = FOLDERS.get(entry["path"], entry["path"])
        if "/" not in path:
            continue  # Derived from the others, which are listed themselves.
        checked += 1
        data = read(path)
        if data is None:
            found.append(f"{path}: not in the cloud repository")
        elif hashlib.sha256(data).hexdigest() != entry["sha256"]:
            found.append(f"{path}: changed in the cloud")
    if checked < len(FOLDERS) + 1:
        found.append("the manifest does not list the cloud files; rebuild the pack")
    banned = read(BANNED)
    if banned is None:
        found.append(f"{BANNED}: not in the cloud repository")
    else:
        for name in sorted(cloud_names(banned) ^ app_names(app_list)):
            found.append(f"banned pesticide only on one side: {name}")
    return found


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--cloud", type=Path, required=True, help="cloud clone")
    parser.add_argument("--ref", default="origin/main")
    parser.add_argument("--manifest", type=Path, required=True)
    arguments = parser.parse_args()

    def read(path: str) -> bytes | None:
        shown = subprocess.run(
            ["git", "-C", arguments.cloud, "show", f"{arguments.ref}:{path}"],
            capture_output=True,
            check=False,
        )
        return shown.stdout if shown.returncode == 0 else None

    found = differences(
        json.loads(arguments.manifest.read_text("utf-8")),
        APP_LIST.read_text("utf-8"),
        read,
    )
    for line in found:
        print(line)
    print("different" if found else f"same as {arguments.ref}")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
