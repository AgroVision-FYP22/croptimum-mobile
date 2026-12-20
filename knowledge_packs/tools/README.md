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

The two files come from `product-agrovision`, under `agentic-engine/src/agents/workers/disease_agent/data/`. Replace `<clone>` with the path of your clone. The `inputs` folder is ignored by git; keep it that way.

```powershell
$data = "<clone>\agentic-engine\src\agents\workers\disease_agent\data"
New-Item -ItemType Directory -Force ..\sources\disease\inputs | Out-Null
Copy-Item "$data\ontology\diseases.yaml", "$data\knowledge\chunks.jsonl" ..\sources\disease\inputs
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
  --sources ..\sources\disease\sources.json `
  --out-dir ..\build\disease `
  --pack-version 0.1.0 `
  --created-at 2026-12-14T00:00:00Z `
  --source-commit <commit>
```

`--created-at` is an argument so that a build can be repeated: the same inputs and arguments give byte-identical files on the same SQLite version.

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
