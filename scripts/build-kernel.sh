#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="/opt/homebrew/bin:$PATH"
mkdir -p "$ROOT/dist"
cd "$ROOT"
go build -o dist/flashproxyd ./cmd/flashproxyd
go build -o dist/flashproxy-recovery ./cmd/flashproxy-recovery
echo "built dist/flashproxyd dist/flashproxy-recovery"
