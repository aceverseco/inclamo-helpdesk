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
# Shops are read by a job of the worker's schedule. The time it was last queued
# is forgotten first, so that only a worker that runs now can write it again.
schedule=cron_job:default:inclamo_marketplace_dispatch_job
cache() { compose exec -T redis redis-cli "$@" < /dev/null | tr -d '\r'; }
cache HDEL "$schedule" last_enqueue_time > /dev/null
compose up -d helpdesk sidekiq helpdesk-unlisted

for service in helpdesk helpdesk-unlisted; do
  compose exec -T "$service" ruby -rnet/http -e '90.times { begin; exit 0 if Net::HTTP.get_response(URI("http://127.0.0.1:3000/api")).code == "200"; rescue StandardError; end; sleep 2 }; exit 1' < /dev/null ||
    { echo "marketplaces: $service did not come up; its log follows" >&2; compose logs --tail 80 "$service" >&2; exit 1; }
done
tries=0
until [ "$(cache HEXISTS "$schedule" last_enqueue_time)" = 1 ]; do
  tries=$((tries + 1))
  [ "$tries" -le 60 ] || { echo "marketplaces: sidekiq reads no shops; its log follows" >&2; compose logs --tail 80 sidekiq >&2; exit 1; }
  sleep 2
done
echo "marketplaces: ready"
