# Offline knowledge pack inputs

Group reviewed source inventories or distributable documents by disease, pests, soil and general crop guidance. Record source, version, dates, applicability and redistribution rights. Build the derived indexes reproducibly and keep local generated packs out of the source tree.

The app-side loader, retrieval and evidence management belong in [croptimum_knowledge](../packages/croptimum_knowledge/README.md).

## Layout

| Path | Contents | In git |
|---|---|---|
| `schema/` | SQLite schema of each pack format | yes |
| `sources/<domain>/sources.json` | Metadata for each source: publisher, address, snapshot date, review and rights status | yes |
| `sources/<domain>/inputs/` | Copies of the upstream files | no |
| `tools/` | Python build tools and their tests | yes |
| `build/` | Generated packs and manifests | no |

## Disease pack

**Implemented:** the build tool and schema. **Planned:** the reader in `croptimum_knowledge`, manifest signing and pack updates.

**Build command**, run from `tools/` after the setup and input copy in [tools/README.md](tools/README.md):

```powershell
.venv\Scripts\python.exe build_disease_pack.py --ontology ..\sources\disease\inputs\diseases.yaml --chunks ..\sources\disease\inputs\chunks.jsonl --treatments ..\sources\disease\inputs\treatments.json --sources ..\sources\disease\sources.json --out-dir ..\build\disease --pack-version 0.2.0 --created-at 2026-12-24T00:00:00Z --source-commit <commit>
```

**Inputs**, both from `product-agrovision`:

- `treatments.json`: the spray table rows, exported by `export_cloud_treatments.py`.
- `diseases.yaml`: the disease ontology, which joins classifier labels to text.
- `chunks.jsonl`: passages scraped from the Department of Agriculture crop pages for tomato, potato and capsicum.

**Outputs:** `disease_pack.sqlite` (schema: [disease_pack_v2.sql](schema/disease_pack_v2.sql)) and `manifest.json`, which records the pack's hash, what it covers, the `product-agrovision` commit and the SHA-256 of each input file.

**What is left out**

- Every `chemical_control` passage. The same spray tables are stored as rows instead (`treatment`), as [ADR 0017](../docs/decisions/0017-doses-on-the-phone.md) decides.
- Passages that only say the source page gives nothing, such as a missing conditions section. A missing section is then reported as a gap instead of being shown as guidance.
- The ontology's free-text notes and pesticide table keys.

Some cultural control passages still mention reducing insect vectors with insecticides, without naming a product or rate, and two capsicum passages recommend biological agents (*Trichoderma*, *Pseudomonas fluorescens*). They need agronomist review.

**Coverage is thin in places.** In the August 2026 snapshot, five diseases that the classifier can name have no passages at all, because there is no Department of Agriculture page for them: tomato bacterial spot, leaf mould, mosaic virus and spider mites, and capsicum bacterial spot. Among the others, most have symptoms and cultural control, but only a few have conditions or prevention text.

## Soil packs

**Implemented:** both build tools, schemas and tests. **Planned:** signing and over-the-air updates. Decision record: [ADR 0007](../docs/decisions/0007-offline-soil-agent.md).

| Pack | Built by | Holds | Size (Dec 2026 inputs) |
|---|---|---|---|
| `soil_knowledge.sqlite` | `tools/build_soil_knowledge_pack.py` | Fertilizer schedules for 22 crops (37 tables), crop pH ranges, the FAO lime table, 682 knowledge-base passages with an FTS5 index | 1.1 MB |
| `soil_map.sqlite` | `tools/build_soil_map_pack.py` | 61,213 grid cells of about 1 km (9 properties × 5 depths as scaled integers) and the 48 agro-ecological regions | 8.1 MB, 2.3 MB gzipped |

**Inputs**, from `product-agrovision/agentic-engine`:

- `src/agents/workers/soil_agent/data/knowledge_base/`: the curated soil knowledge base (DOA pages transcribed as Markdown).
- `.local-soil-data/<property>/SL1..SL5.tif` and `.local-soil-data/sri_lanka_agro_eco_wgs84.geojson`: the national soil rasters and the zone map.

**How amounts get in.** [sources/soil/fertilizer_tables.json](sources/soil/fertilizer_tables.json) says what each fertilizer table means: crops, zone, water regime, district, growth habit, unit and layout. It holds no amounts. The build copies each amount from its table cell and fails on a cell that is neither a number nor a "not applied" mark, on a footnote mark the selection does not explain, on a column in the wrong unit, and on a blank cell unless the selection says the blank is unknown. Crop pH ranges are read from a quote that must appear word for word in the page.

**What is left out of passages:** the fertilizer schedule sections of crop pages and the paddy matrix (served as schedules instead), every table, and sections marked unverified or "do not use".

**Build commands**, run from `tools/` (macOS or Linux shown; the map tool needs `requirements-map.txt`):

```bash
python build_soil_knowledge_pack.py --kb ../sources/soil/inputs/knowledge_base --selection ../sources/soil/fertilizer_tables.json --sources ../sources/soil/sources.json --out-dir ../build/soil --pack-version 0.1.0 --created-at 2026-12-22T00:00:00Z --source-commit <commit>
```

```bash
python build_soil_map_pack.py --rasters ../sources/soil/inputs/rasters --zones ../sources/soil/inputs/rasters/sri_lanka_agro_eco_wgs84.geojson --sources ../sources/soil/sources.json --out-dir ../build/soil_map --pack-version 0.1.0 --created-at 2026-12-22T00:00:00Z
```

Rights for the DOA text and the soil database are unconfirmed, as for the disease pack: the inputs and packs stay out of git.

## Pest pack

The [Pest Agent pack](pest/README.md) contains its Markdown profiles, class catalog and complete read-only SQLite snapshot for Android.

## Rights and review status

Redistribution rights for the Department of Agriculture text and for the ontology are **unconfirmed**, and nobody has reviewed the content. Do not commit the input files or a generated pack, and do not ship a pack until the rights are confirmed. The pack and manifest carry `reviewStatus: unreviewed` and the manifest carries `rightsStatus: unconfirmed`.
