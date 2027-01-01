#!/bin/sh
# Runs the marketplaces' end-to-end tests against the stack prepare.sh started.
# Arguments go to Playwright, for example:
#
#   e2e/marketplaces/run.sh tests/marketplace-connection.spec.mjs -g "The key ends"
#
# E2E_OUTPUT is where results go (build/marketplaces), the same as for prepare.sh.
set -eu

root=$(cd "$(dirname "$0")/../.." && pwd)
project=${MARKETPLACES_PROJECT:-inclamo-marketplaces}
output=${E2E_OUTPUT:-"$root/build/marketplaces"}
# Compose reads the whole file, the image of the helpdesk included, which is
# not started here.
export HELPDESK_IMAGE="${HELPDESK_IMAGE:-not-started-here}"
mkdir -p "$output"
MARKETPLACES_OUTPUT=$(cd "$output" && pwd)
export MARKETPLACES_OUTPUT
compose() { docker compose -p "$project" -f "$root/e2e/marketplaces/compose.yaml" --profile tests "$@"; }

# The ids of the accounts, as the seed printed them.
[ -f "$output/seed.log" ] || { echo "marketplaces: run prepare.sh first, with the same E2E_OUTPUT" >&2; exit 1; }
value_of() { tr -d '\r' < "$output/seed.log" | sed -n "s/^$1=//p" | tail -1; }
account=$(value_of E2E_ACCOUNT_ID)
second=$(value_of E2E_SECOND_ACCOUNT_ID)
[ -n "$account" ] && [ -n "$second" ] || { echo "marketplaces: $output/seed.log names no accounts" >&2; exit 1; }

compose build --quiet browser
status=0
compose run --rm -T -e E2E_ACCOUNT_ID="$account" -e E2E_SECOND_ACCOUNT_ID="$second" browser \
  npx playwright test --config playwright.marketplaces.config.mjs "$@" < /dev/null || status=$?
# What the helpdesk and the stand-ins were doing meanwhile.
compose logs --no-color helpdesk sidekiq helpdesk-unlisted stand-in-marketplaces stand-in-agent > "$output/stack.log" 2>&1 || true
exit "$status"
