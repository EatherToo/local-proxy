#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="/opt/homebrew/bin:$PATH"
mkdir -p "$ROOT/dist"
cd "$ROOT"
go build -o dist/localproxyd ./cmd/localproxyd
go build -o dist/localproxy-recovery ./cmd/localproxy-recovery
echo "built dist/localproxyd dist/localproxy-recovery"
