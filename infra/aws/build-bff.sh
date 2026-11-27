#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

if [[ ! -x node_modules/.bin/esbuild ]]; then
  echo "Run npm ci at the project root first (esbuild is a build dependency)." >&2
  exit 1
fi
command -v zip >/dev/null 2>&1 || { echo "zip is required to package the Lambda BFF." >&2; exit 1; }
command -v npm >/dev/null 2>&1 || { echo "npm is required to package the Lambda SDK dependency." >&2; exit 1; }

OUT="infra/aws/lambda/dist"
mkdir -p "$OUT"
node_modules/.bin/esbuild infra/aws/lambda/handler.mjs \
  --bundle --packages=external --platform=node --target=node22 --format=esm \
  --outfile="$OUT/bff.mjs"
sdk_version="$(node -p "require('./node_modules/@aws-sdk/client-bedrock-agentcore/package.json').version")"
cat > "$OUT/package.json" <<JSON
{"private":true,"type":"module","dependencies":{"@aws-sdk/client-bedrock-agentcore":"${sdk_version}"}}
JSON
npm install --omit=dev --ignore-scripts --prefix "$OUT" >/dev/null
rm -f "$OUT/bff.zip"
(cd "$OUT" && zip -q -r bff.zip bff.mjs package.json package-lock.json node_modules)
echo "Built $OUT/bff.zip"
