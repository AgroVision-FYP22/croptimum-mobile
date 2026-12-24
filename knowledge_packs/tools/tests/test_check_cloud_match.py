import hashlib
import json

import check_cloud_match as check

BANNED = json.dumps(
    {"entries": [{"active_ingredient": "Testacide", "aliases": ["TC-1"]}]}
).encode()
CLOUD = {
    check.FOLDERS["chunks.jsonl"]: b"chunks",
    check.FOLDERS["diseases.yaml"]: b"diseases",
    "data/sprays.json": b"sprays",
    check.BANNED: BANNED,
}
APP = "const restrictedPesticides = {\n  'tc-1',\n  'testacide',\n};\n"


def manifest() -> dict:
    names = {"chunks.jsonl", "diseases.yaml", "data/sprays.json"}
    return {
        "inputs": {
            "files": [
                {
                    "path": name,
                    "sha256": hashlib.sha256(
                        CLOUD[check.FOLDERS.get(name, name)]
                    ).hexdigest(),
                }
                for name in sorted(names)
            ]
            + [{"path": "treatments.json", "sha256": "0" * 64}]
        }
    }


def test_the_same_files_and_list_match():
    assert check.differences(manifest(), APP, CLOUD.get) == []


def test_a_changed_or_missing_cloud_file_is_named():
    changed = {**CLOUD, "data/sprays.json": b"new"}
    del changed[check.FOLDERS["diseases.yaml"]]
    found = "\n".join(check.differences(manifest(), APP, changed.get))
    assert "data/sprays.json: changed" in found
    assert "diseases.yaml: not in the cloud" in found


def test_a_pesticide_on_one_list_only_is_named():
    app = APP.replace("  'tc-1',\n", "  'other',\n")
    assert check.differences(manifest(), app, CLOUD.get) == [
        "banned pesticide only on one side: other",
        "banned pesticide only on one side: tc-1",
    ]


def test_an_old_manifest_without_the_cloud_files_does_not_pass():
    old = manifest()
    old["inputs"]["files"] = old["inputs"]["files"][:2]
    assert "rebuild the pack" in check.differences(old, APP, CLOUD.get)[0]
