#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "$0")/.."

cargo fmt --all --check
cargo fmt --manifest-path src-tauri/Cargo.toml --all --check
cargo clippy --offline --locked --all-targets -- -D warnings
cargo test --offline --locked -- --show-output
node scripts/stage-web.mjs
cargo test --offline --locked --manifest-path src-tauri/Cargo.toml --features tauri/custom-protocol
node --test web/tests/*.test.mjs

# Keep personal project names out of sources, fixtures and documentation.
pattern='whale[f]orge|鲸[鱼]|小河[马]'
if rg -n -i --hidden --glob '!**/target/**' --glob '!web/dist/**' --glob '!src-tauri/gen/**' -- "$pattern" .; then
  printf '%s\n' 'Personal project names found in Studio files.' >&2
  exit 1
else
  status=$?
  if [[ $status -ne 1 ]]; then exit "$status"; fi
fi
