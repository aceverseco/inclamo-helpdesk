#!/bin/sh
# Runs the marketplaces' end-to-end tests against the stack prepare.sh started.
# Arguments go to Playwright, for example:
#
#   e2e/marketplaces/run.sh tests/marketplace-connection.spec.mjs -g "The key ends"
#
# What is true only of an installation that does not read public questions and
# reviews comes last, with the helpdesk started again without that setting. The
# next run starts it with the setting again.
#
# E2E_OUTPUT is where results go (build/marketplaces), the same as for prepare.sh.
set -eu

root=$(cd "$(dirname "$0")/../.." && pwd)
project=${MARKETPLACES_PROJECT:-inclamo-marketplaces}
output=${E2E_OUTPUT:-"$root/build/marketplaces"}
mkdir -p "$output"
MARKETPLACES_OUTPUT=$(cd "$output" && pwd)
export MARKETPLACES_OUTPUT
compose() { docker compose -p "$project" -f "$root/e2e/marketplaces/compose.yaml" --profile tests "$@"; }
. "$root/e2e/marketplaces/start.sh"

# The ids of the accounts, as the seed printed them.
[ -f "$output/seed.log" ] || { echo "marketplaces: run prepare.sh first, with the same E2E_OUTPUT" >&2; exit 1; }
value_of() { tr -d '\r' < "$output/seed.log" | sed -n "s/^$1=//p" | tail -1; }
account=$(value_of E2E_ACCOUNT_ID)
second=$(value_of E2E_SECOND_ACCOUNT_ID)
[ -n "$account" ] && [ -n "$second" ] || { echo "marketplaces: $output/seed.log names no accounts" >&2; exit 1; }

# The image prepare.sh was given.
running=$(docker ps --quiet --filter "label=com.docker.compose.project=$project" --filter label=com.docker.compose.service=helpdesk)
[ -n "$running" ] || { echo "marketplaces: the helpdesk is not running; run prepare.sh first" >&2; exit 1; }
HELPDESK_IMAGE=$(docker inspect --format '{{.Config.Image}}' "$running")
export HELPDESK_IMAGE

compose build --quiet browser
# The tests for a helpdesk with public texts `on` or `off`, by the arguments.
tests() {
  public=$1
  shift
  [ "$public" = on ] && results=/out || results=/out/without-public-texts
  compose run --rm -T -e E2E_ACCOUNT_ID="$account" -e E2E_SECOND_ACCOUNT_ID="$second" -e E2E_PUBLIC_TEXTS="$public" -e E2E_OUTPUT="$results" browser \
    npx playwright test --config playwright.marketplaces.config.mjs "$@" < /dev/null
}

status=0
found=
for public in on off; do
  # Nothing is started again for arguments that choose none of these.
  tests "$public" --list "$@" > "$output/list.log" 2>&1 || continue
  found=yes
  [ "$public" = on ] && MARKETPLACES_PUBLIC=rozetka log=stack || MARKETPLACES_PUBLIC='' log=stack-without-public-texts
  export MARKETPLACES_PUBLIC
  start_helpdesk helpdesk sidekiq
  tests "$public" "$@" || status=$?
  # What the helpdesk and the stand-ins were doing meanwhile.
  compose logs --no-color helpdesk sidekiq helpdesk-unlisted operator stand-in-marketplaces stand-in-agent > "$output/$log.log" 2>&1 || true
done
[ -n "$found" ] || { cat "$output/list.log" >&2; exit 1; }
exit "$status"
