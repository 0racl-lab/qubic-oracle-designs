#!/bin/bash
# Add the proposed oracles (EvmCallRead 5, UtxoTxRead 6, ContentRead 7, EvmTxRead 8, HttpRead 9) to an
# aio-qubic-dev-kit checkout, and run ContentRead and HttpRead in its "oracle" profile.
#
#   devkit/install.sh /path/to/aio-qubic-dev-kit            apply
#   devkit/install.sh /path/to/aio-qubic-dev-kit --revert   undo everything this script did
#
# What it changes in the kit:
#   core-lite/       patches/qubic-core/*.patch (interfaces + registration; core's test file is skipped)
#   oracle-machine/  patches/oracle-machine/*.patch (the five services + OM node slots 5-9)
#   docker/oracle-machine/Dockerfile   the image the kit's compose file expects (missing from the kit)
#   docker-compose.oracles.yml         adds oracle-content and oracle-http, routes slots 7 and 9
#   .env                               COMPOSE_FILE so plain `docker compose` / scripts/up.sh use the override
# Tested against the kit at d3d900d (core-lite fbf25e3, oracle-machine d385397).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
KIT=${1:?usage: devkit/install.sh /path/to/aio-qubic-dev-kit [--revert]}
KIT=$(cd "$KIT" && pwd)
MODE=${2:-apply}
TESTED_CORE=fbf25e3
TESTED_OM=d385397
MARK="# added by qubic-oracle-designs/devkit"
OVERRIDE="COMPOSE_FILE=docker-compose.yml:docker-compose.oracles.yml"

[ -f "$KIT/docker-compose.yml" ] && [ -d "$KIT/core-lite" ] && [ -d "$KIT/oracle-machine" ] \
  || { echo "$KIT doesn't look like aio-qubic-dev-kit"; exit 1; }
[ -f "$KIT/core-lite/src/oracle_core/oracle_interfaces_def.h" ] \
  && [ -f "$KIT/oracle-machine/submodules/qubic_core/src/network_messages/header.h" ] \
  || { echo "Kit submodules missing: cd $KIT && git submodule update --init --recursive"; exit 1; }

patch_series() {  # patch_series <repo> <patch dir> <apply|revert> [git apply args...]
  local repo=$1 dir=$2 mode=$3; shift 3
  local patches=("$dir"/*.patch)
  if [ "$mode" = revert ]; then
    for ((i=${#patches[@]}-1; i>=0; i--)); do
      local p=${patches[$i]}
      if git -C "$repo" apply -R --check "$@" "$p" 2>/dev/null; then
        git -C "$repo" apply -R --whitespace=nowarn "$@" "$p"; echo "   reverted $(basename "$p")"
      fi
    done
    return
  fi
  # the whole series is in place if its last patch can be reversed
  if git -C "$repo" apply -R --check "$@" "${patches[-1]}" 2>/dev/null; then
    echo "   already applied (${#patches[@]} patches)"
    return
  fi
  for p in "${patches[@]}"; do
    git -C "$repo" apply --whitespace=nowarn "$@" "$p"; echo "   applied $(basename "$p")"
  done
}

pin() { git -C "$1" rev-parse --short=7 HEAD 2>/dev/null || echo "?"; }

if [ "$MODE" = --revert ]; then
  echo "== reverting in $KIT"
  patch_series "$KIT/oracle-machine" "$ROOT/patches/oracle-machine" revert
  patch_series "$KIT/core-lite" "$ROOT/patches/qubic-core" revert --exclude=test/oracle_engine.cpp
  if [ -f "$KIT/docker/oracle-machine/Dockerfile" ] && cmp -s "$KIT/docker/oracle-machine/Dockerfile" "$HERE/docker/oracle-machine/Dockerfile"; then
    rm "$KIT/docker/oracle-machine/Dockerfile"; rmdir "$KIT/docker/oracle-machine" 2>/dev/null || true
  fi
  rm -f "$KIT/docker-compose.oracles.yml"
  [ -f "$KIT/.env" ] && sed -i "\|^$MARK\$|d; \|^$OVERRIDE\$|d" "$KIT/.env"
  echo "done. Rebuild: ./scripts/up.sh --oracle"
  exit 0
fi

echo "== $KIT"
c=$(pin "$KIT/core-lite"); o=$(pin "$KIT/oracle-machine")
echo "   core-lite $c (tested $TESTED_CORE), oracle-machine $o (tested $TESTED_OM)"
[ "$c" = "$TESTED_CORE" ] && [ "$o" = "$TESTED_OM" ] || echo "   note: different pins from the tested ones; patches may still apply"

echo "== core-lite: interfaces 5-9"
patch_series "$KIT/core-lite" "$ROOT/patches/qubic-core" apply --exclude=test/oracle_engine.cpp
echo "== oracle-machine: services and OM node slots 5-9"
patch_series "$KIT/oracle-machine" "$ROOT/patches/oracle-machine" apply

echo "== compose"
if [ ! -f "$KIT/docker/oracle-machine/Dockerfile" ]; then
  mkdir -p "$KIT/docker/oracle-machine"
  cp "$HERE/docker/oracle-machine/Dockerfile" "$KIT/docker/oracle-machine/Dockerfile"
  echo "   added docker/oracle-machine/Dockerfile (the kit's oracle profile needs it)"
else
  echo "   docker/oracle-machine/Dockerfile already present: kept"
fi
cp "$HERE/docker-compose.oracles.yml" "$KIT/docker-compose.oracles.yml"
echo "   added docker-compose.oracles.yml (oracle-content, oracle-http)"
[ -f "$KIT/.env" ] || cp "$KIT/.env.example" "$KIT/.env"
if grep -q '^COMPOSE_FILE=' "$KIT/.env"; then
  grep -qx "$OVERRIDE" "$KIT/.env" || echo "   .env already sets COMPOSE_FILE: add docker-compose.oracles.yml to it yourself"
else
  printf '%s\n%s\n' "$MARK" "$OVERRIDE" >> "$KIT/.env"
  echo "   .env: $OVERRIDE"
fi

cat <<EOF

Done. Start the testnet with the oracle machine (core-lite is rebuilt with the new interfaces):
  cd $KIT && ./scripts/up.sh --oracle
Then send queries with qubic-cli built by check/cli.sh (see devkit/README.md), e.g.
  qubic-cli -nodeip 127.0.0.1 -seed <testnet seed> -queryoracle http "frankfurter,1,2024-01-02,rate,decimal:6,EUR,USD"
Undo: $0 $KIT --revert
EOF
