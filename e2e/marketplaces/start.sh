# For prepare.sh and run.sh, which say what `compose` is.

# Starts these services of the helpdesk, or starts them again where what they are
# told has changed. Returns when each answers and the worker reads shops.
start_helpdesk() {
  compose up -d "$@"
  # Shops are read by a job of the worker's schedule. The time it was last queued
  # is forgotten first, so that only a worker that runs now can write it again.
  schedule=cron_job:default:inclamo_marketplace_dispatch_job
  cache HDEL "$schedule" last_enqueue_time > /dev/null

  for service in "$@"; do
    [ "$service" != sidekiq ] || continue
    compose exec -T "$service" ruby -rnet/http -e '90.times { begin; exit 0 if Net::HTTP.get_response(URI("http://127.0.0.1:3000/api")).code == "200"; rescue StandardError; end; sleep 2 }; exit 1' < /dev/null ||
      { echo "marketplaces: $service did not come up; its log follows" >&2; compose logs --tail 80 "$service" >&2; exit 1; }
  done
  tries=0
  until [ "$(cache HEXISTS "$schedule" last_enqueue_time)" = 1 ]; do
    tries=$((tries + 1))
    [ "$tries" -le 60 ] || { echo "marketplaces: sidekiq reads no shops; its log follows" >&2; compose logs --tail 80 sidekiq >&2; exit 1; }
    sleep 2
  done
}

cache() { compose exec -T redis redis-cli "$@" < /dev/null | tr -d '\r'; }
