#!/usr/bin/env python3
"""Measure cache decoding and fresh embedded PPX processes without PostgreSQL."""

import argparse
import itertools
import json
import math
import os
from pathlib import Path
import platform
import shutil
import shlex
import statistics
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]


def run(command, **kwargs):
    return subprocess.run(command, check=True, **kwargs)


def version(command):
    return subprocess.check_output(command, cwd=ROOT, text=True).strip()


def process_measurement(driver, source, samples, warmups, env):
    # Check the textual expansion once, outside the timed binary-AST runs.
    expanded = subprocess.check_output(
        [str(driver), "--impl", str(source)], env=env
    )
    if b"[%pgsql" in expanded:
        raise RuntimeError("PPX left an unexpanded quotation")
    command = [str(driver), "-dump-ast", "--impl", str(source)]
    for _ in range(warmups):
        run(command, env=env, stdout=subprocess.DEVNULL)
    times = []
    for _ in range(samples):
        started = time.perf_counter()
        run(command, env=env, stdout=subprocess.DEVNULL)
        times.append(time.perf_counter() - started)
    return {
        "median_seconds": statistics.median(times),
        "p95_seconds": sorted(times)[math.ceil(0.95 * len(times)) - 1],
        "samples_seconds": times,
    }


def build_driver(workspace, provider, env):
    shutil.copyfile(provider, workspace / "cache_provider.ml")
    started = time.perf_counter()
    run(["dune", "build", "--root", str(workspace), "--display", "quiet", "main.exe"],
        env=env, stdout=subprocess.DEVNULL)
    return workspace / "_build/default/main.exe", time.perf_counter() - started


def render(report):
    lines = [
        "# Стоимость query cache в PPX",
        "",
        f"- OCaml: `{report['ocaml']}`; Dune: `{report['dune']}`.",
        f"- Платформа: `{report['platform']}`; CPU: `{report['cpu']}`.",
        f"- Команда: `{report['command']}`.",
        f"- Повторения: {report['samples']}; прогревы: {report['warmups']}.",
        "- Время — медиана / p95 в миллисекундах; lookup — в микросекундах.",
        "- JSON, shared и PG’OCaml — независимые полные операции, их времена не складываются.",
        "- Синтетика использует один параметр text и результаты text; SQL дополняется комментарием.",
        "- Драйвер обрабатывает один `.ml` в новом процессе; stdout binary AST направлен в /dev/null.",
        "- Перед измерениями драйвер собран и запущен; файловый кэш ОС прогрет.",
        "",
    ]
    baseline = report.get("baseline")
    if baseline:
        lines += [
            f"PPX без кэша и quotations: {baseline['median_seconds'] * 1000:.3f} / "
            f"{baseline['p95_seconds'] * 1000:.3f} мс. "
            f"Подготовка базового драйвера: {report['baseline_build_seconds']:.3f} с.", "",
        ]
    lines += [
        "| Сценарий | JSON / embedded, МиБ | JSON | Shared | PG’OCaml | Lookup hit / miss, мкс |",
        "|---|---:|---:|---:|---:|---:|",
    ]
    for case in report["cases"]:
        operations = {item["name"]: item for item in case["measurements"]}
        def timing(name, scale=1000):
            item = operations[name]
            return f"{item['median_seconds'] * scale:.3f}/{item['p95_seconds'] * scale:.3f}"
        lines.append(
            f"| {case['name']} | {case['readable_bytes'] / 2**20:.2f} / "
            f"{case['embedded_bytes'] / 2**20:.2f} | {timing('json_compact')} | "
            f"{timing('shared_compact')} | {timing('pgocaml_compact')} | "
            f"{timing('lookup_hit', 1e6)} · {timing('lookup_miss', 1e6)} |"
        )
    lines += ["", "| Сценарий | Create, мс | Только индекс, мс | Только категория SQL, мс |", "|---|---:|---:|---:|"]
    for case in report["cases"]:
        operations = {item["name"]: item for item in case["measurements"]}
        def timing(name):
            item = operations[name]
            return f"{item['median_seconds'] * 1000:.3f}/{item['p95_seconds'] * 1000:.3f}"
        lines.append(f"| {case['name']} | {timing('create')} | {timing('index_build')} | {timing('kind_scan')} |")
    lines += ["", "| Сценарий | PPX 0 quotations, мс | PPX 1 quotation, мс | PPX 10 quotations, мс | Подготовка (вкл. codegen) / codegen / сборка драйвера, с |", "|---|---:|---:|---:|---:|"]
    for case in report["cases"]:
        if "processes" not in case:
            continue
        def process(name):
            item = case["processes"][name]
            return f"{item['median_seconds'] * 1000:.3f}/{item['p95_seconds'] * 1000:.3f}"
        lines.append(
            f"| {case['name']} | {process('zero')} | {process('one')} | {process('ten')} | "
            f"{case['preparation_seconds']:.3f} / {case['codegen_seconds']:.3f} / "
            f"{case['driver_build_seconds']:.3f} |"
        )
    lines += ["", "| Сценарий | Аллокации Shared / PG’OCaml, МиБ | Minor GC Shared / PG’OCaml | Major GC Shared / PG’OCaml |", "|---|---:|---:|---:|"]
    for case in report["cases"]:
        operations = {item["name"]: item for item in case["measurements"]}
        shared = operations["shared_compact"]
        pgocaml = operations["pgocaml_compact"]
        lines.append(
            f"| {case['name']} | {shared['median_allocated_bytes'] / 2**20:.2f} / "
            f"{pgocaml['median_allocated_bytes'] / 2**20:.2f} | "
            f"{shared['median_minor_collections']:.2f} / {pgocaml['median_minor_collections']:.2f} | "
            f"{shared['median_major_collections']:.2f} / {pgocaml['median_major_collections']:.2f} |"
        )
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path, help="Existing v3 cache; in-process measurements only")
    parser.add_argument("--queries", nargs="+", type=int, default=[100, 1000, 5000, 10000])
    parser.add_argument("--fields", nargs="+", type=int, default=[4, 16])
    parser.add_argument("--sql-bytes", nargs="+", type=int, default=[128, 2048])
    parser.add_argument("--samples", type=int, default=20)
    parser.add_argument("--warmups", type=int, default=2)
    parser.add_argument("--output", type=Path, default=ROOT / "_build/query-cache-bench")
    args = parser.parse_args()
    if (args.samples < 1 or args.warmups < 0 or any(n < 1 for n in args.queries + args.sql_bytes)
            or any(n < 1 or n > 26 for n in args.fields)):
        parser.error("counts and sizes must be positive; fields must be in 1..26")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    build_started = time.perf_counter()
    run(["dune", "build", "--root", str(ROOT), "@install", "benchmark/query_cache_bench.exe"])
    env = os.environ.copy()
    env["OCAMLPATH"] = str(ROOT / "_build/install/default/lib") + os.pathsep + env.get("OCAMLPATH", "")
    for name in ["DUNE_BUILD_DIR", "DUNE_SOURCEROOT"]:
        env.pop(name, None)
    try:
        cpu = next(line.split(":", 1)[1].strip() for line in Path("/proc/cpuinfo").read_text().splitlines() if line.startswith("model name"))
    except (OSError, StopIteration):
        cpu = platform.processor()
    report = {
        "ocaml": version(["ocamlc", "-version"]),
        "dune": version(["dune", "--version"]),
        "platform": platform.platform(),
        "cpu": cpu,
        "command": shlex.join(["opam", "exec", "--", "python3", "benchmark/query_cache_bench.py", *sys.argv[1:]]),
        "samples": args.samples,
        "warmups": args.warmups,
        "benchmark_build_seconds": time.perf_counter() - build_started,
        "cases": [],
    }
    def save():
        (output / "results.json").write_text(json.dumps(report, indent=2) + "\n")
        (output / "results.md").write_text(render(report))
    matrix = [("actual", None)] if args.cache else [
        (f"q{q}-f{f}-s{s}", (q, f, s))
        for q, f, s in itertools.product(args.queries, args.fields, args.sql_bytes)
    ]
    with tempfile.TemporaryDirectory(prefix="typed-sql-cache-bench-") as temporary:
        workspace = Path(temporary)
        (workspace / "dune-project").write_text("(lang dune 3.14)\n(name cache_bench_driver)\n")
        (workspace / "dune").write_text(
            "(executable (name main) (modules main cache_provider)\n"
            " (libraries base ppxlib typed-sql-pgocaml-ppx) (link_flags -linkall))\n")
        (workspace / "main.ml").write_text(
            "open! Base\nopen! Cache_provider\nlet () =\n"
            "  ignore (Typed_sql_pgocaml_ppx.Query_bind.scan \"SELECT 1\" : (_, _) Result.t);\n"
            "  Ppxlib.Driver.standalone ()\n")
        if not args.cache:
            empty = workspace / "empty.ml"
            empty.write_text("open! Base\n")
            driver, elapsed = build_driver(workspace, empty, env)
            baseline_source = workspace / "zero.ml"
            baseline_source.write_text("let value = 1\n")
            report["baseline"] = process_measurement(driver, baseline_source, args.samples, args.warmups, env)
            report["baseline_build_seconds"] = elapsed
        for name, dimensions in matrix:
            print(f"{name}: measuring cache operations", flush=True)
            case_dir = output / name
            case_dir.mkdir(exist_ok=True)
            command = [str(ROOT / "_build/default/benchmark/query_cache_bench.exe"),
                       "--output", str(case_dir), "--samples", str(args.samples), "--warmups", str(args.warmups)]
            if args.cache:
                command += ["--cache", str(args.cache.resolve())]
            else:
                q, f, s = dimensions
                command += ["--queries", str(q), "--fields", str(f), "--sql-bytes", str(s)]
            case = json.loads(subprocess.check_output(command, text=True))
            case["name"] = name
            if dimensions:
                case["dimensions"] = {"queries": q, "fields": f, "sql_bytes": s}
                print(f"{name}: building and measuring fresh PPX processes", flush=True)
                driver, elapsed = build_driver(workspace, case_dir / "cache_provider.ml", env)
                case["driver_build_seconds"] = elapsed
                case["processes"] = {
                    source: process_measurement(driver, case_dir / f"{source}.ml", args.samples, args.warmups, env)
                    for source in ["zero", "one", "ten"]
                }
            report["cases"].append(case)
            save()
    print(f"Results: {output / 'results.md'}", flush=True)


if __name__ == "__main__":
    main()
