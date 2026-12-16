#!/bin/sh
# Run both versions of the actual Edge handler against synthetic canned responses.
set -eu
cd "$(git rev-parse --show-toplevel)"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT HUP INT TERM
git archive af6600f0e44a0ac27d9ab3816c1ab10dc5dbb912 supabase/functions/order-summary |
  tar -x -C "$scratch"
deno run --config supabase/functions/order-summary/deno.json --allow-read \
  tool/order_ocr/compare_context.ts "$scratch/supabase/functions/order-summary/handler.ts"
