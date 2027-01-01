"""Cache complete rustc incremental units, never Cargo test executables or fingerprints."""
import json
import os
from pathlib import Path
import re
import shutil
import stat
import sys
import tempfile

LIMIT = 2 * 1024**3
MANIFEST = "manifest.json"
# In descending total compiler-unit time from the 1.3.8 timing report.
PRIORITY = (
    "rf_app", "rf_win", "rf_core", "rustdecoder", "rf_convert",
    "rf_archive", "rf_player", "rf_settings", "rf_shellguard",
    "rf_glass", "rf_ui", "rf_nearby", "rf_dialog",
)


def rank(name):
    match = re.fullmatch(r"([a-z0-9_]+)-[a-z0-9]+", name)
    if match and match[1] in PRIORITY:
        return PRIORITY.index(match[1])
    return None


def checked_stat(path):
    mode = path.lstat()
    if stat.S_ISLNK(mode.st_mode) or (
        getattr(mode, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
    ):
        raise ValueError(f"Refusing cache link: {path}")
    return mode


def size(path):
    mode = checked_stat(path)
    if stat.S_ISREG(mode.st_mode):
        return mode.st_size
    if stat.S_ISDIR(mode.st_mode):
        return sum(size(child) for child in path.iterdir())
    raise ValueError(f"Not a cache file or directory: {path}")


def manifest(rows):
    return json.dumps({"schema": 2, "units": rows}, separators=(",", ":")).encode("utf-8")


def choose(rows, limit=LIMIT):
    selected = []
    total = 0
    for row in sorted(rows, key=lambda row: (rank(row["name"]), -row["bytes"], row["name"])):
        trial = selected + [row]
        if row["bytes"] > 0 and total + row["bytes"] + len(manifest(trial)) <= limit:
            selected = trial
            total += row["bytes"]
    return selected


def summary(message):
    print(message)
    if output := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(output, "a", encoding="utf-8") as stream:
            stream.write(message + "\n")


def prepare(incremental, stage, limit=LIMIT):
    if stage.exists():
        # A cache miss can leave a partial extraction; rebuild the owned staging directory.
        if not stat.S_ISDIR(checked_stat(stage).st_mode):
            raise ValueError("Invalid incremental staging directory")
        shutil.rmtree(stage)
    candidates = []
    if incremental.is_dir():
        for unit in incremental.iterdir():
            if rank(unit.name) is None or not stat.S_ISDIR(checked_stat(unit).st_mode):
                continue
            candidates.append({"name": unit.name, "bytes": size(unit)})
    selected = choose(candidates, limit)
    names = {row["name"] for row in selected}
    for row in sorted(candidates, key=lambda row: (rank(row["name"]), -row["bytes"], row["name"])):
        decision = "selected" if row["name"] in names else "skipped"
        print(f'Incremental {row["name"]}: {row["bytes"]} bytes ({decision})')
    raw = sum(row["bytes"] for row in selected) + len(manifest(selected)) if selected else 0
    summary(f"Test incremental subset: {len(selected)}/{len(candidates)} units, {raw} raw bytes "
            f"(candidates {sum(row['bytes'] for row in candidates)} bytes, limit {limit})")
    if selected:
        stage.mkdir()
        for row in selected:
            # Rename the entire rustc unit on the same workspace volume; no partial session.
            (incremental / row["name"]).rename(stage / row["name"])
        (stage / MANIFEST).write_bytes(manifest(selected))
    return bool(selected)


def restore(incremental, stage, limit=LIMIT):
    if not stat.S_ISDIR(checked_stat(stage).st_mode):
        raise ValueError("Invalid incremental staging directory")
    manifest_file = stage / MANIFEST
    mode = checked_stat(manifest_file)
    if not stat.S_ISREG(mode.st_mode) or mode.st_size > 65536:
        raise ValueError("Invalid incremental manifest")
    payload = manifest_file.read_bytes()
    record = json.loads(payload)
    rows = record["units"]
    if record["schema"] != 2 or not isinstance(rows, list) or not rows:
        raise ValueError("Invalid incremental cache schema")
    names = set()
    total = len(payload)
    # Validate all units before making any unit visible to rustc.
    for row in rows:
        name, expected = row["name"], row["bytes"]
        if not isinstance(name, str) or rank(name) is None or name in names:
            raise ValueError("Invalid incremental unit name")
        unit = stage / name
        if (type(expected) is not int or expected <= 0
                or not stat.S_ISDIR(checked_stat(unit).st_mode) or size(unit) != expected):
            raise ValueError(f"Invalid incremental unit: {name}")
        names.add(name)
        total += expected
    if total > limit or {p.name for p in stage.iterdir()} != names | {MANIFEST}:
        raise ValueError("Incomplete or oversized incremental cache")
    incremental.mkdir(parents=True, exist_ok=True)
    if not stat.S_ISDIR(checked_stat(incremental).st_mode):
        raise ValueError("Invalid incremental target directory")
    if any((incremental / name).exists() for name in names):
        raise ValueError("Refusing to replace an existing incremental unit")
    for name in sorted(names):
        (stage / name).rename(incremental / name)
    summary(f"Restored {len(names)} complete compiler units, {total} raw bytes")
    return names


def self_test():
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        source = root / "target" / "debug" / "incremental"
        stage = root / ".bd-test-incremental"
        for name, n in (("rf_app-toolarge", 2000), ("rf_app-big", 450), ("rf_win-small", 200),
                        ("rf_core-small", 100), ("unknown-crate", 200)):
            unit = source / name / "session"
            unit.mkdir(parents=True)
            (unit / "work-products.bin").write_bytes(b"x" * n)
        assert prepare(source, stage, 700)
        rows = json.loads((stage / MANIFEST).read_bytes())["units"]
        names = {row["name"] for row in rows}
        assert names == {"rf_app-big", "rf_core-small"}, names
        assert size(stage) <= 700
        assert (source / "rf_app-toolarge").exists()
        assert (source / "rf_win-small").exists()
        payload = (stage / MANIFEST).read_bytes()
        (stage / MANIFEST).write_bytes(manifest([{"name": "../escape", "bytes": 1}]))
        try:
            restore(root / "other", stage, 700)
            raise AssertionError("Traversal name was accepted")
        except ValueError:
            pass
        (stage / MANIFEST).write_bytes(payload)
        p = stage / "rf_app-big" / "session" / "work-products.bin"
        p.write_bytes(b"broken")
        try:
            restore(root / "other", stage, 700)
            raise AssertionError("Incomplete unit was accepted")
        except ValueError:
            pass
        p.write_bytes(b"x" * 450)
        assert restore(root / "other", stage, 700) == names
        assert (root / "other" / "rf_app-big" / "session" / "work-products.bin").read_bytes() == b"x" * 450
    print("Incremental-cache selection and restore self-test passed")


if __name__ == "__main__":
    command = sys.argv[1]
    if command == "self-test":
        self_test()
    elif command == "prepare":
        if prepare(Path("target/debug/incremental"), Path(".bd-test-incremental")):
            with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as stream:
                stream.write("save=true\n")
    elif command == "restore":
        restore(Path("target/debug/incremental"), Path(".bd-test-incremental"))
    else:
        raise ValueError(f"Unknown command: {command}")
