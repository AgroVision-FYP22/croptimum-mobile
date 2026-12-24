# Knowledge pack tools

`build_disease_pack.py` turns the cloud repository's disease ontology and knowledge chunks into the offline disease pack. It needs Python 3.11 or later with a `sqlite3` module that includes FTS5.

Run these from this folder.

## Set up

```powershell
py -3.11 -m venv .venv
```

```powershell
.venv\Scripts\python.exe -m pip install -r requirements.txt
```

## Copy the inputs

All inputs must come from one commit of `product-agrovision`. On Windows, check it out with `core.autocrlf=false`; changed line endings change the hashes, and the match check below then fails.

Two files are copied from `agentic-engine/src/agents/workers/disease_agent/data/`. Replace `<clone>` with the path of your clone. The `inputs` folder is ignored by git; keep it that way.

```powershell
$data = "<clone>\agentic-engine\src\agents\workers\disease_agent\data"
New-Item -ItemType Directory -Force ..\sources\disease\inputs | Out-Null
Copy-Item "$data\ontology\diseases.yaml", "$data\knowledge\chunks.jsonl" ..\sources\disease\inputs
```

The third holds the spray tables. Export it with the cloud engine's own Python environment, because it runs the cloud's code:

```powershell
<clone>\agentic-engine\.venv\Scripts\python.exe -X utf8 export_cloud_treatments.py --cloud <clone> --out ..\sources\disease\inputs\treatments.json
```

Note the commit the files came from:

```powershell
git -C <clone> rev-parse HEAD
```

## Build

```powershell
.venv\Scripts\python.exe build_disease_pack.py `
  --ontology ..\sources\disease\inputs\diseases.yaml `
  --chunks ..\sources\disease\inputs\chunks.jsonl `
  --treatments ..\sources\disease\inputs\treatments.json `
  --sources ..\sources\disease\sources.json `
  --out-dir ..\build\disease `
  --pack-version 0.2.0 `
  --created-at 2026-12-24T00:00:00Z `
  --source-commit <commit>
```

`--created-at` is an argument so that a build can be repeated: the same inputs and arguments give byte-identical files on the same SQLite version.

## Compare with the cloud

This fails when the cloud's disease files, or its list of banned pesticides, differ from what the phone has. Run `git fetch` in the clone first.

```powershell
.venv\Scripts\python.exe check_cloud_match.py --cloud <clone> --ref origin/main --manifest ..\build\disease\manifest.json
```

## Check

```powershell
.venv\Scripts\python.exe -m pytest
```

```powershell
.venv\Scripts\python.exe -m ruff check .
```

```powershell
.venv\Scripts\python.exe -m ruff format --check .
```

The tests use only the synthetic files in `tests/fixtures`. `alias_norm_vectors.json` there lists how names must be normalised, so the Dart reader can test against the same strings.
