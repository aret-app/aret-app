#!/bin/sh
# Updates the API client from the backend's OpenAPI contract (ADR-0022):
#   tool/update_api.sh                 copy ../aret-backend/openapi/aret.json (a local checkout)
#   tool/update_api.sh main            download it from aret-backend's main branch
# then regenerates lib/api/generated. Never edit the generated files by hand.
set -eu
cd "$(dirname "$0")/.."
if [ "${1:-}" = "" ]; then
  cp ../aret-backend/openapi/aret.json api/aret.json
else
  curl -fsSL "https://raw.githubusercontent.com/aret-app/aret-backend/$1/openapi/aret.json" -o api/aret.json
fi
dart run swagger_parser
echo "API client updated from $(grep -o '"version": *"[^"]*"' api/aret.json | head -1)"
