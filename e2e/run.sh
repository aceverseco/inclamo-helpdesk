#!/bin/sh
# Brings up a helpdesk of its own for the end-to-end tests, prepares it and
# runs the tests against it and the development store.
#
#   HELPDESK_IMAGE=inclamo-helpdesk:0.1.0-cw4.19.1 e2e/run.sh [playwright arguments]
#
# Needs Docker, and in the environment the credentials of the two test apps on
# the development store: SHOPIFY_BENCH_DOMAIN, _CLIENT_ID, _CLIENT_SECRET (the
# app the helpdesk connects with) and SHOPIFY_SEEDER_DOMAIN, _CLIENT_ID,
# _CLIENT_SECRET (the app that creates and removes the test data).
# E2E_OTHER_SHOP_DOMAIN names a store that exists and has neither app installed.
# The store may be empty: the tests create the products, customers and orders
# they need, and remove the customers and orders afterwards.
# Optional: SHOPIFY_LIMITED_DOMAIN, _CLIENT_ID, _CLIENT_SECRET, an app with no
# distribution method chosen; with it the limited-mode tests meet a real refusal.
# The AI agent's tests talk to a stand-in for the AI service that runs in the
# stack; E2E_AI_CODE and E2E_AI_REFUSED_CODE make them use codes the AI service
# issued instead (docs/ai-connector.md §8).
# The store app's tests talk to a stand-in app that signs with a secret made for
# this stack, and to a second helpdesk process that was given no such secret.
# The TikTok Shop channel's tests talk to a stand-in TikTok Shop that signs with
# an app secret made for this stack.
# The gallery of published posts, the comments page and the WhatsApp numbers ask a
# stand-in for Meta's Graph API, with a Facebook app whose secret is made for this
# stack.
# Signing in with Google talks to a stand-in for Google, on a third helpdesk
# process with a Google client, made for this stack, and with request limits on.
# A fourth has sign-up on the website open as well, with a stand-in for hCaptcha
# whose keys are made for this stack, and with a mail server that keeps every
# letter and sends none on.
# The operator's commands about website accounts are run for the tests by a small
# server in the helpdesk's image, which also takes the lines for the operator's
# chat (e2e/operator/server.mjs).
# E2E_PART=store runs only the files that take the development store, and
# E2E_PART=no-store the others, which need none of the credentials above
# (playwright.config.mjs). Without it every file runs.
# E2E_KEEP=1 leaves the stack running afterwards; E2E_OUTPUT is where reports go.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
project=${E2E_PROJECT:-inclamo-e2e}
output=${E2E_OUTPUT:-"$root/e2e/output"}
stack_env="$root/e2e/.stack.env"
: "${HELPDESK_IMAGE:?set HELPDESK_IMAGE to the image under test}"
if [ "${E2E_PART:-}" != no-store ]; then
  for name in E2E_OTHER_SHOP_DOMAIN SHOPIFY_BENCH_DOMAIN SHOPIFY_BENCH_CLIENT_ID SHOPIFY_BENCH_CLIENT_SECRET SHOPIFY_SEEDER_DOMAIN SHOPIFY_SEEDER_CLIENT_ID SHOPIFY_SEEDER_CLIENT_SECRET; do
    eval ": \"\${$name:?$name is not set}\""
  done
fi

random() { od -An -N"$1" -tx1 /dev/urandom | tr -d ' \n'; }

# Secrets of this stack only, made once and thrown away with it.
if [ ! -f "$stack_env" ]; then
  umask 077
  cat > "$stack_env" <<ENV
SECRET_KEY_BASE=$(random 64)
ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY=$(random 32)
ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY=$(random 32)
ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT=$(random 32)
FRONTEND_URL=http://rails:3000
POSTGRES_HOST=postgres
POSTGRES_USERNAME=postgres
POSTGRES_PASSWORD=$(random 16)
REDIS_PASSWORD=$(random 16)
REDIS_URL=redis://redis:6379
ENABLE_ACCOUNT_SIGNUP=false
HELPDESK_PORT=${E2E_PORT:-3190}
STAND_ADMIN_EMAIL=e2e-admin@example.test
STAND_ADMIN_PASSWORD=A$(random 14)!z
STAND_AGENT_EMAIL=e2e-agent@example.test
STAND_AGENT_PASSWORD=A$(random 14)!z
STAND_SECOND_ADMIN_EMAIL=e2e-second-admin@example.test
STAND_SECOND_ADMIN_PASSWORD=A$(random 14)!z
STAND_SUPER_ADMIN_EMAIL=e2e-super-admin@example.test
STAND_SUPER_ADMIN_PASSWORD=A$(random 14)!z
STAND_REGISTERED_PASSWORD=A$(random 14)!z
INCLAMO_APP_PROVISIONING_SECRET=$(random 32)
TIKTOK_SHOP_APP_SECRET=$(random 32)
FB_APP_SECRET=$(random 16)
E2E_GOOGLE_CLIENT_SECRET=$(random 16)
E2E_CAPTCHA_SECRET=$(random 16)
ENV
fi

export HELPDESK_IMAGE HELPDESK_ENV_FILE="$stack_env"
compose() {
  docker compose -p "$project" --profile unprovisioned --profile google --env-file "$stack_env" -f "$root/dev/docker-compose.yaml" -f "$root/dev/docker-compose.e2e.yaml" "$@"
}
finish() {
  status=$?
  [ "${E2E_KEEP:-0}" = 1 ] || compose down --volumes --remove-orphans >/dev/null 2>&1 || true
  [ "${E2E_KEEP:-0}" = 1 ] || rm -f "$stack_env"
  exit $status
}
trap finish EXIT INT TERM

echo "e2e: starting $HELPDESK_IMAGE as project $project"
compose up -d postgres redis shopify-proxy stand-in-agent stand-in-app stand-in-tiktok stand-in-meta stand-in-google stand-in-captcha mail >/dev/null
compose run --rm -T rails bundle exec rails db:chatwoot_prepare >/dev/null
# The users' passwords reach the container from the stack's env file.
printed=$(compose run --rm -T rails bundle exec rails runner - < "$root/e2e/setup.rb") || true
value_of() { printf '%s\n' "$printed" | tr -d '\r' | sed -n "s/^$1=//p" | tail -1; }
account=$(value_of E2E_ACCOUNT_ID)
# The one account whose comments the AI may answer (dev/docker-compose.e2e.yaml).
INCLAMO_META_COMMENT_AI_ACCOUNTS=$(value_of E2E_COMMENTS_ACCOUNT_ID)
[ -n "$account" ] && [ -n "$INCLAMO_META_COMMENT_AI_ACCOUNTS" ] || { echo "e2e: the helpdesk could not be prepared" >&2; exit 1; }
export INCLAMO_META_COMMENT_AI_ACCOUNTS
compose up -d rails sidekiq rails-unprovisioned rails-google rails-sign-up operator >/dev/null

# Until the service answers, three minutes long.
wait_for() {
  for attempt in $(seq 1 60); do
    if compose exec -T "$1" ruby -rnet/http -e 'exit(Net::HTTP.get_response(URI("http://127.0.0.1:3000/api")).code == "200" ? 0 : 1)' >/dev/null 2>&1; then return 0; fi
    sleep 3
  done
  echo "e2e: $2 did not come up" >&2
  compose logs --tail 40 "$1" >&2
  exit 1
}
echo "e2e: waiting for the helpdesk"
wait_for rails 'the helpdesk'
wait_for rails-unprovisioned 'the helpdesk without provisioning'
wait_for rails-google 'the helpdesk with a Google client'
wait_for rails-sign-up 'the helpdesk with sign-up on the website'

mkdir -p "$output"
playwright=$(sed -n 's/.*"@playwright\/test": "\([0-9.]*\)".*/\1/p' "$root/e2e/package.json")
echo "e2e: running the tests (account $account, Playwright $playwright)"
docker run --rm --ipc=host --network "${project}_default" \
  --env-file "$stack_env" \
  -e SHOPIFY_BENCH_DOMAIN -e SHOPIFY_BENCH_CLIENT_ID -e SHOPIFY_BENCH_CLIENT_SECRET \
  -e SHOPIFY_SEEDER_DOMAIN -e SHOPIFY_SEEDER_CLIENT_ID -e SHOPIFY_SEEDER_CLIENT_SECRET \
  -e SHOPIFY_LIMITED_DOMAIN -e SHOPIFY_LIMITED_CLIENT_ID -e SHOPIFY_LIMITED_CLIENT_SECRET \
  -e HELPDESK_URL=http://rails:3000 -e E2E_PROXY_URL=http://shopify-proxy:8080 -e E2E_AGENT_URL=http://stand-in-agent:8090 -e E2E_APP_URL=http://stand-in-app:8091 -e E2E_UNPROVISIONED_URL=http://rails-unprovisioned:3000 -e E2E_TIKTOK_URL=http://stand-in-tiktok:8092 -e E2E_META_URL=http://stand-in-meta:8093 -e E2E_OPERATOR_URL=http://operator:8094 -e E2E_GOOGLE_URL=http://stand-in-google:8094 -e E2E_GOOGLE_HELPDESK_URL=http://rails-google:3000 -e E2E_CAPTCHA_URL=http://stand-in-captcha:8095 -e E2E_SIGN_UP_URL=http://rails-sign-up:3000 -e E2E_MAIL_URL=http://mail:8025 -e E2E_ACCOUNT_ID="$account" \
  -e E2E_AI_CODE -e E2E_AI_REFUSED_CODE -e E2E_PART \
  -e E2E_OUTPUT=/out -e E2E_RUN="${E2E_RUN:-r$(date +%m%d%H%M%S)}" -e E2E_OTHER_SHOP_DOMAIN -e CI="${CI:-}" \
  -v "$root":/repo:ro -v "$output":/out -w /work \
  "mcr.microsoft.com/playwright:v$playwright-noble" sh -c '
    set -e
    mkdir -p /work/custom/graphql /work/docs/behavior && cp -r /repo/e2e /repo/scripts /work/ && cp -r /repo/custom/graphql/shopify /work/custom/graphql/ && cp -r /repo/docs/behavior/. /work/docs/behavior/
    words=shims/app/javascript/dashboard/inclamo/locale
    mkdir -p "/work/$words" && cp -r "/repo/$words/." "/work/$words/"
    node /work/scripts/check-e2e-coverage.mjs
    cd /work/e2e && rm -rf node_modules && npm install --no-audit --no-fund >/dev/null 2>&1
    npx playwright test "$@"' sh "$@"
