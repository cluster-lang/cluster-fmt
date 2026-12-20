#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/bin/cluster-fmt"
CLIL="$ROOT/bin/cluster-fmt-clil"
OUT="$ROOT/tests/out"
rm -rf "$OUT"
mkdir -p "$OUT"

echo "=== 1. Help & Version ==="
"$BIN" --help | grep -q "cluster-fmt v2.0.0"
"$BIN" --version | grep -q "cluster-fmt 2.0.0"

echo "=== 2. Validate (strict, lenient, broken line/col, CSV, .cld) ==="
"$BIN" validate "$ROOT/examples/sample.json"
"$BIN" validate "$ROOT/examples/sample.csv"
"$BIN" validate "$ROOT/examples/sample.cld"
if "$BIN" validate "$ROOT/examples/broken.json" > "$OUT/broken.err" 2>&1; then
  echo "Expected broken.json to fail strict validation"; exit 1
fi
grep -q "line 3" "$OUT/broken.err"
"$BIN" validate "$ROOT/examples/lenient.json5" --lenient

echo "=== 3. Format, Minify, Sort-Keys, Check ==="
"$BIN" "$ROOT/examples/sample.json" --sort-keys -o "$OUT/pretty_sorted.json"
"$BIN" "$OUT/pretty_sorted.json" --check
"$BIN" "$ROOT/examples/sample.json" --minify -o "$OUT/min.json"
python3 -c "import json; a=json.load(open('$ROOT/examples/sample.json')); b=json.load(open('$OUT/pretty_sorted.json')); c=json.load(open('$OUT/min.json')); assert a==b==c"

echo "=== 4. Cross-Format Conversions (JSON <-> CSV <-> .cld <-> YAML <-> NDJSON) ==="
"$BIN" "$ROOT/examples/sample.csv" -f json -o "$OUT/from_csv.json"
python3 -c "import json; d=json.load(open('$OUT/from_csv.json')); assert len(d)==3 and d[1]['name']=='Khan, Zaid' and d[0]['score']==98.5 and d[2]['active'] is False"
"$BIN" "$OUT/from_csv.json" -f csv -o "$OUT/roundtrip.csv"
"$BIN" "$ROOT/examples/sample.cld" -f json -o "$OUT/from_cld.json"
python3 -c "import json; d=json.load(open('$OUT/from_cld.json')); assert d['name']=='cluster-fmt' and d['author']['handle']=='zk-mohammad' and len(d['targets'])==3"
"$BIN" "$OUT/from_cld.json" -f cld -o "$OUT/roundtrip.cld"
"$BIN" validate "$OUT/roundtrip.cld"
"$BIN" "$ROOT/examples/sample.json" -f yaml -o "$OUT/sample.yaml"
"$BIN" "$OUT/sample.yaml" -f json -o "$OUT/from_yaml.json"
python3 -c "import json; d=json.load(open('$OUT/from_yaml.json')); assert d['service']=='cluster-api' and d['users'][1]['name']=='Zaid'"
"$BIN" query "$ROOT/examples/sample.json" ".users" -o "$OUT/users.json"
"$BIN" "$OUT/users.json" -f ndjson -o "$OUT/users.ndjson"
[ "$(wc -l < "$OUT/users.ndjson")" -eq 3 ]

echo "=== 5. Queries & Pipelines (select, map, sort_by, unique_by, sum, avg, min, max, contains) ==="
[ "$("$BIN" query "$ROOT/examples/sample.json" ".users[0].name" --raw)" = "Ayesha" ]
[ "$("$BIN" query "$ROOT/examples/sample.json" ".users[-1].name" --raw)" = "Omar" ]
[ "$("$BIN" query "$ROOT/examples/sample.json" ".users.len()")" = "3" ]
[ "$("$BIN" query "$ROOT/examples/sample.json" ".meta.type()" --raw)" = "object" ]
"$BIN" query "$ROOT/examples/sample.json" ".meta.keys()" --minify | grep -q '"region"'
[ "$("$BIN" query "$ROOT/examples/sample.json" ".users | .[] | select(.score >= 98) | .name" --raw | grep -c .)" -eq 2 ]
"$BIN" query "$ROOT/examples/sample.json" ".users | map(.name)" --minify | grep -q '\["Ayesha","Zaid","Omar"\]'
[ "$("$BIN" query "$ROOT/examples/sample.json" ".users | sort_by(.score) | first() | .name" --raw)" = "Omar" ]
[ "$("$BIN" query "$ROOT/examples/sample.json" ".users | map(.score) | max()")" = "99" ]
[ "$("$BIN" query "$ROOT/examples/sample.json" ".users | map(.score) | min()")" = "87.25" ]
[ "$("$BIN" query "$ROOT/examples/sample.json" ".users | map(.score) | sum()")" = "284.75" ]
[ "$("$BIN" query "$ROOT/examples/sample.json" ".service | contains(\"api\")")" = "true" ]

echo "=== 6. Streaming NDJSON ==="
[ "$("$BIN" stream "$OUT/users.ndjson" "select(.role == \"admin\") | .name" --raw)" = "Ayesha" ]

echo "=== 7. Tabular CSV Analytics (summary, freq, sort, join, --cols, --head) ==="
"$BIN" summary "$ROOT/examples/sample.csv" | grep -q "Rows: 3 | Columns: 5"
"$BIN" freq "$ROOT/examples/sample.csv" active | grep -q "true	2"
"$BIN" sort "$ROOT/examples/sample.csv" --by score --numeric --desc -o "$OUT/sorted.csv"
head -n 2 "$OUT/sorted.csv" | tail -n 1 | grep -q "Zaid"
cat > "$OUT/roles.csv" <<'CSV'
role,level
admin,10
maintainer,8
CSV
"$BIN" join "$ROOT/examples/sample.csv" "$OUT/roles.csv" --on role --cols name,role,level -o "$OUT/joined.csv"
grep -q "Ayesha,admin,10" "$OUT/joined.csv"
[ "$("$BIN" "$ROOT/examples/sample.csv" --head 1 -f json | python3 -c 'import sys,json; print(len(json.load(sys.stdin)))')" -eq 1 ]

echo "=== 8. Cluster Source Formatter (.cl) ==="
cat > "$OUT/messy.cl" <<'CL'
fn demo(x: int) -> int:   
	if x > 0:
		return x + 1   


	return 0   
CL
"$BIN" "$OUT/messy.cl" -o "$OUT/clean.cl"
"$BIN" "$OUT/clean.cl" --check

echo "=== 9. Diff & Stats ==="
"$BIN" diff "$ROOT/examples/sample.json" "$OUT/pretty_sorted.json" --quiet
if "$BIN" diff "$ROOT/examples/sample.json" "$OUT/from_cld.json" > "$OUT/diff.txt"; then
  echo "Expected diff to exit 1 on different docs"; exit 1
fi
grep -q "^-" "$OUT/diff.txt"
"$BIN" stats "$ROOT/examples/sample.json" --json | python3 -c "import sys,json; s=json.load(sys.stdin); assert s['total_nodes']>=18 and s['max_depth']==4"

echo "=== 10. CL-IL Parity & Interactive Wizard ==="
"$CLIL" "$ROOT/examples/sample.json" --sort-keys -o "$OUT/clil_sorted.json"
cmp -s "$OUT/pretty_sorted.json" "$OUT/clil_sorted.json"
printf "%s\nformat\njson\ny\n\n" "$ROOT/examples/sample.cld" | "$BIN" | grep -q '"cluster-fmt"'

echo ""
echo "ALL CLUSTER-FMT v2.0.0 TESTS PASSED!"
