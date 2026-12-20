# `cluster-fmt` v2.0.0 Benchmark & Comparison

Measured on Linux (`x86_64`), comparing the standalone **193 KB** pure-Cluster `bin/cluster-fmt` binary (`--llvm -O2`, zero runtime dependencies) against a cold-start **Python 3** process (`json` C extension + `csv.DictReader` + Timsort), as well as standard C (`jq`) and Rust (`jaq` / `xsv`) CLI tools.

---

## 1. Speed & Wake-up Benchmark (5 runs each, including Combined Total)

| Task | Payload | `cluster-fmt` (min / avg) | Python 3 cold process (min / avg) | Speedup |
| --- | --- | --- | --- | --- |
| **Wake-up / Cold-Start Overhead** | `--version` vs `pass` | **0.43 ms / 0.51 ms** | 7.54 ms / 8.61 ms | **16.9× faster wake-up** |
| **Validate JSON** | `1.00 MB` (10,000 records) | 23.11 ms / 23.67 ms | **22.50 ms / 23.56 ms** | **1.00×** (matches C `_json`) |
| **Format + `--sort-keys`** | `1.00 MB` (10,000 records) | **30.75 ms / 32.05 ms** | 52.42 ms / 53.00 ms | **1.65× faster** |
| **Query `.users[-1].email`** | `1.00 MB` (10,000 records) | 23.18 ms / 24.09 ms | **22.36 ms / 22.65 ms** | **0.94×** (built-in `jq` syntax) |
| **CSV → JSON (with type inference)** | `722 KB` (15,000 rows) | **37.25 ms / 37.76 ms** | 63.52 ms / 64.82 ms | **1.72× faster** |
| **CSV Numeric Sort (`--desc`)** | `722 KB` (15,000 rows) | **43.05 ms / 43.33 ms** | 48.13 ms / 49.18 ms | **1.14× faster** |
| **OVERALL COMBINED TOTAL (all 6)** | **All tasks end-to-end** | **157.77 ms / 161.40 ms** | **216.48 ms / 221.82 ms** | **1.37× faster overall** |

---

## 2. Direct Feature & Footprint Comparison

| Feature / Metric | `cluster-fmt` v2.0.0 (Cluster) | `python -m json.tool` (Python) | `jq` (C) | `jaq` / `xsv` (Rust) |
| --- | --- | --- | --- | --- |
| **Binary / Runtime Size** | **193 KB** (`cluster-fmt`) / **430 KB** (`cluster-fmt.exe`) | 40+ MB Python runtime | ~1–2 MB (`libonig`) | ~1–5 MB each |
| **External Dependencies** | **0** | `python3` + stdlib/packages | `libonig` / libc | Separate tools needed |
| **Wake-up / Cold-Start Time** | **0.43 ms** | ~8.6 ms+ | ~1–2 ms | ~1 ms |
| **Formats Supported** | **JSON, JSON5 (`--lenient`), NDJSON, CSV/TSV, YAML, `.cld`, `.cl`/`.zk`** | JSON only | JSON only | `jaq`: JSON · `xsv`: CSV |
| **Cross-Format Conversion** | **`JSON ↔ YAML ↔ CSV/TSV ↔ .cld ↔ NDJSON`** | No | No | No |
| **Lenient JSON (comments + trailing commas)** | **Yes (`--lenient`)** | No | No | No |
| **Query Pipelines & Aggregates** | **`select`, `map`, `sort_by`, `unique_by`, `contains`, `sum`/`avg`/`min`/`max`, `stream`** | No | **Yes (full functional)** | **Yes (`jaq` full functional)** |
| **Tabular CSV Analytics** | **`summary`, `freq`, `sort`, `join`, `--cols`, `--head`/`--tail`** | No | No | **Yes (`xsv`)** |
| **Source Code Formatting** | **Yes (`.cl` / `.zk` with `--check` & `--in-place`)** | No (`black` separate) | No | No (`rustfmt` separate) |
| **Structural `diff` & `stats --json`** | **Yes (built in)** | No | No | No |
| **Interactive Wizard (no-arg prompt)** | **Yes** | No | No | No |
