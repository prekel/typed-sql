#!/usr/bin/env bash

set -euo pipefail

if [[ $# -ne 1 ]]; then
  printf 'Usage: %s OCAML_VERSION\n' "$0" >&2
  exit 64
fi

cd "$(git rev-parse --show-toplevel)"
compiler="$1"
work_dir="$(mktemp -d "${TMPDIR:-/tmp}/typed-sql-production-install.XXXXXX")"
switches=()

cleanup() {
  local status=$?
  local switch
  for switch in "${switches[@]}"; do
    if [[ -d "$switch/_opam" ]]; then
      opam switch remove --yes "$switch" || status=1
    fi
  done
  rm -r -- "$work_dir" || status=1
  exit "$status"
}
trap cleanup EXIT

source_dir="$work_dir/source"
mkdir -p "$source_dir"
git ls-files --cached --others --exclude-standard -z \
  | while IFS= read -r -d '' source_path; do
      if [[ -e "$source_path" || -L "$source_path" ]]; then
        printf '%s\0' "$source_path"
      fi
    done \
  | tar --create --null --files-from - \
  | tar --extract --directory "$source_dir"

cd "$source_dir"
unset OCAMLPATH OPAMBUILDTEST OPAMBUILDDOC
export OPAMWITHTEST=false OPAMWITHDOC=false OPAMWITHDEVSETUP=false

check_install() {
  local group="$1"
  local switch="$work_dir/$group"
  local installed unexpected
  shift

  printf 'Checking installation without test dependencies (%s): %s\n' "$group" "$*"
  switches+=("$switch")
  opam switch create "$switch" "ocaml-base-compiler.$compiler" --no-switch --yes
  opam install --switch "$switch" --yes --deps-only "$@"

  installed="$(opam list --switch "$switch" --installed --short)"
  if unexpected="$(grep -Ex 'ppx_expect|ppx_fields_conv|qcheck|mdx|ocamlformat|caqti-driver-sqlite3' <<< "$installed")"; then
    printf 'Test dependencies unexpectedly installed for %s:\n%s\n' "$group" "$unexpected" >&2
    return 1
  fi

  opam install --switch "$switch" --yes "$@"
  printf 'Installation without test dependencies passed (%s)\n' "$group"
}

# Keep Caqti out of the GraphQL and schema/PPX builds.
check_install graphql ./typed-sql.opam ./typed-sql-graphql.opam
check_install ppx ./typed-sql.opam ./typed-sql-schema.opam \
  ./typed-sql-ppx.opam ./typed-sql-pgocaml-ppx.opam
check_install adapters ./typed-sql.opam ./typed-sql-schema.opam \
  ./typed-sql-caqti-lwt.opam ./typed-sql-schema-caqti-lwt.opam \
  ./typed-sql-pgocaml-lwt.opam ./typed-sql-schema-pgocaml-lwt.opam
