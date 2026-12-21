# `cluster-fmt`

> **Status:** This project is under active development — new features will be continuously added over time, and it is **ready for testing and real-world use**.

A fast, zero-dependency, pure-Cluster CLI for validating, formatting, querying, diffing, inspecting, and converting **JSON**, **JSON5 (`--lenient`)**, **NDJSON**, **CSV/TSV**, and **`.cld` (Cluster Document)** files in a single **119 KB** native binary.

---

## Features

- **Strict & Lenient JSON:** RFC 8259 parser with exact `line, col` error reporting, plus `--lenient` mode for `//` / `/* */` comments and trailing commas.
- **Cross-Format Conversion:** Seamlessly convert **`JSON ↔ CSV/TSV ↔ .cld ↔ NDJSON`**.
- **`jq`-Style Queries:** Evaluate `.field`, `.[0]`, `.[-1]` (negative indexing), `.[]`, `len()`, `keys()`, `type()`, `first()`, `last()`.
- **Formatting & CI Checks:** Pretty-print with `--indent N`, `--minify`, `--sort-keys`, `--in-place`, and `--check` (exits `1` if unformatted).
- **Structural Diff & Stats:** Compare two files (`diff a.json b.json`) or inspect node/depth/key statistics (`stats file.json --json`).
- **Interactive Wizard:** Run `./bin/cluster-fmt` with no arguments for guided prompts.
- **Zero Dependencies:** Compiles to `119 KB` (Linux), `121 KB` (CL-IL), and `346 KB` (`cluster-fmt.exe` Windows).

---

## Quick Start

### Build from Source
```bash
cl build src/main.cl --llvm -O2 -o bin/cluster-fmt
```

### Common Commands
```bash
# Validate JSON (strict or lenient with comments/trailing commas)
./bin/cluster-fmt validate examples/sample.json
./bin/cluster-fmt validate examples/lenient.json5 --lenient

# Format, sort keys, minify, or check in CI
./bin/cluster-fmt examples/sample.json --sort-keys
./bin/cluster-fmt examples/sample.json --minify -o out.min.json
./bin/cluster-fmt examples/sample.json --check

# Convert between CSV, JSON, .cld, and NDJSON
./bin/cluster-fmt examples/sample.csv -f json
./bin/cluster-fmt examples/sample.cld -f json
./bin/cluster-fmt examples/sample.json -q .users -f csv
./bin/cluster-fmt examples/sample.json -q .users -f ndjson

# Query, diff, and inspect stats
./bin/cluster-fmt query examples/sample.json ".users[-1].name" --raw
./bin/cluster-fmt diff examples/sample.json examples/sample.cld
./bin/cluster-fmt stats examples/sample.json --json
```

---

## Tests & Benchmarks

Run the full test suite:
```bash
bash tests/run_all.sh
```

See [benchmark.md](benchmark.md) for performance numbers against Python 3.

---

## License

Non-Commercial License — see [LICENSE](LICENSE). For commercial licensing, contact `zk-mohammad@proton.me`.
