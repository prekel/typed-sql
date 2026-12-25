#!/usr/bin/env bash
set -euo pipefail

mode="${1:-all}"
case "$mode" in
  all | mega-coverage) ;;
  *)
    printf 'usage: %s [all|mega-coverage]\n' "$0" >&2
    exit 2
    ;;
esac

pg_config_command="${TYPED_SQL_PG_CONFIG:-pg_config}"
pg_bindir="$("$pg_config_command" --bindir)"
workdir="$(mktemp -d /tmp/typed-sql-pg.XXXXXX)"
socket_dir="$workdir/socket"
data_dir="$workdir/data"
mkdir "$socket_dir"

cleanup() {
  "$pg_bindir/pg_ctl" -D "$data_dir" -m immediate stop >/dev/null 2>&1 || true
  rm -rf "$workdir"
}
trap cleanup EXIT

"$pg_bindir/initdb" -D "$data_dir" --encoding=UTF8 --locale=C \
  --auth-local=trust --no-instructions --no-sync >/dev/null
"$pg_bindir/pg_ctl" -D "$data_dir" \
  -o "-c listen_addresses='' -k $socket_dir -p 5432" \
  -l "$workdir/server.log" -w start >/dev/null

export PGHOST="$socket_dir"
export PGPORT=5432
export PGUSER="$(id -un)"
export PGDATABASE=typed_sql_test
"$pg_bindir/createdb" "$PGDATABASE"

server_version="$("$pg_bindir/psql" -Atqc 'SHOW server_version_num')"
if [[ "$server_version" -lt 150000 || "$server_version" -ge 190000 ]]; then
  echo "PostgreSQL 15-18 required, got $server_version" >&2
  exit 1
fi
echo "Testing against PostgreSQL $("$pg_bindir/psql" -Atqc 'SHOW server_version')"

if [[ "$mode" == mega-coverage ]]; then
  if [[ "$server_version" -lt 170000 ]]; then
    echo "Mega coverage requires PostgreSQL 17-18, got $server_version" >&2
    exit 1
  fi
  # Run the instrumented executable built by coverage.sh without rebuilding it.
  build_dir="${DUNE_BUILD_DIR:-_build}"
  "$build_dir/default/caqti-lwt/test/mega_coverage_server_test.exe"
  exit 0
fi

"$pg_bindir/createdb" typed_sql_schema_fixture_test
PGDATABASE=typed_sql_schema_fixture_test \
  "$pg_bindir/psql" -X -v ON_ERROR_STOP=1 -f test/schema/schema_fixture.sql >/dev/null
PGDATABASE=typed_sql_schema_fixture_test \
  dune exec --root . caqti-lwt/schema/typed_sql_schema_dump.exe \
  > "$workdir/live_schema_fixture.json"
diff -u test/schema/schema_fixture.json "$workdir/live_schema_fixture.json"
PGDATABASE=typed_sql_schema_fixture_test \
  dune exec --root . schema-pgocaml-lwt/typed_sql_pgocaml_schema_dump.exe \
  > "$workdir/live_pgocaml_schema_fixture.json"
diff -u "$workdir/live_schema_fixture.json" "$workdir/live_pgocaml_schema_fixture.json"
PGDATABASE=typed_sql_schema_fixture_test \
  dune exec --root . schema-pgocaml-lwt/typed_sql_pgocaml_schema_dump.exe -- \
  postgresql:///typed_sql_schema_fixture_test \
  > "$workdir/live_pgocaml_uri_schema_fixture.json"
diff -u "$workdir/live_schema_fixture.json" "$workdir/live_pgocaml_uri_schema_fixture.json"
PGHOST=/nonexistent/typed-sql-uri-host-override PGDATABASE=typed_sql_schema_fixture_test \
  dune exec --root . schema-pgocaml-lwt/typed_sql_pgocaml_schema_dump.exe -- \
  "postgresql:///typed_sql_schema_fixture_test?host=$socket_dir" \
  > "$workdir/live_pgocaml_socket_uri_schema_fixture.json"
diff -u "$workdir/live_schema_fixture.json" "$workdir/live_pgocaml_socket_uri_schema_fixture.json"
if PGDATABASE=typed_sql_schema_fixture_test \
  dune exec --root . schema-pgocaml-lwt/typed_sql_pgocaml_schema_dump.exe -- \
  'postgresql:///?sslmode=require' > "$workdir/unsupported_uri.json" 2> "$workdir/unsupported_uri.stderr"; then
  echo 'PGOCaml dump accepted an unsupported URI parameter' >&2
  exit 1
fi
test ! -s "$workdir/unsupported_uri.json"
grep -Fq 'unsupported URI parameter: sslmode' "$workdir/unsupported_uri.stderr"

PGDATABASE=typed_sql_schema_fixture_test \
  "$pg_bindir/psql" -X -v ON_ERROR_STOP=1 <<'SQL' >/dev/null
CREATE SCHEMA archive;
CREATE TABLE public.filter_parent (id bigint PRIMARY KEY);
CREATE TABLE public.filter_child (
  parent_id bigint REFERENCES public.filter_parent (id)
);
CREATE TABLE archive.filter_parent (id bigint PRIMARY KEY);
SQL
PGDATABASE=typed_sql_schema_fixture_test \
  dune exec --root . caqti-lwt/schema/typed_sql_schema_dump.exe -- \
  --exclude-table public.advanced \
  --exclude-table 'public."USER PROFILE"' \
  --exclude-table public.filter_parent \
  > "$workdir/filtered_schema_fixture.json"
PGDATABASE=typed_sql_schema_fixture_test \
  dune exec --root . schema-pgocaml-lwt/typed_sql_pgocaml_schema_dump.exe -- \
  --exclude-table public.advanced \
  --exclude-table 'public."USER PROFILE"' \
  --exclude-table public.filter_parent \
  > "$workdir/filtered_pgocaml_schema_fixture.json"
diff -u "$workdir/filtered_schema_fixture.json" "$workdir/filtered_pgocaml_schema_fixture.json"
if grep -Fq '"name": "advanced"' "$workdir/filtered_schema_fixture.json"; then
  echo 'dump included an excluded table' >&2
  exit 1
fi
if grep -Fq '"name": "USER PROFILE"' "$workdir/filtered_schema_fixture.json"; then
  echo 'dump included the quoted excluded table' >&2
  exit 1
fi
grep -A1 -F '"schema": "archive"' "$workdir/filtered_schema_fixture.json" \
  | grep -Fq '"name": "filter_parent"'
grep -Fq '"name": "filter_child"' "$workdir/filtered_schema_fixture.json"
grep -Fq '"referenced_table": "filter_parent"' "$workdir/filtered_schema_fixture.json"
if PGDATABASE=typed_sql_schema_fixture_test \
  dune exec --root . caqti-lwt/schema/typed_sql_schema_dump.exe -- \
  --exclude-table public.missing > "$workdir/missing_table.json" 2> "$workdir/missing_table.stderr"; then
  echo 'missing table exclusion unexpectedly succeeded' >&2
  exit 1
fi
test ! -s "$workdir/missing_table.json"
grep -Fq 'excluded table not found: public.missing' "$workdir/missing_table.stderr"
if PGDATABASE=typed_sql_schema_fixture_test \
  dune exec --root . schema-pgocaml-lwt/typed_sql_pgocaml_schema_dump.exe -- \
  --exclude-table public.missing > "$workdir/missing_pgocaml_table.json" 2> "$workdir/missing_pgocaml_table.stderr"; then
  echo 'PGOCaml dump accepted a missing table exclusion' >&2
  exit 1
fi
test ! -s "$workdir/missing_pgocaml_table.json"
grep -Fq 'excluded table not found: public.missing' "$workdir/missing_pgocaml_table.stderr"

for dumper in caqti-lwt/schema/typed_sql_schema_dump.exe schema-pgocaml-lwt/typed_sql_pgocaml_schema_dump.exe; do
  dump_name="$(basename "$dumper" .exe)"
  PGDATABASE=typed_sql_schema_fixture_test \
    dune exec --root . "$dumper" -- \
    --include-table public.filter_child \
    --include-table archive.filter_parent \
    --include-table 'public."USER PROFILE"' \
    --include-table public.filter_child \
    --include-table public.filter_parent \
    --exclude-table public.filter_parent \
    --exclude-table public.advanced \
    > "$workdir/$dump_name.selected.json"
  python3 - "$workdir/$dump_name.selected.json" <<'PY'
import json
import sys

with open(sys.argv[1]) as source:
    tables = json.load(source)["tables"]
assert [(table["schema"], table["name"]) for table in tables] == [
    ("archive", "filter_parent"),
    ("public", "USER PROFILE"),
    ("public", "filter_child"),
]
child = tables[2]
assert child["foreign_keys"][0]["referenced_table"] == "filter_parent"
assert child["foreign_keys"][0]["referenced_schema"] == "public"
PY
  if PGDATABASE=typed_sql_schema_fixture_test \
    dune exec --root . "$dumper" -- \
    --include-table public.missing > "$workdir/$dump_name.missing.json" 2> "$workdir/$dump_name.missing.stderr"; then
    echo 'dump accepted a missing table inclusion' >&2
    exit 1
  fi
  test ! -s "$workdir/$dump_name.missing.json"
  grep -Fq 'included table not found: public.missing' "$workdir/$dump_name.missing.stderr"
done
diff -u "$workdir/typed_sql_schema_dump.selected.json" "$workdir/typed_sql_pgocaml_schema_dump.selected.json"

PGDATABASE=typed_sql_schema_fixture_test \
  dune exec --root . caqti-lwt/schema/test/postgresql_schema_test.exe
PGDATABASE=typed_sql_schema_fixture_test \
  dune exec --root . schema-pgocaml-lwt/test/postgresql_schema_test.exe
PGDATABASE=typed_sql_schema_fixture_test \
  "$pg_bindir/psql" -X -v ON_ERROR_STOP=1 <<'SQL' >/dev/null
CREATE SCHEMA "a.b";
CREATE TABLE "a.b"."Mixed.*""_%" (id int);
CREATE TABLE "a.b"."other" (id int);
CREATE TABLE public.filter_required (id int);
SQL

check_dump_error() {
  local expected_status="$1" expected="$2" status=0
  shift 2
  PGDATABASE=typed_sql_schema_fixture_test dune exec --root . "$dumper" -- \
    --output "$snapshot" "$@" > "$workdir/output" 2> "$workdir/error" || status=$?
  test "$status" -eq "$expected_status"
  test ! -s "$workdir/output"
  grep -Fq "$expected" "$workdir/error"
  cmp "$snapshot" "$snapshot.saved"
}

dumpers=(caqti-lwt/schema/typed_sql_schema_dump.exe schema-pgocaml-lwt/typed_sql_pgocaml_schema_dump.exe)
for dumper in "${dumpers[@]}"; do
  snapshot="$workdir/$(basename "$dumper").json"
  PGDATABASE=typed_sql_schema_fixture_test dune exec --root . "$dumper" -- \
    --strict --include-schema archive --include-table-pattern 'public.filter_*' \
    --include-table-pattern 'public.f*parent' --include-table public.filter_required \
    --include-table-pattern '"a.b"."Mixed.\*""_%"' --exclude-table public.advanced \
    --output "$snapshot"
  python3 - "$snapshot" <<'PY'
import json, sys
tables = json.load(open(sys.argv[1]))["tables"]
assert [(t["schema"], t["name"]) for t in tables] == [
    ("a.b", 'Mixed.*"_%'),
    ("archive", "filter_parent"),
    ("public", "filter_child"),
    ("public", "filter_parent"),
    ("public", "filter_required"),
]
PY
  cp "$snapshot" "$snapshot.saved"
  check_dump_error 1 'table pattern matched no tables: public.No*' \
    --strict --include-schema archive --include-table-pattern 'public.No*'
  check_dump_error 1 'schema matched no tables: absent' --include-schema absent --strict
  check_dump_error 2 'Usage:' --include-table-pattern 'public.broken\'
  PGDATABASE=typed_sql_schema_fixture_test dune exec --root . "$dumper" -- \
    --include-table-pattern 'public.NONE*' > "$workdir/empty.json"
  python3 -c 'import json,sys; assert json.load(sys.stdin)["tables"] == []' < "$workdir/empty.json"
done
diff -u "$workdir/typed_sql_schema_dump.exe.json" "$workdir/typed_sql_pgocaml_schema_dump.exe.json"

PGDATABASE=typed_sql_schema_fixture_test \
  "$pg_bindir/psql" -X -v ON_ERROR_STOP=1 -c 'DROP TABLE public.filter_required' >/dev/null
for dumper in "${dumpers[@]}"; do
  snapshot="$workdir/$(basename "$dumper").json"
  check_dump_error 1 'included table not found: public.filter_required' \
    --strict --include-table-pattern 'public.filter_*' --include-table public.filter_required
done

dune exec --root . caqti-lwt/test/postgresql_test.exe
TYPED_SQL_PG_EXPECT=1 dune build --root . @runtest-typed_sql_postgresql_expect_tests
dune exec --root . caqti-lwt/test/insert_select_test.exe -- --postgres
dune exec --root . pgocaml-lwt/test/postgresql_test.exe
dune build --root . ppx/bin/typed_sql_pgocaml_queries.exe
"$pg_bindir/createdb" typed_sql_ppx_metadata
build_dir="${DUNE_BUILD_DIR:-_build}"
PGDATABASE=typed_sql_ppx_metadata bash ppx/test/check_fixtures.sh \
  "$build_dir/default/ppx/bin/typed_sql_pgocaml_queries.exe"
"$pg_bindir/createdb" typed_sql_ppx_test
PGDATABASE=typed_sql_ppx_test dune exec --root . ppx/test/postgresql_test.exe
PGDATABASE=typed_sql_ppx_test dune exec --root . ppx/test/dml_postgresql_test.exe
PGDATABASE=typed_sql_ppx_test dune exec --root . ppx/test/extended_postgresql_test.exe
PGDATABASE=typed_sql_ppx_test dune exec --root . ppx/test/join_postgresql_test.exe
PGDATABASE=typed_sql_ppx_test dune exec --root . ppx/test/rich_postgresql_test.exe
PGDATABASE=typed_sql_ppx_test dune exec --root . ppx/test/literal_postgresql_test.exe
PGDATABASE=typed_sql_ppx_test dune exec --root . ppx/test/compatibility_postgresql_test.exe
PGDATABASE=typed_sql_ppx_test dune exec --root . ppx/test/srf_postgresql_test.exe
PGDATABASE=typed_sql_ppx_test dune exec --root . ppx/test/srf_select_postgresql_test.exe
PGDATABASE=typed_sql_ppx_test dune exec --root . ppx/test/runtime_contract_postgresql_test.exe
PGDATABASE=typed_sql_ppx_test dune exec --root . ppx/test/mixed_transaction_postgresql_test.exe

dune build --root . ppx/bin/typed_sql_pgocaml_queries.exe ppx/test/cache_driver.exe \
  ppx/test/query_cache/embedded_driver.exe ppx/test/query_cache/main.exe \
  ppx/test/query_cache/mixed_transaction_postgresql_test.exe \
  ppx/test/preprocess/driver.exe ppx/test/preprocess/embedded_driver.exe \
  ppx/test/preprocess/postgresql_test.exe \
  ppx/test/inet/driver.exe ppx/test/inet/main.exe \
  ppx/test/custom_types/main.exe \
  ppx/runtime/typed_sql_pgocaml_runtime.cma
build_dir="${DUNE_BUILD_DIR:-_build}"
PGDATABASE=typed_sql_ppx_test bash ppx/test/query_cache_postgresql_test.sh \
  "$build_dir/default/ppx/bin/typed_sql_pgocaml_queries.exe" \
  "$build_dir/default/ppx/test/cache_driver.exe" \
  "$build_dir/default/ppx/test/query_cache/embedded_driver.exe" \
  "$build_dir/default/ppx/test/query_cache/main.exe" "$build_dir" \
  "$build_dir/default/ppx/test/query_cache/mixed_transaction_postgresql_test.exe"
PGDATABASE=typed_sql_ppx_test bash ppx/test/preprocess/postgresql_test.sh \
  "$build_dir/default/ppx/bin/typed_sql_pgocaml_queries.exe" \
  "$build_dir/default/ppx/test/preprocess/driver.exe" \
  "$build_dir/default/ppx/test/preprocess/embedded_driver.exe" \
  "$build_dir/default/ppx/test/preprocess/postgresql_test.exe"
PGDATABASE=typed_sql_ppx_test bash ppx/test/inet/postgresql_test.sh \
  "$build_dir/default/ppx/bin/typed_sql_pgocaml_queries.exe" \
  "$build_dir/default/ppx/test/inet/driver.exe" \
  "$build_dir/default/ppx/test/inet/main.exe"
PGDATABASE=typed_sql_ppx_test bash ppx/test/custom_types/postgresql_test.sh \
  "$build_dir/default/ppx/bin/typed_sql_pgocaml_queries.exe" \
  "$build_dir/default/ppx/test/custom_types/main.exe"
PGDATABASE=typed_sql_ppx_test dune exec --root . caqti-lwt/schema/typed_sql_schema_dump.exe > "$workdir/ppx_caqti_schema.json"
PGDATABASE=typed_sql_ppx_test dune exec --root . schema-pgocaml-lwt/typed_sql_pgocaml_schema_dump.exe > "$workdir/ppx_pgocaml_schema.json"
diff -u "$workdir/ppx_caqti_schema.json" "$workdir/ppx_pgocaml_schema.json"
# The shared grouping fixture exercises immediate and deferrable primary keys.
grep -Fq '"postgresql_primary_key_deferrable": false' "$workdir/ppx_caqti_schema.json"
grep -Fq '"postgresql_primary_key_deferrable": true' "$workdir/ppx_caqti_schema.json"
# The typmod fixture has varchar(10), numeric(8,2), and interval DAY TO SECOND(3).
grep -Fq '"postgresql_type_modifier": 14' "$workdir/ppx_caqti_schema.json"
grep -Fq '"postgresql_type_modifier": 524294' "$workdir/ppx_caqti_schema.json"
grep -Fq '"postgresql_type_modifier": 470286339' "$workdir/ppx_caqti_schema.json"
grep -Fq '"name": "int2"' "$workdir/ppx_caqti_schema.json"
grep -Fq '"name": "int4"' "$workdir/ppx_caqti_schema.json"
if [[ "$server_version" -ge 170000 ]]; then
  # The mega query includes MERGE inside WITH, which requires PostgreSQL 17+.
  dune exec --root . caqti-lwt/test/mega_coverage_server_test.exe
  dune exec --root . caqti-lwt/test/merge_test.exe
  dune exec --root . pgocaml-lwt/test/merge_test.exe
else
  echo "Skipping MERGE and mega-query integration tests: PostgreSQL 17+ required, got $server_version"
fi
if [[ "${TYPED_SQL_PREPARE_BENCH:-0}" == 1 ]]; then
  dune exec --root . pgocaml-lwt/test/prepare_bench.exe
fi

# Driver-independent cache quotations execute the same Statements through both adapters.
PGDATABASE=typed_sql_ppx_test "$pg_bindir/psql" -X -v ON_ERROR_STOP=1 \
  -f query-ppx/test/setup.sql >/dev/null
PGDATABASE=typed_sql_ppx_test dune exec --root . ppx/bin/typed_sql_pgocaml_queries.exe -- \
  prepare --output "$workdir/query-ppx.json" query-ppx/test/queries.ml
python3 - "$workdir/query-ppx.json" query-ppx/test/queries.json <<'PYCOMPARE'
import json, sys
actual, expected = (json.load(open(path)) for path in sys.argv[1:])
actual.pop("role")
expected.pop("role")
if actual != expected:
    raise SystemExit("typed-sql-ppx metadata differs from the fixture")
PYCOMPARE
PGDATABASE=typed_sql_ppx_test dune exec --root . query-ppx/test/postgresql_test.exe
