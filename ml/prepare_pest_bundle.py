"""Install the Android pest assets or rebuild the versioned offline knowledge pack."""
import argparse
from contextlib import closing
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sqlite3
import sys
from tempfile import TemporaryDirectory
from urllib.parse import urlsplit
from urllib.request import urlopen
from zipfile import BadZipFile, ZipFile

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / "apps/mobile/android/app/pest_bundle"
KNOWLEDGE = ROOT / "knowledge_packs/pest"
KNOWLEDGE_DB = KNOWLEDGE / "documents.sqlite"
CACHE = ROOT / "ml/build/pest-downloads"
DEFAULT_MODEL = ROOT / "ml/build/croptimum-pest-model-int8.zip"
MODEL_NAME = DEFAULT_MODEL.name
MODEL_FILE = "vision.onnx"
MODEL_SIZE = 28604830
MODEL_SHA256 = "8c126f835be082bd031629988003a5169210559964370042b474668b760aa952"
REFERENCE_BANK = ROOT / "ml/pest/references.f16"
REFERENCE_SHA256 = "68bf52b8a42edd0dd95f32b0ae8753902699845650a5b27220fe600ee778667e"
LIBRARIES = {
    "runtime.aar": (
        "onnxruntime-android-1.24.3.aar",
        "https://repo.maven.apache.org/maven2/com/microsoft/onnxruntime/"
        "onnxruntime-android/1.24.3/onnxruntime-android-1.24.3.aar",
        "sha256",
        "67397e4a970e75617f765d2015ceaf911917e1d822276cfb5792744e8085cbce",
    ),
    "sqlite.aar": (
        "sqlite-android-3550000.aar",
        "https://www.sqlite.org/2026/sqlite-android-3550000.aar",
        "sha3_256",
        "1ce7afbda398698da55c2582a93cfc48b497375312249983adf442559768f41c",
    ),
}
MAX_MODEL_ARCHIVE = 40 * 1024 * 1024


def digest(path, algorithm="sha256"):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, algorithm).hexdigest()


def download(url, destination, limit):
    if urlsplit(url).scheme != "https":
        raise ValueError("Download sources must use HTTPS.")
    with urlopen(url, timeout=90) as response:
        if urlsplit(response.geturl()).scheme != "https":
            raise ValueError("Download redirected outside HTTPS.")
        with destination.open("wb") as target:
            remaining = limit
            while chunk := response.read(1024 * 1024):
                remaining -= len(chunk)
                if remaining < 0:
                    raise ValueError(f"Download is larger than allowed for {destination.name}.")
                target.write(chunk)


def android_libraries():
    CACHE.mkdir(parents=True, exist_ok=True)
    libraries = {}
    for asset, (filename, url, algorithm, expected) in LIBRARIES.items():
        cached = CACHE / filename
        if cached.is_file() and digest(cached, algorithm) == expected:
            print(f"Using verified {filename}", flush=True)
        else:
            print(f"Downloading {filename}", flush=True)
            with TemporaryDirectory(dir=CACHE) as folder:
                candidate = Path(folder) / filename
                download(url, candidate, 48 * 1024 * 1024)
                if digest(candidate, algorithm) != expected:
                    raise ValueError(f"Checksum mismatch for {filename}.")
                os.replace(candidate, cached)
        libraries[asset] = cached
    return libraries


def extract_model(source, staging, assets):
    if source.startswith("https://"):
        archive_path = staging / MODEL_NAME
        print(f"Downloading {MODEL_NAME}", flush=True)
        download(source, archive_path, MAX_MODEL_ARCHIVE)
    else:
        archive_path = Path(source).expanduser()
        if not archive_path.is_file():
            raise ValueError(f"Model archive not found at {archive_path}.")
    with ZipFile(archive_path) as archive:
        try:
            entry = archive.getinfo(MODEL_FILE)
        except KeyError as error:
            raise ValueError(f"The model ZIP must contain {MODEL_FILE} at its root.") from error
        if entry.file_size != MODEL_SIZE:
            raise ValueError(f"Unexpected size for {MODEL_FILE}.")
        with archive.open(entry) as stream, (assets / MODEL_FILE).open("wb") as target:
            shutil.copyfileobj(stream, target)


def create_knowledge_pack(database):
    catalog_path = KNOWLEDGE / "catalog.json"
    catalog = json.loads(catalog_path.read_text(encoding="utf-8"))
    if len(catalog) != 102:
        raise ValueError("The catalog must contain all 102 IP102 classes in ID order.")
    count = 0
    with closing(sqlite3.connect(database)) as db:
        db.execute("CREATE TABLE documents(id INTEGER PRIMARY KEY, label TEXT, source TEXT, markdown TEXT)")
        try:
            db.execute("CREATE VIRTUAL TABLE passages USING fts5(pest, heading, body, tokenize='unicode61')")
        except sqlite3.OperationalError as error:
            raise ValueError("Python must use a SQLite build with FTS5 support.") from error

        for path in sorted((KNOWLEDGE / "profiles").glob("*.md")):
            body = path.read_text(encoding="utf-8-sig")
            match = re.search(r"(?m)^class_index:\s*(\d+)$", body)
            if not match or not 0 <= int(match.group(1)) < len(catalog):
                raise ValueError(f"Invalid class_index in {path.name}.")
            class_id = int(match.group(1))
            label = catalog[class_id]["label"]
            raw_name = re.search(r"(?m)^raw_name:[ \t]*(.+)$", body)
            if not raw_name or raw_name.group(1).strip().strip("\"'").casefold() != label.casefold():
                raise ValueError(f"IP102 label mismatch in {path.name}.")
            db.execute("INSERT INTO documents VALUES(?,?,?,?)", (class_id, label, path.name, body))

            rows = []
            for title, section in re.findall(r"^## (.+?)\n(.*?)(?=^## |\Z)", body, re.M | re.S):
                if title in {"Confidence Note", "Sources"}:
                    continue
                for line in section.splitlines():
                    line = line.strip().replace("**", "")
                    if line:
                        rows.append((f"pest{class_id}", title, line))
            if not rows:
                raise ValueError(f"No searchable passages in {path.name}.")
            db.executemany("INSERT INTO passages VALUES(?,?,?)", rows)
            count += 1

        if not count:
            raise ValueError("No pest profile source documents found.")
        db.execute("INSERT INTO passages(passages) VALUES ('optimize')")
        db.execute("INSERT INTO passages(passages) VALUES ('integrity-check')")
        db.commit()
        passages = db.execute("SELECT count(*) FROM passages").fetchone()[0]
    print(f"Built the offline KB with {count} profiles and {passages} searchable passages.", flush=True)


def rebuild_knowledge_pack():
    with TemporaryDirectory(dir=KNOWLEDGE) as folder:
        database = Path(folder) / KNOWLEDGE_DB.name
        create_knowledge_pack(database)
        os.replace(database, KNOWLEDGE_DB)
    print(f"Updated {KNOWLEDGE_DB}")


def choose_model_source(source):
    if source:
        return source
    if DEFAULT_MODEL.is_file():
        return str(DEFAULT_MODEL)
    current = DEST / "assets/pest" / MODEL_FILE
    if current.is_file() and digest(current) == MODEL_SHA256:
        return None
    raise ValueError(
        "Get the pinned model archive from the team and pass it as --model-source PATH_OR_HTTPS_URL. "
        "Run this script with --help for the supported options."
    )


def install_pest_bundle(libraries, model_source):
    # Stage and verify every input before replacing the current Android assets.
    with TemporaryDirectory(dir=CACHE) as folder:
        staging = Path(folder)
        assets = staging / "assets"
        assets.mkdir()
        if model_source is not None:
            extract_model(model_source, staging, assets)
        else:
            shutil.copyfile(DEST / "assets/pest" / MODEL_FILE, assets / MODEL_FILE)
        shutil.copyfile(REFERENCE_BANK, assets / REFERENCE_BANK.name)
        # The checkpoint orders numbered ImageFolder directories lexicographically.
        (assets / "order.txt").write_bytes("\n".join(map(str, sorted(range(102), key=str))).encode("ascii"))
        shutil.copyfile(KNOWLEDGE / "catalog.json", assets / "catalog.json")
        shutil.copyfile(KNOWLEDGE_DB, assets / KNOWLEDGE_DB.name)
        hashes = {name: digest(assets / name) for name in
                  (MODEL_FILE, REFERENCE_BANK.name, "order.txt", KNOWLEDGE_DB.name)}
        if hashes[MODEL_FILE] != MODEL_SHA256:
            raise ValueError("Checksum mismatch for vision.onnx. Use the pinned INT8 model archive.")
        if hashes[REFERENCE_BANK.name] != REFERENCE_SHA256:
            raise ValueError("Checksum mismatch for the repository's pest reference bank.")
        (assets / "hashes.json").write_text(json.dumps(hashes), encoding="utf-8")
        (staging / "ready").write_text(hashes[MODEL_FILE], encoding="ascii")
        for name, cached in libraries.items():
            shutil.copyfile(cached, staging / name)

        dest_assets = DEST / "assets/pest"
        dest_assets.mkdir(parents=True, exist_ok=True)
        (DEST / "ready").unlink(missing_ok=True)
        for path in assets.iterdir():
            os.replace(path, dest_assets / path.name)
        for name in libraries:
            os.replace(staging / name, DEST / name)
        os.replace(staging / "ready", DEST / "ready")
    print(f"Prepared Android Pest Agent assets in {DEST}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model-source", default=os.getenv("CROPTIMUM_PEST_MODEL_SOURCE"),
                        help="Path or HTTPS URL for the ZIP containing the pinned vision.onnx.")
    actions = parser.add_mutually_exclusive_group()
    actions.add_argument("--libraries-only", action="store_true",
                         help="Download and verify only the Android libraries.")
    actions.add_argument("--rebuild-kb", action="store_true",
                         help="Rebuild the repository's SQLite pack from its Markdown profiles and catalog.")
    args = parser.parse_args()
    try:
        if args.rebuild_kb:
            rebuild_knowledge_pack()
        elif args.libraries_only:
            android_libraries()
        else:
            source = choose_model_source(args.model_source)
            install_pest_bundle(android_libraries(), source)
    except (OSError, ValueError, sqlite3.Error, BadZipFile) as error:
        print(f"Pest setup failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
