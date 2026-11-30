#!/usr/bin/env python3
"""Runs TLC on one configuration of the TLA+ model of the solo queue.

Run from the repository root:

    python3 tool/model_check.py run NAME [--workers N] [--heap MB]

NAME is a file in `model/solo/` without `.cfg`: `queue`, `small`, `livefix`.
The exit code is 0 only when TLC said "No error has been found".

TLC is the one pinned file, `tla2tools.jar` v1.7.4. `TLA2TOOLS` names a copy
of it; without that the runner keeps one in `~/.cache/solo-model/`, fetching
it from `TLA2TOOLS_URL` (by default the GitHub release) when it is missing.
A file whose SHA-256 differs from the pinned one is never run and never
deleted. `MODEL_LOG_DIR` names the directory for the full TLC output; without
it the output goes to a fresh temporary directory.

Only the standard library is used. Java 11 or newer is required.
"""

import argparse
import dataclasses
import hashlib
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
MODEL_DIR = ROOT / "model" / "solo"
SPEC = "SoloQueue.tla"

JAR_SHA256 = "936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88"
JAR_URL = (
    "https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/"
    "tla2tools.jar"
)


@dataclasses.dataclass(frozen=True)
class Verdict:
    # One of: ok, invariant, temporal, deadlock, parse_error,
    # out_of_memory, unknown.
    kind: str
    invariant: str | None = None
    steps: int | None = None
    generated: int | None = None
    distinct: int | None = None
    depth: int | None = None


def _int(pattern: str, text: str) -> int | None:
    m = re.search(pattern, text, re.M)
    return int(m.group(1)) if m else None


def parse_tlc_output(text: str) -> Verdict:
    """Reads the output of TLC. Anything unrecognised is `unknown`."""
    counts = dict(
        generated=_int(r"^(\d+) states generated", text),
        distinct=_int(r"^\d+ states generated, (\d+) distinct states", text),
        depth=_int(r"^The depth of the complete state graph search is (\d+)",
                   text),
    )
    states = re.findall(r"^State (\d+): (.*)$", text, re.M)
    steps = sum(1 for _, rest in states if not rest.startswith("Stuttering"))
    if "OutOfMemoryError" in text:
        return Verdict("out_of_memory")
    if re.search(r"Parse Error|Semantic errors|semantic analysis failed", text):
        return Verdict("parse_error")
    m = re.search(r"^Error: Invariant (\S+) is violated", text, re.M)
    if m:
        return Verdict("invariant", m.group(1), steps, **counts)
    if re.search(r"^Error: Temporal properties were violated", text, re.M):
        return Verdict("temporal", None, steps, **counts)
    if re.search(r"^Error: Deadlock reached", text, re.M):
        return Verdict("deadlock", None, steps, **counts)
    if (
        re.search(r"^Model checking completed\. No error has been found",
                  text, re.M)
        and None not in counts.values()
    ):
        return Verdict("ok", **counts)
    return Verdict("unknown")


def _section(text: str, pattern: str) -> bool:
    return any(
        re.match(pattern, line)
        for line in text.splitlines()
        if not line.lstrip().startswith("\\*")
    )


def has_properties(text: str) -> bool:
    return _section(text, r"\s*PROPERT(Y|IES)\b")


def check_config(text: str) -> None:
    """Refuses SYMMETRY together with PROPERTIES: TLC would miss violations."""
    if _section(text, r"\s*SYMMETRY\b") and has_properties(text):
        raise ValueError(
            "SYMMETRY and PROPERTIES in one configuration: TLC does not "
            "check liveness soundly under symmetry"
        )


def java_major(version_text: str) -> int:
    """The major version from the output of `java -version`."""
    m = re.search(r'version "(\d+)(?:\.(\d+))?', version_text)
    if not m:
        raise ValueError(f"no Java version in: {version_text!r}")
    first = int(m.group(1))
    if first == 1 and m.group(2) is not None:
        return int(m.group(2))
    return first


def cache_dir() -> pathlib.Path:
    return pathlib.Path.home() / ".cache" / "solo-model"


def _sha256(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _verify(path: pathlib.Path) -> pathlib.Path:
    if not path.is_file():
        raise RuntimeError(f"tla2tools.jar not found: {path}")
    actual = _sha256(path)
    if actual != JAR_SHA256:
        raise RuntimeError(
            f"{path} has SHA-256 {actual}, expected {JAR_SHA256}: "
            "refusing to run another TLC"
        )
    return path


def tlc_jar() -> pathlib.Path:
    """The pinned `tla2tools.jar`, checked against its SHA-256."""
    given = os.environ.get("TLA2TOOLS")
    if given:
        return _verify(pathlib.Path(given))
    cache = cache_dir()
    target = cache / f"tla2tools-{JAR_SHA256}.jar"
    if target.exists():
        return _verify(target)
    cache.mkdir(parents=True, exist_ok=True)
    url = os.environ.get("TLA2TOOLS_URL") or JAR_URL
    fd, tmp_name = tempfile.mkstemp(dir=cache, prefix=".download-")
    tmp = pathlib.Path(tmp_name)
    try:
        with os.fdopen(fd, "wb") as out, urllib.request.urlopen(url) as src:
            shutil.copyfileobj(src, out)
        _verify(tmp)
        os.replace(tmp, target)
    finally:
        tmp.unlink(missing_ok=True)
    return target


def default_heap_mb(jobs: int = 1) -> int:
    """Three quarters of the machine's memory, shared by `jobs` runs."""
    total = os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES")
    return max(512, int(total * 3 / 4 / jobs / (1 << 20)))


def tlc_command(
    cfg: pathlib.Path,
    *,
    workers: int | str,
    heap_mb: int,
    final_liveness: bool,
    metadir: pathlib.Path,
    tmpdir: pathlib.Path,
) -> list[str]:
    """The whole java command line for one TLC run, to run in MODEL_DIR."""
    cmd = [
        "java",
        "-XX:+UseParallelGC",
        f"-Xmx{heap_mb}m",
        # Each run unpacks the standard modules into its own directory:
        # several TLC starting at once race on a shared one.
        f"-Djava.io.tmpdir={tmpdir}",
        "-cp",
        str(tlc_jar()),
        "tlc2.TLC",
        "-deadlock",
        "-workers",
        str(workers),
        "-metadir",
        str(metadir),
    ]
    if final_liveness:
        cmd += ["-lncheck", "final"]
    # The spec is named relative to MODEL_DIR, where the command must run:
    # given by an absolute path, TLC fails to find the configuration file.
    cmd += ["-config", str(cfg), SPEC]
    return cmd


def run_tlc(
    cfg_text: str,
    *,
    name: str,
    workers: int | str,
    heap_mb: int,
    final_liveness: bool,
) -> tuple[Verdict, pathlib.Path]:
    """Runs TLC on a configuration; returns the verdict and the full output."""
    check_config(cfg_text)
    log_root = os.environ.get("MODEL_LOG_DIR")
    if log_root:
        pathlib.Path(log_root).mkdir(parents=True, exist_ok=True)
    log_dir = pathlib.Path(tempfile.mkdtemp(prefix="solo-model-log-", dir=log_root))
    log = log_dir / f"{name}.txt"
    work = pathlib.Path(tempfile.mkdtemp(prefix="solo-model-"))
    try:
        cfg = work / f"{name}.cfg"
        cfg.write_text(cfg_text)
        tmpdir = work / "jtmp"
        tmpdir.mkdir()
        cmd = tlc_command(
            cfg,
            workers=workers,
            heap_mb=heap_mb,
            final_liveness=final_liveness,
            metadir=work / "states",
            tmpdir=tmpdir,
        )
        with log.open("w") as out:
            proc = subprocess.run(
                cmd, stdout=out, stderr=subprocess.STDOUT, cwd=MODEL_DIR
            )
    finally:
        shutil.rmtree(work, ignore_errors=True)
    verdict = parse_tlc_output(log.read_text(errors="replace"))
    if verdict.kind == "ok" and proc.returncode != 0:
        verdict = Verdict("unknown")
    return verdict, log


def _java_ok() -> bool:
    try:
        proc = subprocess.run(
            ["java", "-version"], capture_output=True, text=True
        )
        major = java_major(proc.stderr + proc.stdout)
    except (OSError, ValueError) as e:
        print(f"model_check: cannot run java: {e}", file=sys.stderr)
        return False
    if major < 11:
        print(f"model_check: Java {major} found, 11 or newer needed",
              file=sys.stderr)
        return False
    return True


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)
    run = sub.add_parser("run", help="run TLC on model/solo/NAME.cfg")
    run.add_argument("name")
    run.add_argument("--workers", default="1")
    run.add_argument("--heap", type=int, default=None, help="-Xmx in MB")
    args = parser.parse_args(argv)

    cfg_path = MODEL_DIR / f"{args.name}.cfg"
    if not cfg_path.is_file():
        print(f"model_check: no such configuration: {cfg_path}",
              file=sys.stderr)
        return 2
    if not _java_ok():
        return 2
    text = cfg_path.read_text()
    workers: int | str = (
        int(args.workers) if args.workers.isdigit() else args.workers
    )
    heap = args.heap if args.heap is not None else default_heap_mb()
    try:
        verdict, log = run_tlc(
            text,
            name=args.name,
            workers=workers,
            heap_mb=heap,
            final_liveness=has_properties(text),
        )
    except (RuntimeError, ValueError) as e:
        print(f"model_check: {e}", file=sys.stderr)
        return 2
    print(verdict)
    print(f"output: {log}")
    return 0 if verdict.kind == "ok" else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
