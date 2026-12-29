#!/bin/sh
# Starts the stack of the marketplaces' end-to-end tests (compose.yaml) and
# prepares it. Needs Docker and no credentials: the marketplaces and the AI
# agent are stand-ins, and there is no store.
#
#   HELPDESK_IMAGE=inclamo-helpdesk:0.1.0-cw4.19.1 e2e/marketplaces/prepare.sh
#   e2e/marketplaces/run.sh [playwright arguments]
#
# E2E_OUTPUT is where logs and results go (build/marketplaces). The stack stays
# up for further runs; to remove it:
#   HELPDESK_IMAGE=any docker compose -p inclamo-marketplaces -f e2e/marketplaces/compose.yaml down --volumes
set -eu

root=$(cd "$(dirname "$0")/../.." && pwd)
project=${MARKETPLACES_PROJECT:-inclamo-marketplaces}
output=${E2E_OUTPUT:-"$root/build/marketplaces"}
export HELPDESK_IMAGE="${HELPDESK_IMAGE:?Set HELPDESK_IMAGE to the image under test}"
mkdir -p "$output"
compose() { docker compose -p "$project" -f "$root/e2e/marketplaces/compose.yaml" "$@"; }
. "$root/e2e/marketplaces/start.sh"

# The tests prove that a marketplace needs no store: no container may know one.
config=$(compose --profile tests config)
if printf '%s\n' "$config" | grep -i shopify; then
  echo "marketplaces: a container is told of a store (above)" >&2
  exit 1
fi

# Runs a command in a new container of the helpdesk and keeps its output as a log.
prepared() {
  log="$output/$1.log"
  shift
  compose run --rm -T "$@" > "$log" 2>&1 || { tail -40 "$log" >&2; exit 1; }
}

echo "marketplaces: starting $HELPDESK_IMAGE as project $project"
compose up -d postgres redis
# Anew each time, so that they run the code of this checkout.
compose up -d --force-recreate stand-in-marketplaces stand-in-agent
prepared database helpdesk bundle exec rails db:chatwoot_prepare < /dev/null
prepared seed helpdesk bundle exec rails runner - < "$root/e2e/marketplaces/seed.rb"
compose up -d --force-recreate operator
start_helpdesk helpdesk sidekiq helpdesk-unlisted
echo "marketplaces: ready"
