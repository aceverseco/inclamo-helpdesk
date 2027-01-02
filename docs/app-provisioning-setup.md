# Turning on app provisioning

For the operator of an installation. A hosted helpdesk can give a Shopify
store its account when the operator's store app asks for one: the app sends a
signed request, the helpdesk creates the account and its first administrator,
suspends it when the app is removed from the store and restores it when the
app returns. What the app sends and what it is answered is the contract in
`docs/app-provisioning.md`; what the helpdesk promises is the behavior contract
[app-provisioned-account](behavior/app-provisioned-account/spec.md). This page
is the installation's side: the secret, its rotation, the limits, the record,
the task for accounts made by hand and the one for
[an account of a website](#an-account-for-a-website) without a store, and the
[sign-up page](#sign-up-on-the-website), which is closed until you open it.

An installation that does not set the secret has none of this. Its
addresses under `/inclamo/provisioning/` answer `404` like any unknown address,
and nothing else on this page applies to it. A self-hosted installation needs
no setting to stay that way.

The same secret, limits and record serve the storefront chat: an account
created this way gets a website inbox for the store's chat, and the app asks
for the two public values its widget needs on two more addresses
(`.../stores/{shop_domain}/storefront-chat`; contract in
`docs/app-storefront-chat.md`, behavior contract
[app-storefront-chat](behavior/app-storefront-chat/spec.md)). It has no
setting of its own. The inbox's website address follows the store's own domain:
see [The address of the storefront chat](#the-address-of-the-storefront-chat).

The same secret also signs the helpdesk's own requests to the app for a key to
a store, which connect such an account to its store without anyone entering
credentials (contract in `docs/app-store-access.md`, behavior contract
[app-store-access](behavior/app-store-access/spec.md)). That needs the app's
address; see [Store keys from the app](#store-keys-from-the-app).

With the same secret and address the helpdesk tells the app of every account
that belongs to a website and not to a store (contract in
[app-website-account.md](app-website-account.md), behavior contract
[website-account-notice](behavior/website-account-notice/spec.md)); see
[What the store app is told of website accounts](#what-the-store-app-is-told-of-website-accounts).

The same channel lets a Shopify staff member who is a user of the store's
account open it from the store app without a helpdesk password
(`.../stores/{shop_domain}/entry`; contract in `docs/app-admin-entry.md`,
behavior contract [app-admin-entry](behavior/app-admin-entry/spec.md)). See
[A staff member's entry from the app](#a-staff-members-entry-from-the-app).

The same channel carries Shopify's request to erase a store, which the app
passes on after the store uninstalled it (`.../stores/{shop_domain}/erasure`;
contract in `docs/app-store-erasure.md`, behavior contract
[app-store-erasure](behavior/app-store-erasure/spec.md)). Its settings, the
daily run and the journal are described under
[Erasing a store on Shopify's request](#erasing-a-store-on-shopifys-request).
It also carries Shopify's two requests about one shopper of a store, to erase
the shopper's data or to give the store owner a copy of it
(`.../stores/{shop_domain}/shoppers/erasure`, `.../shoppers/data-request`,
and `.../shoppers/requests` for how many wait), which become tickets for the
store's administrators: see
[Requests about one shopper](#requests-about-one-shopper).

On such an installation a user may also sign in with Google on the login page,
once you give it a Google client of your own (behavior contract
[google-sign-in](behavior/google-sign-in/spec.md)). See
[Signing in with Google](#signing-in-with-google). A page where people make an
account without a store can be opened on top of it: see
[Sign-up on the website](#sign-up-on-the-website).

On such an installation an administrator who adds a person does not make them a
member: the person is asked by a letter first. See
[Adding a person to an account](#adding-a-person-to-an-account).
And whoever changes their own e-mail address opens the letter to the new one where
they are signed in. See [A person's e-mail address](#a-persons-e-mail-address).

## Settings

All are environment variables of the helpdesk's web process, and the secret,
the two store key settings, the shopper's waiting time, the erasure journal's
place, the operator's chat, the letters per account and those of the sign-up page
of its worker process too (in the development stack, `dev/.env`; see `dev/env.example`; in the
installation of [install.md](install.md), `deploy/env.template`, whose values
both processes get). They are read when the process starts: restart it after
changing one.

| Setting | Default | Meaning |
| --- | --- | --- |
| `INCLAMO_APP_PROVISIONING_SECRET` | unset | The secret shared with the store app. Setting it turns provisioning on |
| `INCLAMO_APP_PROVISIONING_SECRET_PREVIOUS` | unset | The secret before a rotation, accepted next to the current one |
| `INCLAMO_APP_PROVISIONING_PUT_LIMIT` | `120` | `PUT` requests accepted in an hour, for the installation |
| `INCLAMO_APP_PROVISIONING_STORE_LIMIT` | `15` | `PUT` requests accepted in an hour for one store, every address's `PUT` counted together |
| `INCLAMO_APP_PROVISIONING_GET_LIMIT` | `300` | Status requests (`GET`) accepted in an hour, for the installation, every address's counted together |
| `INCLAMO_APP_PROVISIONING_ENTRY_PERSON_LIMIT` | `20` | Entry requests accepted in an hour for one person in one store. See [A staff member's entry from the app](#a-staff-members-entry-from-the-app) |
| `INCLAMO_APP_PROVISIONING_ENTRY_STORE_LIMIT` | `300` | Entry requests accepted in an hour for one store, whoever they name |
| `INCLAMO_APP_PROVISIONING_ENTRY_OPEN_LIMIT` | `30` | One-time entry addresses opened from one network address in five minutes |
| `INCLAMO_APP_PROVISIONING_ERASURE_LIMIT` | `60` | Erasure requests (a store's erasure and the two requests about one shopper, together) accepted in an hour, for the installation |
| `INCLAMO_APP_PROVISIONING_ERASURE_STORE_LIMIT` | `20` | The same requests accepted in an hour for one store |
| `INCLAMO_APP_PROVISIONING_ACCOUNT_LIMIT` | `30` | Requests accepted in an hour about one account of a website (`.../accounts/{account_id}/...`), apart from those about stores |
| `INCLAMO_ERASURE_WAIT_DAYS` | `7` | Days between the app's first request to erase a store and the destruction of its account, a whole number from 0 to 21; any other value falls back to 7. Read by the web process (the date the app is answered) |
| `INCLAMO_SHOPPER_ERASURE_WAIT_DAYS` | `14` | Days between a ticket to erase one shopper and the automatic deletion of the shopper's data when no administrator deleted or held it, a whole number from 1 to 25; any other value falls back to 14. Read by the web process (the date the ticket and the app are given). See [Requests about one shopper](#requests-about-one-shopper) |
| `INCLAMO_ERASURE_JOURNAL_PATH` | unset | The file completed erasures are journaled to, outside the database. Read by the background workers and by the web process (an administrator's "Delete" in a ticket is journaled there). See [The journal](#the-journal) |
| `INCLAMO_GOOGLE_CLIENT_ID`, `INCLAMO_GOOGLE_CLIENT_SECRET` | unset | The Google client of the login page's "Sign in with Google", for the web process. Without both there is no such button. See [Signing in with Google](#signing-in-with-google) |
| `INCLAMO_SIGNUP_GOOGLE`, `INCLAMO_SIGNUP_EMAIL` and the others that begin with `INCLAMO_SIGNUP_` | unset | The page where people make an account without a store, for the web and the worker processes. Closed unless one of these two is `true` and all it needs is set. See [Sign-up on the website](#sign-up-on-the-website) |
| `INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS` | `50` | Letters one account that belongs to a website may have sent in a day (UTC), for the web and the worker processes. See [Letters per account](#letters-per-account) |
| `INCLAMO_ACCOUNT_DAILY_LETTERS` | unset | The same for every other account, stores' among them. Unset, they have no limit |
| `MAILER_INBOUND_EMAIL_DOMAIN` | unset | Chatwoot's own: a domain of yours, for the web and the worker processes. Without it answers from the chat go by e-mail only in an account that has a domain of its own. See [Mail](install.md#mail) |
| `FRONTEND_URL` | Chatwoot's own | The address people open. The answers give it to the app as `helpdesk_url` and, for the storefront chat, as `widget_base_url`; the password link starts with it |
| `INCLAMO_APP_URL` | unset | The store app's address, HTTPS, with any path prefix the app chose (`https://app.example.com/helpdesk`). Asked for the keys of a store whose provisioning request named no address of its own, and told of [every website account](#what-the-store-app-is-told-of-website-accounts). Needed by the web and the worker processes |
| `INCLAMO_APP_KEY_PAUSE` | `30` | Seconds a store's connection waits before it asks the app for a key again while the app gives none. A longer `Retry-After` of the app is kept |
| `ALERT_WEBHOOK_URL` | unset | An incoming webhook of the operator's chat, the one the machine's scripts post a failed backup to ([Health and alarm](install.md#health-and-alarm)). The helpdesk posts `{"text": "..."}` to it when the app [was not told of website accounts](#what-the-store-app-is-told-of-website-accounts), for the limits and the letters of the [sign-up page](#sign-up-on-the-website), for the number of letters that [verify an address](workspace-widgets-and-support.md#delivery-replies-and-email) for the in-product support, for the letters of [invitations](#adding-a-person-to-an-account), when an account reached its number of [letters](#letters-per-account) for the day, and when [Google](#signing-in-with-google) or hCaptcha does not take what you set for it: both the web and the worker processes need it. Without it the same lines are in the log only |

## The secret

1. Generate it: `openssl rand -hex 32`. It must be at least 32 bytes long. A
   shorter value is treated as not set, and provisioning stays off.
2. Set it as `INCLAMO_APP_PROVISIONING_SECRET` on the helpdesk and give the
   same value to the store app. Keep it where the installation's other secrets
   are kept. It is never written to a log or an answer; do not put it in a
   ticket or a chat either.
3. Make sure `FRONTEND_URL` is the public HTTPS address of the helpdesk.
4. Restart the web process. The addresses are drawn only when the process
   starts with the secret set.

To see that it is on without the app, send an unsigned request:

```sh
curl -s -o /dev/null -D - https://helpdesk.example.com/inclamo/provisioning/stores/example-store.myshopify.com | grep -i -E '^(HTTP|x-inclamo-provisioning)'
```

`401` with `x-inclamo-provisioning: 1` means provisioning is on and refused a
request that is not the app's; `404` without that header means it is off (the
secret is unset or too short, or the process was not restarted). Every answer
of an address under `/inclamo/provisioning/` carries the header while
provisioning is on, whatever its status, so the app tells "this store has no
account" from "this installation has no provisioning". A proxy in front of the
helpdesk must pass it through.

Whoever holds the secret can create accounts on the installation and name the
administrator of each new one. Treat a leak as a reason to rotate at once.

## Rotating the secret

The helpdesk accepts two secrets at a time so that the app can be switched
without a moment in which its requests are refused.

1. Generate a new secret. On the helpdesk, move the current value to
   `INCLAMO_APP_PROVISIONING_SECRET_PREVIOUS` and set the new one as
   `INCLAMO_APP_PROVISIONING_SECRET`. Restart the web process.
2. Switch the store app to the new secret.
3. Remove `INCLAMO_APP_PROVISIONING_SECRET_PREVIOUS` and restart again. From
   then on the old secret is refused.

After a leak, skip the overlap: set the new secret, leave the previous one
unset, restart, then switch the app. Its requests are refused in between and
it retries them.

The previous secret alone turns nothing on, and like the current one it is
ignored when shorter than 32 bytes.

## Store keys from the app

An account the store app provisioned is connected to its store through the
app: after the account is created or restored, a background job asks the app
for a short-lived key to the store (`POST {address}/stores/{shop_domain}/store-key`,
signed with the secret), checks it against the store and saves the connection.
The provisioning answer never waits for it. From then on the helpdesk asks for
a new key about five minutes before the current one ends, one request per
store however many people are working, and only when store data is needed.
The key is stored encrypted, deleted when the account is suspended, and never
logged or returned by an endpoint.

**The app's address.** The app may name an address for each store in its
provisioning request (`store_access_url`); the helpdesk keeps the latest one
and uses it for that store. A store without one uses `INCLAMO_APP_URL`. With
neither, or without the secret or Chatwoot's encryption keys, a provisioned
account simply has no store connection, the button "Connect through the
Inclamo app" is not shown, and no request leaves the helpdesk. The address
must be public HTTPS: requests go through Chatwoot's SSRF filter, which
refuses private addresses unless `SAFE_FETCH_ALLOW_PRIVATE_NETWORK` is on (a
test stack only), and a redirect is not followed. Each request waits at most
10 seconds.

**From an unset address to a working panel.**

1. Set `INCLAMO_APP_URL` (next to the secret) on the web and the worker
   processes and restart both: a key is asked for by either.
2. In a provisioned account without a connection, an administrator opens a
   conversation; the Orders section offers **Connect through the Inclamo
   app**. Press it. Its answer says what went wrong if anything did (the app
   did not answer, answered for another store, lacks a scope, or does not
   have the store).
3. The Orders section shows the customer's orders, and its **Store** menu
   reads "Connected through the Inclamo app" with the last check and the last
   renewal of the key.

Accounts created or restored after step 1 are connected by themselves.

**When the app does not answer.** While the current key works (a key lives up
to an hour) nothing changes. After that the Orders section says the store's
data is temporarily unavailable and recovers by itself: the next request for
store data asks the app again, at most once per `INCLAMO_APP_KEY_PAUSE`
seconds per store. The connection is not marked broken. A conversation that
arrives meanwhile is handled as one whose store is silent: its automation rules
run without store facts. An outage of the app longer than a key's life stops
store data for every provisioned account at once, so watch the app as you
watch the helpdesk.

**When the app refuses.** `store_not_installed` marks the connection broken and
tells the account's administrator to install the app again; `account_mismatch`
marks it broken and tells them to contact support (the app does not know this
account for the store, for example because the store's account was made by
another installation). "Check again" asks for a new key and repairs the
connection once the app gives one. `503`, `422`, `429` and a server error count
as no answer.

**The alarm on 401.** The app answers `401` when it does not accept the
helpdesk's signature: the two sides do not hold the same secret (a rotation
done on one side only). Such a request is reported through Chatwoot's exception
tracker, which writes it to the error log as
`Inclamo::Shopify::AppKey::SecretRefused` and sends it to Sentry when
`SENTRY_DSN` is set. Alert on that name. The connections keep working on their
current keys meanwhile, then show the store's data as unavailable.

## The address of the storefront chat

The storefront inbox is created with the store's `myshopify.com` address, and
its website address then follows the store's own domain. It matters for voice:
the "Talk to us" button is answered only on the inbox's own website
(`docs/website-widget.md`, Voice). The store's domain reaches the inbox in two
ways:

- the app names it in its request for the storefront chat;
- once a day (05:20 in the workers' time zone, the stores spread over the hour
  that follows) the helpdesk reads the primary domain of every store with an
  active account, a storefront inbox and a working store connection, through
  that connection. For a connection through the app this asks the app for a key
  when the current one has ended. The workers log one line for each store,
  `[inclamo storefront address] account 42: changed`, with `right`, `kept` or
  `unread` and the reason otherwise.

Only the store's address is replaced: its `myshopify.com` address, or the one
last named for it. An address the team entered in the inbox settings, even the
store's own domain with a path, is left as it is. For the inbox to follow the
store again, enter the store's `https://` address without a path there. Nothing
else of the inbox changes, its token included.

To do the daily reading at once, for one store or, without an argument, for
every active store with a storefront inbox:

```sh
bundle exec rails 'inclamo:provisioning:storefront_address[example-store.myshopify.com]'
bundle exec rails inclamo:provisioning:storefront_address
```

It prints a line for each store and a total, and may be repeated:

```
example-store.myshopify.com, account 42: changed from https://example-store.myshopify.com to https://example.com
second-store.myshopify.com, account 43: already right, https://second.example
third-store.myshopify.com, account 44: left as the team set it, https://workshop.example; the store's own address is https://third.example
fourth-store.myshopify.com, account 45: not read, connection_broken
4 stores: 1 changed, 1 already right, 1 left to the team, 1 not read
```

A store that is not read keeps its address and does not stop the others:

| Reason | What it means |
| --- | --- |
| `account_not_active` | The account is suspended |
| `no_storefront_chat` | The account has no storefront inbox |
| `not_connected` | The account has no store connection |
| `connection_broken` | The store connection was marked broken earlier and needs an administrator's "Check again" |
| `app_key_refused` | The app refused the key (the store removed the app, or the app does not know the account for the store), or the key cannot read the store. The connection is now marked broken; see "When the app refuses" in [Store keys from the app](#store-keys-from-the-app) |
| `unauthorized`, `credentials_refused`, `app_not_installed` | The store refused the connection's key or the credentials of the merchant's own app, or that app is no longer installed. The connection is now marked broken |
| `store_data_unavailable`, `other_store_key` | The app gave no key, or a key to another store ([Store keys from the app](#store-keys-from-the-app)); the next daily reading tries again |
| `other_store` | The account is connected to another store than the one it was made for |
| `no_domain` | Shopify named no domain that reads as an address |
| `timeout`, `unreachable`, `unavailable`, `throttled`, `shop_unavailable`, `query_error` | Shopify did not answer, or answered with an error; the next daily reading tries again |

## Limits

The three limits count requests in fixed periods of one hour. A request over
a limit is answered `429` with `Retry-After` (seconds until the period ends),
creates nothing, and is recorded as `limited`. A value that is not a positive
whole number falls back to the default.

- Every `PUT` of the store app counts against the installation's limit and
  against the store's own, whichever address it goes to: the store's limit is
  one count for all of them.
- Every status call (`GET`) counts against the installation's status limit,
  whichever address it goes to.
- Only requests that carry a valid signature are counted, so traffic that is
  not the app's cannot use up the app's allowance. That traffic meets
  Chatwoot's own limit per address (`RACK_ATTACK_LIMIT`) like any other.
- A retry of a request that is answered from its stored answer, or told that
  the first is still being answered, is not counted: it is the same request.
  A request refused for its body (`422`) is counted.
- The removal notice is not limited.
- The erasure requests have counts of their own, for the installation and
  for one store, apart from the `PUT`s: a store's erasure and the two
  requests about one shopper count together. They follow the same rules: only
  signed requests count, a repetition from the stored answer does not, a
  request refused for its body does. The status call about a store's shopper
  requests (`.../shoppers/requests`) counts with the other status calls.
- The requests about an account of a website have one count for each account,
  whatever the method, and join none of the stores' counts. They follow the same
  rules.
- The limits are Rack::Attack rules and follow Chatwoot's settings for it:
  with `ENABLE_RACK_ATTACK=false` there are no limits at all, and requests
  from an address on the allow-list (`127.0.0.1`, `::1` and those of
  `RACK_ATTACK_ALLOWED_IPS`) are never limited. If the store app reaches the
  helpdesk from such an address, for example over the loopback of the same
  machine, the limits do not apply to it.
- The counts are kept in Redis with Rack::Attack's other counts, and are
  shared by every web process of the installation.

The defaults are a first estimate for an installation with few installs a day.
Raise the installation's limit before a launch that brings many stores in one
hour. The limit for one store rarely needs changing: a store asks a few times
for its account and its storefront chat when it installs the app, and again
when it reinstalls it.

## Erasing a store on Shopify's request

Shopify asks the app, 48 hours after a store uninstalled it, to erase the
store's data. The app passes the request on, and the helpdesk:

1. schedules the erasure of the store's suspended account for the end of the
   waiting time (`INCLAMO_ERASURE_WAIT_DAYS`, 7 days by default), counted from
   the app's first request, and answers the app with that date. Nothing is
   destroyed yet. A store whose account is active (it installed the app again
   first) is refused, and nothing is scheduled;
2. withdraws the erasure when the store installs the app again before the
   date: its account is restored with everything it held;
3. once a day (the daily run at 04:10 in the workers' time zone) starts the
   erasure of every store whose date has passed and whose account is still
   suspended. An account the operator made active again by hand is not
   erased, and its erasure is withdrawn;
4. destroys the account with everything in it: conversations, messages and
   their files, contacts, inboxes, labels and settings, the store connection
   with its key, the AI agent's connection (the AI service is told), and every
   user who belonged to this account only. A user who also belongs to another
   account keeps it. The installation's super admins are never deleted;
5. counts the erasure as complete only when no table of the database names
   the account or its deleted users any longer. The store's row then keeps
   the store's domain, `erased` and the time; a later install gets a new,
   empty account.

Chatwoot leaves part of an account's deletion to the background workers, so
the destruction takes a little while after the daily run. While it lasts the
store is `erasing`. If a row still names the account after about a day of
attempts, the erasure stays `erasing` and the workers' log has a line that
begins with `[inclamo erasure] ALERT` and names the tables; the daily run
logs it again, and tries again, every day until it is resolved. A search of
the workers' log for that text is the operator's check.

Nothing undoes an erasure. Stored files go from the storage service with
their messages and contacts: on local storage (`ACTIVE_STORAGE_SERVICE=local`)
the files are deleted from the volume. On object storage the files are deleted
from the bucket; a versioned bucket keeps earlier versions until its own
lifecycle rules remove them.

### The journal

A backup of the database taken before an erasure does not hold its
completion, so restoring that backup brings the erased account back. Each
completed erasure is therefore also written, as one line of JSON, to a file
outside the database: `INCLAMO_ERASURE_JOURNAL_PATH`. A store's line names the
store's domain, the account's id and the times, and no person. A shopper's
line (see [Requests about one shopper](#requests-about-one-shopper)) names the
request, the store, the account, Shopify's order ids, the shopper's email and
phone as keyed digests only, whether an administrator or the helpdesk did it,
and the times.

- Set it on the background workers and on the web process to the same file,
  on a volume that is not part of the database and is not restored with it,
  and copy the file off the machine together with the backups. The process
  that completes an erasure creates the file (mode `600`) and appends to it.
- Without it, erasures still complete, and every completion logs a warning
  that it cannot be applied again after a restore.
- A path that cannot be written keeps a store's erasure `erasing`, with the
  alert above, until it can. An administrator's "Delete" in a ticket is then
  refused with a message and nothing is deleted; an automatic deletion is
  logged with `[inclamo erasure] ALERT` and tried again at the next daily run.

### After a restore

Two commands belong right after the database is restored from a backup, before the
store app reaches the helpdesk again and before anybody signs up.

`deploy/restore.sh` runs the first one itself, before the web server starts, where
`INCLAMO_APP_PROVISIONING_SECRET` is set. The second one is yours, since it takes the
newest copy of the journal, which no backup holds. Where
`INCLAMO_ERASURE_JOURNAL_PATH` is set, or when the first command failed, the restore
closes the [sign-up page](#sign-up-on-the-website): it sets those of
`INCLAMO_SIGNUP_GOOGLE` and `INCLAMO_SIGNUP_EMAIL` that were `true` to `false` in the
environment file, and names them and the command that is left at its end, also when
its last step (the first backup, the restore test or the health) failed. Run the
command, set them to `true` again and create the containers anew. A database you
restored in another way needs both commands from you, with sign-up closed until they
are done.

**1. The website accounts** (see
[What the store app is told of website accounts](#what-the-store-app-is-told-of-website-accounts)):

```sh
bundle exec rails inclamo:website_accounts:after_restore
```

```
New accounts have numbers above 1000057: the store app may hold accounts made since the backup under the ones before.
43 website accounts are told to the store app again, from the next minute on.
```

- **It moves the numbers of new accounts on by a million.** The accounts made
  since the backup are gone from the helpdesk, but the app holds them, and the
  restored database would give their numbers to other people. The app refuses such
  an account (`account_mismatch`). The helpdesk cannot see the last number the app
  holds, and you need not look it up: the app takes 120 new accounts an hour, so
  in the 8 weeks backups are kept there are 161,280 at the most. An account made
  between the restore and the command may still have such a number; the status
  command then lists it as stopped.
- **It has the app told of every website account again**, with the state, the
  address and the articles it has now. The restored database takes for confirmed what the app may
  have been told otherwise since. What was stopped is tried again too.
- What was done in the helpdesk since the backup is not in it: suspend, restore or
  delete those accounts again. An account made since the backup stays active in
  the app, and the helpdesk does not know of it: the app's daily count is higher
  by these, and they are removed on the app's side.
- Running it twice is harmless: the app is told once more, and the numbers move on
  by another million; there is room for two thousand of these.

**2. The erasures.** Put the newest copy of [the journal](#the-journal) at the place
`INCLAMO_ERASURE_JOURNAL_PATH` names first, since the restore may have brought back one
as old as the backup:

```sh
bundle exec rails 'inclamo:erasure:reapply[/path/to/the/journal]'
```

Without an argument it reads `INCLAMO_ERASURE_JOURNAL_PATH`. For every line
of the journal whose account the restored database holds again, it erases
that account again, as the daily run does, and prints one line for each:
`Store example-store.myshopify.com, account 42 (erased 2026-11-27T04:10:12Z): erased again`.
An account created after the erasure is never taken, whatever its id. It
waits up to ten minutes (`WAIT=<seconds>` to change it) for the background
workers to finish each one, so start them first; an erasure they have not
finished by then is reported as still being erased and is finished by them.

For a shopper's line it deletes again, in that account, every contact made
before the erasure was completed whose email or phone has the line's digests,
with what the helpdesk keeps about it and about the line's orders, and
finishes the line's ticket when the restore brought it back unfinished, as it
was finished (by the same administrator, or automatically, at the same time).
It prints
`Shopper of store example-store.myshopify.com, account 42, request 7 (erased 2026-12-04T04:10:12Z): 1 contact(s) erased again, its ticket finished again`.
A ticket the restore brought back waiting or held whose completion the
journal does not hold stays as it is: its own date and hold decide.

Running it twice is harmless: the second run prints `Nothing to erase again.`

Backups are not rewritten. An erased account stays in the backups taken
before its erasure until they expire, so the installation's backup retention
decides how long erased data outlives the erasure there.

### The record

`inclamo_erasure_requests` holds one row per store erasure: the store's
domain, the account's id at the time, the state (`scheduled`, `erasing`,
`erased`, or `cancelled` when the store installed the app again in time), when
it was received and when it was completed, and the ids of the users deleted
with the account. It also holds one row per ticket about a shopper (see
below). A completed row is removed 90 days after completion by the daily run;
a waiting or held row is kept for as long as it is not done.

## Requests about one shopper

Shopify asks the app to erase one shopper's data (`customers/redact`) and to
give the store owner a copy of one shopper's data (`customers/data_request`).
The app passes each on, naming the shopper by the email and the phone Shopify
gave. The helpdesk looks for that shopper in the store's account only:
contacts whose email is the same without regard to letter case, and contacts
whose phone has the same digits. Nothing else is searched, so a conversation
the same person started under another email or on a channel without an email
or a phone is not found; an administrator can delete such a contact by hand.

When it finds any, it makes a **ticket** for the account's administrators and
answers the app with its state; the request itself deletes nothing.

- The tickets live in an inbox of the account named "Data requests" (in the
  account's language), an API inbox the helpdesk makes with the account's
  first such request. It has no members, so only the account's
  administrators see it, and no bot. Every ticket belongs to one contact of the
  account, "Shopify data requests", never to the shopper. Deleting that inbox
  or that contact by hand deletes the tickets with it; the next request makes
  new ones.
- A ticket is open, has the priority "high" and the label
  `inclamo_erasure_request` or `inclamo_data_request`, starts no SLA timer and
  is listed by none of the ready team queues. Its first note says what was
  asked, how many contacts and conversations were found and, for an erasure,
  the date of automatic deletion. The shopper's email and phone and the
  contacts found are shown on the ticket's card ("Data request", in the
  conversation sidebar's Manage tab), only to administrators, and only until
  the ticket is done.
- On an erasure ticket an administrator chooses **Delete** (the contacts found
  at that moment are deleted whole, with their conversations, messages and
  files, and what the helpdesk keeps about them and about the orders Shopify
  named), or **Hold** with a reason, which stops the automatic deletion until
  an administrator chooses **Lift hold**. From the hold on, the store answers
  for the request. On a data-request ticket the team answers the shopper from
  the contacts the card links to and an administrator chooses **Mark
  answered**; the helpdesk never closes it by itself.
- If nobody deleted and no hold stands, the daily run deletes the shopper's
  data on the date: `INCLAMO_SHOPPER_ERASURE_WAIT_DAYS` days after the ticket
  (14 by default). A suspended account is treated the same. A lifted hold does
  not start the days again: the data is deleted on the original date, or at
  the next daily run when that date has passed. A store's own erasure takes
  everything with the account, held tickets included.
- When a ticket is done, the shopper's email and phone, and the hold's
  reason, are removed from its row, and the email and the phone's digits are
  replaced with "[removed]" in every message of the ticket, where a colleague
  may have written them; a name or an address typed into a note by hand is
  not found. A last note says it is done, when, and by which administrator or
  that the helpdesk did it, and the ticket is resolved.
- The daily run writes reminders into tickets as private notes: for a waiting
  erasure 7 days and 1 day before its date, for a held one every 30 days, for
  a waiting data request on days 7, 14, 21 and 27.
- A private note of Chatwoot notifies only the people it mentions, and the
  inbox has no members, so a ticket's first note and every reminder mention
  every administrator the account has at that moment, never an agent. Each
  administrator gets Chatwoot's notification of a mention in the dashboard,
  and finds the ticket among their mentions; a mail is sent only where the
  installation sends mail and the administrator chose mail for mentions in
  their notification settings. The notes of a hold, its lifting and the end
  of a ticket mention nobody.

The app also asks how many of a store's requests wait, are held, or are
overdue (unmet 30 days after they were received), without any shopper's data.

What is kept: a ticket's row in `inclamo_erasure_requests` holds the kind, the
store, the account, the ticket's conversation, Shopify's order ids, the date
of automatic deletion, a hold (author, time and reason), who did it and when,
the time of the last reminder, and the shopper's email and phone encrypted at
rest while the ticket is open and as keyed digests (HMAC-SHA256 under a key
derived from the installation's `SECRET_KEY_BASE`) afterwards. A request that
finds nobody makes no row; it is recorded among the app's attempts. Neither
the email nor the phone is written to the request log, and no answer to the
app holds them.

## An account made by hand

A store whose account was created by hand before the app existed is not found
by its domain: the store's first request would create a second, empty account.
Tie the two together before the store asks:

```sh
bundle exec rails 'inclamo:provisioning:link[example-store.myshopify.com,42]'
```

The first argument is the store's permanent `myshopify.com` domain, the second
the account's id (the super admin console shows it). On success the task
prints `example-store.myshopify.com is linked to account 42 (active)`, and the
store's next request is answered `existed` with that account. A suspended
account is linked as suspended, and the store's next request restores it,
unless it is one [that sets up no password](#a-request-that-sets-up-no-password).

The task refuses, changes nothing and exits with an error when the domain is
not a `myshopify.com` domain, the account does not exist, the domain is
already linked, or the account is already linked to a store. There is no task
to undo a link.

The task works whether or not the secret is set, so accounts can be linked
before provisioning is turned on.

## An account for a website

An account of a hosted helpdesk can belong to a website and not to a Shopify
store (behavior contract [website-account](behavior/website-account/spec.md)).
People make their own on [the sign-up page](#sign-up-on-the-website), where you
opened it. One task makes it for accounts of the operator's own, such as the
team's: do not make one for a client this way, since nobody accepts your terms on
it.

```sh
bundle exec rails 'inclamo:website_accounts:make[person@example.com,example.com,en,Olena Kovalenko]'
```

The arguments are the person's email, the website, the language, one of
Chatwoot's codes (`en`, `uk`, `pt_BR`), and the person's name, without a comma:
visitors of the website see it in the chat. Nobody proves the email here: be sure
that it is the person's. The website is read as `https://` and its host, so
`example.com` and `https://example.com/shop` are the same; it is written in the
letters of any alphabet, or in its `xn--` form. For a person
[without a website](#an-account-without-a-website) leave it empty:

```sh
bundle exec rails 'inclamo:website_accounts:make[person@example.com,,en,Olena Kovalenko]'
```

All of this is made together or not at all: the person's user, confirmed and
without a letter; the account, named after the host, with 5 users at most and
the person as its administrator; its website inbox, as
[every new hosted account starts with](website-widget.md#what-a-new-hosted-account-starts-with);
its [help center](#the-help-center-of-an-account-for-a-website), closed; and the
record. Its business hours are off, since nobody gave a time zone. The task answers:

```
Account 42 is made for https://example.com.
The person sets a password with this link. It works once, for 6 hours:
https://helpdesk.example.com/app/auth/password/edit?reset_password_token=...
```

- **The link signs in whoever opens it.** It is printed here and written to no
  log, so give it to the person over a channel you trust. Run the task in the
  running container, with `docker compose exec`: what a container made for one
  command (`docker compose run`) prints is kept in Docker's own log until that
  container is removed.
- **One person, one account of their own.** A person who has one, made by the
  store app, by a registration, on the sign-up page, in the super admin console or
  by this task, gets no other: the task says `Nothing was made` and that
  account's number. An account they joined by an invitation does not count.
- Run it again for a person who never signed in, and it prints a new link; the
  earlier one stops working. A person who has signed in gets none.
- A user who never confirmed the email is made safe first, as
  [below](#an-email-registered-and-never-confirmed).
- It is refused without `INCLAMO_APP_PROVISIONING_SECRET`, without a name, and for
  an email, a website or a language it cannot read, and then changes nothing.
- A user who was there before keeps the name they have.

The log has one line for each run, by numbers:

```
[inclamo] website account made: account 42, user 7, by operator
```

The account can be tied to a store later with `inclamo:provisioning:link`
(above). It stays a website account.

The other commands for these accounts are [`status`, `retry`](#what-the-store-app-is-told-of-website-accounts)
and [`tell_again`](#have-the-app-told-of-every-account-again), and
[`after_restore`](#after-a-restore) for the time after a backup was brought back.

While such an account has no store, it is not asked for one: setup gives the
code of its chat in place of the store, and the orders in a conversation, the
pages for order rights, rule presets and discount codes, and the AI's order
rights are not shown. A post of its Facebook Page takes a link and no product
(behavior contract
[account-without-store](behavior/account-without-store/spec.md)). Linking it to a
store, or a store connection of its own, shows them, and setup asks for the store.
A dashboard that is open then shows them the next time it reads the orders of a
conversation.

### An account without a website

A person without a website of their own gets an account too: with the tick "I have no
website" on [the sign-up page](#sign-up-on-the-website), or by the task above with an
empty website. An address of a service on which many people have a page each, such as
`instagram.com` or a marketplace, counts as no website
(`custom/lib/inclamo/shared_host.rb` has the list; a shop on a name of its own under a
marketplace is a website like any other).

Such an account is named after the person, or after the first part of their email. Its
website inbox carries the helpdesk's own address, since Chatwoot wants one, and nothing
reads it as the person's site: the store app is told of none, no site is moved into
articles, and the chat offers no voice. Setup shows the link that
[opens the chat on a page of its own](website-widget.md#the-chats-own-link). Once an
administrator names a real site in the website inbox, the account is as any other for a
website; its name stays until somebody changes it.

### The help center of an account for a website

Every account of a website has a help center of its own from the start (behavior
contract
[website-account-agent-connection](behavior/website-account-agent-connection/spec.md)).
The store app reads the account's site when the helpdesk asks it to, and hands the
pages over (`.../accounts/{account_id}/site-pages`, contract in
[app-website-account.md](app-website-account.md#part-2-the-pages-of-the-site-app-to-helpdesk));
they become published articles there. An article that a person changed, unpublished
or deleted is never written to. Each answer leaves a line in the web process's log, by
numbers:

```
[inclamo website accounts] account 42, site pages: 7 made, 2 left out
```

The help center is closed: the team has its articles in the dashboard, and every
public address of it answers `404`, by its slug, on a domain of its own and in the
chat it is attached to. A preview link of one article works for its five minutes.
An administrator of the account opens it to everybody, and closes it, with a switch in
Settings → AI agent; each turn leaves a line in the web process's log, `the help center
of account 42 was opened by user 7`. What is open is read only as long as the account is
active (see [a complaint](#a-complaint-about-an-account)). The help centers of all other
accounts are as Chatwoot serves them, with one exception on an installation whose accounts
the app makes: the analytics an administrator adds to any help center, such as Google's,
load on a domain of its own alone, and not at the helpdesk's address, which all accounts
share.

The site is moved when the account is made, and after that only when an administrator
presses the button on that page, three times in 24 hours at most. The page says what
became of it, and after an hour without an answer of the app that there was none.

### The AI agent of an account for a website

The store app connects it, reads how it is doing and disconnects it at
`.../accounts/{account_id}/agent` (contract in
[app-website-account.md](app-website-account.md#part-3-the-agent-of-an-account-app-to-helpdesk)),
as it does for a store, and only at an address you allow for it
(`INCLAMO_APP_AGENT_SERVICE_URLS`). The agent starts in every website inbox of the
account that has no other bot, and answers from
[the published articles](#what-the-store-app-is-told-of-website-accounts).

When an administrator deletes the website chat the agent stands in and makes
another, in either order, a background job gives the new one to the agent, and tries
for about five minutes while the AI service does not answer. As long as the agent
stands in a website chat, every other one is the team's until an administrator ticks
it, also one the agent was taken out of. Once it stands in none, because its chat was
deleted or a new one was made, it is given every website chat without another bot.
When the AI service refuses, the chats stay the team's, and the workers' log has the
line:

```
[inclamo] the AI agent of account 42 was not given its website chats: Inclamo::Ai::Error::Refused
```

### A complaint about an account

The articles of such an account can be copies of pages that are not the person's, and
once its help center is open everybody reads them. Name an address for complaints in
your terms. Who writes there names the page: what the address of an article begins with,
`/hc/<name>/`, is the help center's name. This gives the account's number, its name and
its administrators:

```sh
bundle exec rails runner 'p Portal.find_by!(slug: "the-name").account.then { |a| [a.id, a.name, a.administrators.pluck(:email)] }'
```

When the complaint is right, one step ends it: in the super admin console open the
account under **Accounts**, "Edit", set the status "Suspended" with a category and a
reason, and save. From that moment:

- the help center answers `404` at every address, on a domain of its own too;
- the chat is not served, on the site or by [its link](website-widget.md#the-chats-own-link),
  and with it neither the AI agent nor voice;
- pages of a site that the store app still hands over are refused
  (`account_suspended`);
- the account's people cannot open it, and it has [no letters](#letters-per-account).

The store app [is told](#what-the-store-app-is-told-of-website-accounts) within about a
minute and serves the account nothing either; `inclamo:website_accounts:status` counts
it as suspended once the app has confirmed it. Nobody else is told: write to the person
and to who complained yourself.

Nothing is deleted. "Active" at the same place gives all of it back, also an open help
center as it was. To have its articles seen by the team alone until the person has put
them right, close it before that:

```sh
bundle exec rails runner 'Portal.find_by!(slug: "the-name").update!(archived: true)'
```

When the account is to go for good, delete it as below.

### Deleting an account on request

The dashboard has no button for it: a person who wants their account deleted asks
you. Be sure that it is an administrator of that account who asks, by an answer to
a letter you send to the e-mail they sign in with. Then, in the super admin console:

1. Delete the account under **Accounts**. It goes with everything in it, its
   conversations, contacts, files, inboxes and settings, a little while later, when
   the background workers get to it. The store app
   [is told](#what-the-store-app-is-told-of-website-accounts) without you, first that
   the account is suspended, then that it was erased.
2. Its people stay as users without an account. Delete the person under **Users** as
   well when nothing of theirs is to be left, and look there first that they are in no
   other account.

A person whose user stays can still sign in, and then sees that they have no account.
They can set a new password over the login page, make another account
[on the sign-up page](#sign-up-on-the-website) while it is open, and say yes to an
[invitation](#adding-a-person-to-an-account). They cannot
[change their e-mail address](#a-persons-e-mail-address) before they are in an account
again, so the helpdesk writes to nobody else on their word.

Nothing undoes either. Backups are not rewritten: what was deleted stays in those
taken before until they expire, and a
[restore](#after-a-restore) brings it back, so delete it again after one.

### What the store app is told of website accounts

Once a minute a background job tells the store app of each website account the app has
not confirmed as it is: `PUT {INCLAMO_APP_URL}/accounts/{account id}`, signed with the
secret, with the state (`active`, `suspended` or `erased`), the account's creation
time and its site's address (contract in
[app-website-account.md](app-website-account.md)). The address is that of the oldest
website inbox, as `https://` and its host, however it was typed; a site at `http://`
counts as none, and so does
[an address that is nobody's own](#an-account-without-a-website).
Of an active account it also sends the published articles of its help center, which
its AI agent answers from, 40,000 characters at the most, its language, and the moment
somebody asked to have the site moved into articles, until the app has answered that.
It sends all of it again whenever one of these changed. The app's answer names the
account's limit of users, which the helpdesk applies. Nobody waits for this: an
account is made, suspended, restored or deleted the same way whether or not the app
answers, and the job catches up. It also tells of accounts that were made before the
app's address was set. It never tells of an account of a store, and sends nothing
about a person but what the account's team wrote in a published article.

It needs `INCLAMO_APP_URL` and `INCLAMO_APP_PROVISIONING_SECRET` in the worker
processes. To see what the app was told:

```sh
bundle exec rails inclamo:website_accounts:status
```

```
Confirmed by the store app as active: 41
Confirmed by the store app as suspended: 2
Waiting: 1, the longest since 2027-01-15T10:00:00Z
  account 57: 3 attempts, no_answer, the next not before 2027-01-15T10:02:09Z
Stopped: 1
  account 42: account_mismatch, since 2027-01-14T08:30:00Z
Without the address of the site: 1
  account 63: address_unreadable, since 2027-01-14T16:05:00Z
Without the articles: 1
  account 71: articles_refused, since 2027-01-14T12:20:00Z
```

- The first two numbers are to be compared with the app's own daily count of
  website accounts. They may differ by an account that was suspended before the
  app had ever heard of it: the app confirms that it holds nothing, and does not
  count it.
- **Waiting**: something is not confirmed yet. After a refusal the account is tried
  again an hour later. While the app does not answer, or fails without a time to wait,
  it is tried again a minute later, then after two minutes, four and so on, an hour at
  most; an app that answers
  [the page of the AI agent](#what-the-page-of-the-ai-agent-asks-the-app) meanwhile is
  told the rest within a minute or two. When the app names a time to wait, the account
  is tried after that time, a day at most. When the account is suspended, restored or deleted
  meanwhile, the app is told that with the next run and not an hour later. Only a
  time the app named is kept then, and by a suspension or a deletion for five
  minutes at most. `failed` in the place of the app's code is a failure in the
  helpdesk itself; the workers' log names it.
- **Stopped**: the app said that the account belongs to another merchant, is known
  with another creation time, or was erased (`account_has_merchant`,
  `account_mismatch`, `account_erased`). No repeat cures that, so it is not tried
  again. The account itself goes on working. One that the app has erased leaves the
  list by itself once it is deleted here too. When the cause is settled on the
  app's side, start it again:

  ```sh
  bundle exec rails 'inclamo:website_accounts:retry[42]'
  ```

- **Without the address of the site**: the app was told of these accounts and does
  not have their site's address. It refused it (`address_refused`: it takes public
  `https:` ones), or what the inbox has does not read as an address
  (`address_unreadable`), and then the app keeps the one it had. Correct the
  address of the account's website inbox. The lines of this part and of the next one
  are there only while there are such accounts.
- **Without the articles**: the app was told of these accounts and refused their
  articles (`articles_refused`), so their AI agent goes on answering from those it
  had. The same ones are not sent again before one of them changes. When the cause is
  settled on the app's side, have it
  [told of every account again](#have-the-app-told-of-every-account-again).
- When a setting is missing, the last line names it, without what it holds.

What needs a person is posted to the operator's chat (`ALERT_WEBHOOK_URL`), one
line a day for one reason, with the number of accounts and the ids of the first
ten:

```
The store app was not told of 3 website accounts (12, 14, 19): it refuses the signature. INCLAMO_APP_PROVISIONING_SECRET differs on the two sides, or a clock is wrong. Installation: https://helpdesk.example.com.
```

| A line comes when | What to do |
| --- | --- |
| the app refuses a request for a reason a repeat does not cure: the signature, the address, the version, the installation | Compare the settings of the two sides. The accounts are tried again every hour |
| something that is not the app answers, or a redirect | Correct `INCLAMO_APP_URL` |
| an account stopped | See above |
| an account has waited for more than 24 hours | See whether the app is up; the command names the code of the last answer |
| there are website accounts and the app's address or the secret is not set | Set it for the worker processes and restart them |
| the app refused the address of a site (it takes public `https:` ones), or what the inbox has does not read as one | Nothing is held up. Correct the address of the account's website inbox |
| the app refused the articles of an account | Its agent answers from the ones it had. See above |

The line is also written to the log as an error, whether or not the chat took it;
one the chat did not take is posted again when the reason is met again. An account
that stopped, or whose site's address or articles the app does not have, is met
once only. It is looked for every hour, and named in the next line when the chat did
not take its own, or the day had one already. Each request leaves a line in the log too, by
the account's number:

```
[inclamo website accounts] account 42, active: notice_active (status 201, 212 ms)
```

#### What the page of the AI agent asks the app

When an administrator of a website account opens Settings → AI agent, or setup while no
agent is connected, the web process asks the app, at the same address, how its side of
the account's agent is doing and what is used of the month. The page of the agent waits
for it for five seconds at most, setup does not wait, and the answer is kept for a
minute. The app is asked only about an account it has confirmed as active and is to be
told no other state of. Without an answer the page shows all the helpdesk knows by
itself and leaves out the allowance. An administrator who disconnected
the agent has it connected again there; the app is asked to, and the page says that the
agent is being connected until it is, for ten minutes at most. The web processes need
the same two settings for it. Each request leaves a line in their log:

```
[inclamo website accounts] account 42, a question: answered (status 200, 96 ms)
[inclamo website accounts] account 42, connect the agent again: no_answer (status none, 5003 ms)
```

#### Have the app told of every account again

```sh
bundle exec rails inclamo:website_accounts:tell_again
```

```
43 website accounts are told to the store app again, from the next minute on.
```

Everything of every website account is sent anew, whatever the app confirmed,
refused or was stopped for. Run it when the app takes what it did not take before: a
part of it was switched on again, or it refused articles or accounts for a reason that
is settled. What the app has no word for yet is sent again by itself, a day later; the
command spares that day. It is harmless at any time: the app is told what it holds
already. After a restore from a backup run
[the command for that](#after-a-restore), which does this too.

## The settings a storefront chat starts with

A storefront chat is a website inbox with Chatwoot's defaults, except that it
says "Typically replies in a day", has business hours on (Monday to Friday, 9
to 17, in the time zone the app gave for the store) and shows the shopper no
button that ends the conversation. An account whose time zone nobody gave keeps
business hours off. Its look, its greeting and starter buttons, and voice are in
[What a new hosted account starts with](website-widget.md#what-a-new-hosted-account-starts-with).
The team changes any of this in the inbox's settings and the widget editor.

The page **Business hours** offers the inbox's own time zone also when Chatwoot's
list lacks it, as it does America/Toronto or Europe/Kyiv, so a change of
anything else on the page keeps the zone.

Chats made before this are not changed by an upgrade. Give them the reply time,
the hours and the conversation settings with one run after it, naming the time of
the upgrade with its zone. The run changes nothing of their look, greeting,
starter buttons or voice:

```sh
bundle exec rails 'inclamo:provisioning:storefront_chat_settings[2026-01-31T09:30:00Z]'
```

It takes only chats made before that time, changes only what the store's team
left at Chatwoot's defaults, and prints a line for each store and a total:

```
example-store.myshopify.com, account 42: changed feature_flags, reply_time, working_hours_enabled, timezone
second-store.myshopify.com, account 43: changed feature_flags, reply_time
third-store.myshopify.com, account 44: nothing to change
fourth-store.myshopify.com, account 45: not changed, ActiveRecord::LockWaitTimeout
4 stores: 2 changed, 1 with nothing to change, 1 failed
```

- Business hours are turned on only in a chat the account's AI agent answers
  in, where the widget is online at any hour. Elsewhere they stay off: with
  them the widget would say "We are away at the moment" on a Saturday while the
  team is there and answers.
- Where they are turned on, an SLA policy that counts business hours only
  counts by those hours in the chat from then on.
- A chat that could not be saved is named with the error, and the run goes on
  with the next. Run it again for those. Otherwise run it once: a team that
  later chooses one of those defaults on purpose would have it changed by a
  second run.
- Without a time, or with one that lacks its zone or is not past, it stops and
  changes nothing.

## Users per account

The app states with the store's request how many users the store's account
may have: `userLimit`, a whole number from 1 to 1000, or `null` for no limit
(contract version 2; an app of version 1 states none and leaves the limit as
it is). The helpdesk keeps it in the account's `limits` column under `agents`,
the key Chatwoot's own check of a new user reads, when the account is
created and on every later request that states it. A value outside the range
is refused as `user_limit_invalid` and changes nothing.

Every user of the account counts, administrators and agents alike; agent bots
do not. While the account has as many users as its limit, together with the
[people it invited](#adding-a-person-to-an-account) who have not answered, an
invitation (one at a time or several at once at onboarding) is refused with
`402` and a text that names the limit and points to a paid plan in the app, in
place of Chatwoot's "Account limit exceeded. Please purchase more licenses". It
adds that people who have not answered count too, when there are any. Nobody is
removed when the limit is lower than the number of users the account already
has; only new invitations are refused. An account that belongs to a website
starts with a limit of 5, and its text names the limit and points nobody to Shopify:
it says that a user has to be removed first. A store that installs the app again,
named by a person who is not a user of its full account, is refused as
`user_limit_reached` and nothing changes: the account stays suspended, and an
erasure the app asked for while the store was gone stays scheduled and runs on
its date. One of the account's users, or the store on a plan with room,
restores the account and withdraws the erasure, as long as it is before that
date.

The operator's own ways in are not limited: the super admin console and
Chatwoot's platform API add users to any account. To see or change an
account's limit by hand:

```sh
bundle exec rails runner 'p Account.find(42).limits'
bundle exec rails runner 'a = Account.find(42); Inclamo::UserLimit.write!(a, 10)'
```

The store's next request that states a limit replaces one set by hand. A
`limits` value that is not a JSON object reads as no limit.

The helpdesk answers with contract version 2 and takes requests of version 1
and 2. Its own store key request states version 1, which version 2 leaves
unchanged and which an app of either version takes. Deploy the helpdesk
before the app: an app of version 2 is refused as `contract_unsupported` by a
helpdesk that takes only version 1.

## Adding a person to an account

Whoever an administrator adds by email, one by one or several at once, is asked first
(behavior contract [account-invitation](behavior/account-invitation/spec.md)). They get
a letter with a link, the link opens a page that names the account, the inviter's
address and the role, and the press of its button makes them a member. A person who is
new here, or never confirmed the email, gives a name and a password on that page, by the
rules of the [sign-up page](#sign-up-on-the-website), and signs in with them afterwards;
the name the administrator typed only stands in the field at first. Until the press
there is neither a user nor a membership. After it the account opens for a person who is
signed in in that browser; anybody else is led to the login page, in the language of the
letter, and from there to the account. Another user who is signed in there is signed
out. The administrator is told the same of every address, and Chatwoot's own invitation
is not sent.

The link works for one yes and for 7 days. Below the agents, the page of the agents
lists the people who have not answered: the address, the role and the last day of the
link, with a button that sends the letter again and one that withdraws the invitation.
A letter that is sent again has a new link, and the earlier one stops working, as it
does when the person is added again. Of a letter that has not gone yet the list says so.

People who have not answered count together with the members when somebody else is
invited to an account with a [limit of users](#users-per-account). At the yes the members
alone count. One mailbox gets at most 3 of these letters in an hour from all accounts
together, and one from the same account. Over that number the administrator is told the
same as ever: an invitation of the account's that still waits stays as it is, and
otherwise the letter goes at the mailbox's next free time, whatever other accounts ask
meanwhile.

The person the store app names in its request, whose email Shopify verified, is added at
once, and so are those you add in the super admin console or with the platform API.
Members of today stay.

**Who was added before.** A person added before your helpdesk asked people first, or
while it had no secret, is a member and stays one, with their inboxes, teams and
conversations. One who has not opened Chatwoot's own letter yet can still confirm the
email and set a password by it.

A person who is in more than one account keeps the name they gave themselves: an
administrator can change their role and availability, and is refused another name.

It needs no setting beyond the secret. The link starts with `FRONTEND_URL`, and the
letters go through the mail server of the installation. Each time somebody is asked
counts as one of the [letters the account may send in a day](#letters-per-account);
over that number the administrator is told so, and nobody is asked. The same holds
while the web process has no `SMTP_ADDRESS` or no `MAILER_SENDER_EMAIL` that reads as an
address: the administrator is told that no invitation was sent because mail is not set up,
with `503`, and a line goes to the operator's chat, once a day. Whether the server works
is not tried at that moment. A person who joined this way and has no account of their own
can make one on the [sign-up page](#sign-up-on-the-website).

**A letter that does not go** is sent again after 1, 4, 10, 20 and 25 minutes. Then,
or at once when the mail server refuses it for good, one line goes to the operator's
chat, at most once an hour, with the kind of the failure and neither the address nor
the link:

```
[inclamo alarm] invitation_letter: Invitations on helpdesk.example.com: the mail server did not take a letter (Net::SMTPAuthenticationError 535), so a person does not learn that an account invites them. If more follow, look at the mail settings: SMTP_ADDRESS, MAILER_SENDER_EMAIL and those beside them. (posted)
[inclamo alarm] invitation_no_mail: Invitations on helpdesk.example.com: nobody can be invited, because SMTP_ADDRESS or MAILER_SENDER_EMAIL is not set. Without the first no other mail leaves either. (posted)
```

**The log.** One line for each letter, in the worker's log, and for each press of the
button, in the web process's, with the numbers of the account and the user and nothing
that says who it was. The link's secret is taken out of the path before anything logs
it: the log shows `GET /inclamo/invitation`.

```
[inclamo invitation] outcome: accepted, account: 17, user: 42
```

| Outcome | Meaning |
| --- | --- |
| `letter_sent` | The mail server took the letter |
| `letter_refused` | The mail server refused it for good |
| `letter_not_sent` | The mail server did not take it for an hour |
| `no_mail` | Nobody was asked: the installation has no mail server or no sender set. In the web process's log, without a number |
| `letter_waits` | The mailbox had its letters of the hour: this one goes at its next free time. In the web process's log |
| `accepted` | The person is a member |
| `welcome` | A new person is a user with the name and the password they gave, and a member: they were sent to the login page |
| `name_missing` | A new person gave no name; the link still works |
| `password_refused` | The helpdesk does not take the password; the page said what it lacks, and the link still works |
| `too_many_attempts` | More than 20 presses from one network in 5 minutes: not looked at, and the link still works |
| `member` | The person was a member already: no letter went, or the press led them to the account |
| `no_room` | The account has as many users as its limit; the link still works |
| `gone` | The invitation is over: the account is not active, or whoever invited is not its administrator any more. Without numbers, it is not kept any more, since it is older than 7 days, was withdrawn, sent again, or used by a person who left the account since; or the link is not one of this installation |
| `try_again` | The page's form was another visit's, so the page was shown again |

## A person's e-mail address

A person changes the address they sign in with in their profile, and the helpdesk
sends a letter to the new one (behavior contract
[changed-address](behavior/changed-address/spec.md)). The user has the new address
once the letter's link is opened **in a browser where that person is signed in**.
Until then the old one stays. Opened anywhere else, the link changes nothing and
shows a page: sign in with the address used until now and open the link again, or
close the page if you asked for nothing. The profile page keeps the person signed in and
says that a letter went to the new address and where to open its link. The letter greets
its reader by their address and does not say who asked, because the reader may never have
heard of them. It and the letter for a new password are in Ukrainian for a person whose
interface language is Ukrainian, and in English for everybody else.

So an address a user has confirmed is one whose owner opened a letter sent there, such
as that of [an invitation](#adding-a-person-to-an-account), or proved it to Google, or
one that you or the store app said is theirs. That is what the store app's requests,
[Google](#signing-in-with-google) and the [sign-up page](#sign-up-on-the-website) rely
on when they let the user with an address in.

- **A person who no longer gets to the browser they work in**, or whose link does
  not work, changes the address in the profile once more and opens the new letter
  where they do it.
- **You** change a person's address in the super admin console under **Users**. For
  one who confirmed the address before it holds at once, without a letter. One who
  never confirmed any gets a letter, whose link then works in any browser, as that of
  a first confirmation does. The platform API is as Chatwoot has it.
- **A person in no account**, such as after you deleted theirs, is refused with the
  reason, and no letter goes. So is one who has not confirmed the address they have.
- The letters count among [those the account may send in a day](#letters-per-account).
  And one mailbox gets at most 3 of them in an hour, whoever asks and however it is
  spelled: the next person who wants that address is told to try again in an hour.

It needs no setting beyond the secret.

## Letters per account

Anybody can make themselves an account on the [sign-up page](#sign-up-on-the-website),
and an account can have its own words sent to any address by e-mail, with the sender
of your helpdesk. Mail services judge that sender for all accounts together, so the
helpdesk counts what each account sends to people outside it in a day (UTC) and stops
at a number:

| Account | Letters a day |
| --- | --- |
| One that belongs to a website | `INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS`, 50 when unset |
| Any other, such as a store's | No limit, unless you set `INCLAMO_ACCOUNT_DAILY_LETTERS` |
| One with a number of its own | That number; `0` for no letters at all |

A value that is not a whole number above 0 counts as unset. Restart the web and the
worker processes after changing one. Chatwoot's own setting in the super admin
console, `ACCOUNT_EMAILS_LIMIT`, does nothing here. To see or change one account's
number and what it has sent today:

```sh
bundle exec rails runner 'a = Account.find(42); p a.limits, a.emails_sent_today'
bundle exec rails runner 'a = Account.find(42); a.update!(limits: a.limits.to_h.merge("emails" => 200))'
bundle exec rails runner 'a = Account.find(42); a.update!(limits: a.limits.to_h.except("emails"))'
```

Answers to visitors get four fifths of the number at most, and so do all other letters
together: of 50 letters 40 can be answers and 40 can be others, and 50 is the end for
both. So however many answers went, there is room for an invitation or a new address,
and however many of those went, for an answer.

A visitor can ask in the chat for its transcript, to the address they entered there.
In an account that has a number, one conversation gives one such letter in an hour, and
all visitors together get a tenth of the day's letters at most, 5 of 50; over it the
chat says "There was an error, please try again". How many one visitor may ask for in
an hour is Chatwoot's own setting, `RATE_LIMIT_WIDGET_TRANSCRIPT`, 5 when unset; a
helpdesk that works with a store app counts a visitor by their network, as on the
[sign-up page](#sign-up-on-the-website). Transcripts the account's people ask for have
no number but the account's.

**What one visitor can cause.** In an account that has a number, the answers that go by
e-mail to the visitors of one network, counted as on the sign-up page, and the
transcripts they ask for go to so many different addresses in a day as a tenth of the
number is, 5 of 50 and one at least. An address is one of them from the first letter meant
for it that day, whether or not that letter went. How many go to it is not counted, so a
customer who goes on by e-mail is answered however long they write. An answer to one more
address stays in the chat, and a private note in the conversation says so to the
team, once a day: "This answer was not sent by email: the daily limit of emails to
visitors from this network has been reached. Until tomorrow (UTC) the visitor sees
answers only in the chat." People who share a network, an office's or a mobile operator's,
share these addresses; a larger number for the account gives them more.

**From which address.** The letters of an account that belongs to a website leave from
your `MAILER_SENDER_EMAIL`, under the names the account shows. When the account has a
support address of its own, an answer to a transcript or to an answer from the chat goes
there. Such an account writes from its own address by an e-mail inbox with a mail server
of its own, or one connected to Google or Microsoft. What another account sends from its
conversations, a store's for example, leaves from its support address when it has one, as
in Chatwoot.

**Answers from the chat by e-mail** need a domain, `MAILER_INBOUND_EMAIL_DOMAIN`
([Mail](install.md#mail)). While there is none, neither yours nor one of the account's
own, no visitor who left the chat gets an answer by e-mail. In an account that has a
number of letters a private note then says so to the team, once in a conversation: "This
answer was not sent by email: this helpdesk has no email set up for answers from the
chat. The visitor sees answers only in the chat."

**What counts.** Each letter when it goes to the mail server, once for each address it
goes to: transcripts and answers that go out by e-mail, and the instructions for a help
center's domain. An answer in a chat goes by e-mail two minutes later, when the visitor
left an address and has not seen it by then; one they have seen is no letter and costs
nothing. An [invitation](#adding-a-person-to-an-account) and a letter that asks somebody
to confirm an address, such as a new one they enter in their profile, count when they
are asked for, each time, also when an earlier invitation stands and no other letter
goes.

**What does not.** The notices to the account's own people, however many there are: of a
conversation that is assigned to them, a new message or a mention; to the administrators,
that an import is done, that a channel or an integration has to be connected again or
that a rule was turned off; and the letter a rule sends to a team. The people of an
account said yes to it, and they are few. A letter for a new password, once the person
confirmed their address, and the file of an export: each goes to whoever asked for it.
The letters of the sign-up page and of the
[in-product support](workspace-widgets-and-support.md#delivery-replies-and-email) have
limits of their own. An inbox with a mail server of its own, or one connected to
Google or Microsoft, does not use your sender, and nothing it sends counts.

**Who gets notices.** They go to the people who confirmed their address, in every account
of a helpdesk that works with a store app, with or without a number.

**What people see.** Over the number nothing is sent, and nothing is kept to be sent
later. Whoever invites somebody, enters a new address or asks for the instructions is
told "The daily email limit for this account has been reached", and an answer from an
e-mail inbox is marked as failed with the same words. Whoever asks for a transcript in
the dashboard is told "There was an error, please try again". An answer in a chat is
there for the visitor in the chat; when its letter does not go, a private note in the
conversation says so to the team, once a day: "This answer was not sent by email: the
daily email limit for this account has been reached. Until tomorrow (UTC) the visitor
sees answers only in the chat."

**What you see.** One line in your chat, once a day for one account, when the first
letter is refused, with its number, what the letters were and nobody's name:

```
[inclamo alarm] account_letters:42: Account 42 on helpdesk.example.com has reached its limit of letters for today (UTC). It has 50 a day: 40 at most for answers to visitors, and 40 at most for all others. Sent today: 36 transcripts (5 asked for by visitors), 2 answers to visitors, 4 invitations and letters to new addresses. Look at what it sent before you suspend it or give it more, for many answers can be one visitor's doing: https://helpdesk.example.com/super_admin/accounts/42 (posted)
```

Look first. What visitors asked for is no doing of the account's people. Answers are what
a busy account sends; but many can be one visitor's doing. The account's latest
conversations show it, and then it needs neither a suspension nor a larger number: its
own letters have their part still, and the next day begins anew. Many transcripts that
its own people asked for, or many invitations, may be letters to strangers: the worker's
log has a line for each transcript, "Email sent from ... to ...", and your mail service
lists whom each letter went to.

Then open the address in the line. An account that is busy and yours to keep gets a number
of its own, as above. One that writes to strangers is suspended there: "Edit", the
status "Suspended", a category such as spam and a reason, and save. From then on its
people cannot open it, its widget answers nobody, the links of its invitations no longer
work, it has no letters, one to a new address of its people among them, and they get no
notices; nothing of it is deleted, and "Active" at the same place gives it all back. The
store app is [told](#what-the-store-app-is-told-of-website-accounts) of both.

## An address that another account's inbox has

An e-mail address belongs to one inbox of the whole helpdesk. Whoever connects a mailbox
that an inbox of another account has already is told "Email has already been taken", and
turns to you. See which inbox has it:

```sh
bundle exec rails runner 'Channel::Email.where("lower(email) = ?", "support@shop.example").each { |c| p account: c.account_id, inbox: c.inbox.id, name: c.inbox.name, made: c.created_at, reads_mail: c.imap_enabled, conversations: c.inbox.conversations.count }'
```

Then find out whose address it is: have the person write to you from it. If the inbox is
not theirs, free the address. Either ask the administrators of the other account to
delete the inbox or to give it another address, or delete it yourself, by the number of
the inbox:

```sh
bundle exec rails runner 'DeleteObjectJob.perform_later(Inbox.find(17))'
```

This deletes the inbox with its conversations, as its administrator's "Delete" does, and
the address can be connected again a moment later. To keep the conversations, give the
inbox an address nobody has instead:

```sh
bundle exec rails runner 'Inbox.find(17).channel.update!(email: "freed-17@invalid.example")'
```

## A request that sets up no password

The store's request that makes the account is also the one that keeps its user
limit current. For a user of the account who has never signed in, each such
request answers with a new password link, and the link of the earlier answer
stops working. When the app only states a limit, nobody sees that answer, and
the person would be left with a link that no longer works. The app then adds
`password_setup`:

| `password_setup` | What the request does |
| --- | --- |
| absent, or `true` | Everything it did before the field existed |
| `false` | States what it states of the account the store has, the user limit and the app's address for key requests among it, and does nothing to the person it names |
| anything else, `null` included | Refused with `422` as `password_setup_invalid`; nothing changes |

With `false` the answer is `200` with the outcome `existed`. It carries no
`password_setup_url`, as for a person who gets no link for another reason, and
`admin_is_member` says as always whether the person is a user of the account.
A link they have still works for as long as it would have. Nobody is created,
added to the account or sent a letter, no password, key or session changes, and
a user who has not confirmed the email is not
[made safe](#an-email-registered-and-never-confirmed): a letter they have still
opens.

Such a request never makes or restores an account, since either is given to the
person named. It is refused with `422`, and nothing is created or changed:

- as `no_account` for a store that has none: it never had one, or the account
  is being erased or was erased;
- as `account_suspended` for a store that removed the app. The account stays
  suspended, and an erasure stays scheduled for its date.

A later request without the field makes the account or restores it, and states
the limit too, so nothing is lost. An account the operator suspended by hand
while the app is installed is `existed`, as before, and takes the limit.

Sent again with the same request id, the request has the stored answer for ten
minutes, and after that it is done again with the same result. The field is
part of the body the id belongs to: the same id with it added or taken away is
another request, `request_id_reused`.

The field is read in requests of contract version 1 and 2. A helpdesk from
before it ignores the field and makes a new link, so deploy the helpdesk before
the app.

## A staff member's entry from the app

The store app asks `POST .../stores/{shop_domain}/entry` with the email of the
Shopify staff member who pressed its "Open helpdesk" button, which Shopify
verified. When that email is a user of the store's account, the helpdesk
answers with a one-time address, `{FRONTEND_URL}/inclamo/entry/<token>`, and
the app sends the person's browser there. The address works once and for 60
seconds; it signs the user in with an ordinary helpdesk session and opens the
store's account. It needs no setting beyond the secret, and `FRONTEND_URL`
must be the address people open: the address starts with it, and the session
is set for that host. The password login stays as it is.

Who gets in: any user of the store's account, administrator or agent, by the
email of their helpdesk user. The helpdesk does not create users, add them to
accounts or send invitations on this request. It refuses:

- a person whose email is no user, or a user of another account only
  (`not_a_user`; one answer for both), and so one who was invited and has not
  answered. An administrator [invites that email](#adding-a-person-to-an-account),
  and the person gets in after their yes;
- a user with two-factor authentication on, or one who must turn it on because
  an account of theirs requires it (`two_factor`): this way in does not ask
  for the code, so they sign in on the login page. A second factor on a user
  who never confirmed the email does not count (see below);
- every user of a suspended account (`account_suspended`), and a store
  without an account, or whose account is being erased or was erased
  (`no_account`).

A user who never confirmed the email, such as one
[added before people were asked first](#adding-a-person-to-an-account), is made safe
and confirmed by the request
([An email registered and never confirmed](#an-email-registered-and-never-confirmed));
they get no password and no letter. When the request is refused, the user is
left as they were and a letter they have still works.

**The session.** It is the session Chatwoot's sign-in makes: it lasts as long
as any session (devise-token-auth's lifespan, two months in Chatwoot v4.19.1),
is listed in the user's profile and ends when they sign out. It counts against
`MAX_USER_SESSIONS`: a user at that limit has their oldest session ended to
make room, as Chatwoot does for a client that cannot show its list of
sessions, since this way in has no page to choose one on. Signing in this way
replaces whatever session the browser held.

**Limits.** Entry requests have counts of their own, apart from the other
calls': one per person in a store and one per store, both per hour. They are
counted as the other limits are: only signed requests with a new request id,
and a request refused for its body too. A request over one is answered `429`
with `Retry-After`, gives no address and is recorded as `entry_limited`. The
person's count is kept under a keyed digest of the email (the key is derived
from `SECRET_KEY_BASE`), never the email. Opening the addresses has a limit
per network address, in periods of five minutes: an opening over it signs
nobody in and shows the login page, and the one-time address stays usable for
the rest of its minute. An IPv6 network address counts by its network (/64),
which one visitor has to themselves. Chatwoot's own limits on its login form
(five sign-ins in five minutes from one address) do not apply to this way in,
which does not use the form, and are unchanged for it. All of these are Rack::Attack rules, so
`ENABLE_RACK_ATTACK` and the allow-list apply to them as to the others.

**Logs.** The token never reaches the request log: it is taken out of the path
before anything logs it, so the log shows `GET /inclamo/entry`. The staff
member's email is filtered out of the logged parameters, and the answer, which
holds the address, is not logged. The address is served with
`Referrer-Policy: no-referrer` and `Cache-Control: no-store`. A proxy in front
of the helpdesk that writes its own access log with whole addresses would
write the token; the production stack's Caddy (`caddy reverse-proxy`) keeps no
access log. Such a token is useless after its one use or its minute.

**Reading the record.** Every request is a row of `inclamo_provisioning_events`
(see [What is kept](#what-is-kept)), with the store's domain, the request id,
the outcome and, when a user has the email, the user's id in `user_id`. Never
the email, the address or the token.

| Outcome | Meaning |
| --- | --- |
| `entry_given` | An address was given for the user in `user_id` |
| `entry_used` | An address signed the user in `user_id` in, at this time. No request id: it is the browser's visit, not a request of the app |
| `entry_not_a_user` | No user has the email (`user_id` empty), the user in `user_id` is not a member of this store's account, or Chatwoot would not let that user sign in |
| `entry_two_factor` | The user in `user_id` has, or must turn on, two-factor authentication |
| `entry_suspended` | The store's account is suspended |
| `entry_no_account` | The store has no account, or its account is being erased or was erased |
| `entry_refused` | Not the app's request (`401`), a request id used before (`409`), or a body that does not read (`422`) |
| `entry_limited` | Over a request limit (`429`) |

An `entry_given` followed within the minute by an `entry_used` with the same
user and store is a person who came in. An `entry_given` without one is an
address that was never opened, or opened too late. An address opened a second
time, or after its minute, records nothing.

```sql
SELECT created_at, shop_domain, outcome, user_id, request_id
FROM inclamo_provisioning_events
WHERE outcome LIKE 'entry\_%'
ORDER BY created_at DESC
LIMIT 50;
```

Whoever holds the shared secret can sign in as any user of any provisioned
account who has no two-factor authentication. A user who wants a wall against
that turns two-factor authentication on. Every address given is in the record
with its user.

## Signing in with Google

A user of a hosted helpdesk can sign in with Google in place of their password:
the login page then has a button "Sign in with Google". It is for people who are
users of an account already, whoever made them one, and never creates a user or
an account. The password login stays as it is.

**Setting it up.** In Google Cloud, make an OAuth client of the type "Web
application" for this helpdesk alone, with one redirect address:
`{FRONTEND_URL}/inclamo/google/callback`. Give the web process its two values,
`INCLAMO_GOOGLE_CLIENT_ID` and `INCLAMO_GOOGLE_CLIENT_SECRET`, and create the
containers anew. The helpdesk asks Google for a person's identity, email and name
(`openid email profile`) and for nothing else. Leave Chatwoot's
`GOOGLE_OAUTH_CLIENT_ID` unset: it is another setting, puts Chatwoot's own button
on the login page and offers administrators to connect a whole Google mailbox.

It is open while four things are there, asked at each request: the shared secret
(`INCLAMO_APP_PROVISIONING_SECRET`), both values of the client, and request limits
(`ENABLE_RACK_ATTACK`, on by default). While one is missing the login page is
as it was, and both addresses answer `404` like any unknown address. The command
says which one, and never a value:

```
$ bundle exec rake inclamo:sign_in:status
INCLAMO_APP_PROVISIONING_SECRET: set
INCLAMO_GOOGLE_CLIENT_ID: set
INCLAMO_GOOGLE_CLIENT_SECRET: missing
ENABLE_RACK_ATTACK: set
Sign-in with Google is closed.
```

The lines after these are of [sign-up on the website](#sign-up-on-the-website).

**When Google does not take the client.** The id or the secret is wrong, the client was
deleted, or it does not name the redirect address. Everybody who comes back from Google
is then told to try again, so one line a day goes to the operator's chat at
`ALERT_WEBHOOK_URL`, with Google's own word for the reason, and the command above ends
with the last such refusal and its time:

```
Refused at 2027-01-15T10:00:00Z, and not accepted since: Google does not take the client (invalid_client), so nobody comes in with Google. Compare INCLAMO_GOOGLE_CLIENT_ID and INCLAMO_GOOGLE_CLIENT_SECRET with the client in Google, which has to name https://helpdesk.example.com/inclamo/google/callback among its redirect addresses.
```

That line goes with the next person Google confirms. A wrong id, a deleted client and a
redirect address it does not name are most often shown by Google itself on its own page,
and the person never comes back: the helpdesk hears nothing of it, so press the button
yourself after every change.

A client with one of its two values is also named in the log when a process
starts: `[inclamo google sign-in] closed: INCLAMO_GOOGLE_CLIENT_SECRET is missing`.

**Who gets in.** The email Google names must be verified and at gmail.com, or
belong to a Google Workspace Google names. Any other address Google checked
once, perhaps years ago; such a person signs in with their password, and the
page says so in the same words whether or not a user has the address. Then:

- an email no user has, or whose user belongs to no account, is told there is no
  account, and is sent to [the sign-up page](#sign-up-on-the-website) while that is
  open. So is a person who was invited and has not answered: the
  [invitation](#adding-a-person-to-an-account) waits on;
- a user who never confirmed the email is made safe and confirmed first
  ([An email registered and never confirmed](#an-email-registered-and-never-confirmed)).
  If they are not let in after all, they are left as they were;
- a user with two-factor authentication is asked for the code on the login page,
  and has no session before;
- a user who must turn it on because an account of theirs requires it gets the
  helpdesk's page to set a password, by a link that works once, and sets the
  second factor up from there. Their old password works until they set another;
- any other user gets an ordinary session, as a staff member's entry gives one, in
  the account they last worked in. Their password, accounts and roles stay.

**One attempt** works for 15 minutes, once, and in the browser that started it. It
is kept in Redis under a digest (`INCLAMO_GOOGLE_ATTEMPT::<digest>`) and is gone
once it was used. Nothing of Google's answer is kept, not even Google's own number
of the person.

**Limit.** One network address may start 30 attempts in five minutes; one more goes
back to the login page. The address is the visitor's as Rails reads it behind your
web server: the last address of `X-Forwarded-For` that is not a private one. An
IPv6 one counts by its network (/64), which one visitor has to themselves. With
another proxy in front of the web server, such as a CDN or a load balancer,
everybody who comes through one address of that proxy shares one count; the
installation of [install.md](install.md) has no setting that tells them apart.
Like the other limits this one does not count `RACK_ATTACK_ALLOWED_IPS`.

**The log.** Each attempt that came back from Google leaves one line in the web
process's log, with the outcome and, when there is a user, the numbers of the user
and the account. No line holds an email, a name, a code, a token or a link:

```
[inclamo google sign-in] outcome: signed_in, user: 42, account: 17
```

| Outcome | Meaning |
| --- | --- |
| `signed_in` | The user has a session |
| `code_asked` | The login page asks the user for the code of their second factor |
| `password_page` | An account requires a second factor of the user, who has none: they were given the page to set a password |
| `no_account` | No user has the email, or the user belongs to no account |
| `other_mailbox` | Google does not run the mailbox: the person was told to use their password |
| `refused` | Chatwoot would not let this user sign in |
| `declined` | The person gave up on Google's page |
| `attempt_unknown` | An attempt older than 15 minutes, used already, or never started here |
| `other_browser` | The answer was opened in another browser than the one that pressed the button. A person who pressed it twice, in two tabs, can finish only the later attempt |
| `google_refused` | Google did not take the code, or the client: then the command above says so, and what to compare |
| `google_unreachable` | Google did not answer within 10 seconds |
| `answer_unreadable`, `email_unreadable` | Google's answer, or the email in it, did not read |
| `wrong_issuer`, `wrong_audience`, `wrong_nonce`, `token_expired`, `email_unverified` | The answer was not made by Google, for this client, for this attempt or in time, or the email is not verified |

`made safe, accounts left: 12` at the end of a line says that the user had never
confirmed the email, and which accounts they left; the record has a row
`user_claimed` for it, without a store or a request id.

**Turning it off.** Take the two values away and create the containers anew. People
keep their passwords and the entry from the store app. It closes
[sign-up on the website](#sign-up-on-the-website) as well.

## Sign-up on the website

A person without a Shopify store can make an account of their own on the page
`{FRONTEND_URL}/inclamo/sign-up` (behavior contract
[website-sign-up](behavior/website-sign-up/spec.md)). They name their website, in the
letters of any alphabet, or tick that [they have none](#an-account-without-a-website),
accept your terms, pass a captcha and prove who they are in one of two ways:

- **with Google**, which says who they are. No letter is sent and no password is
  asked for;
- **by e-mail**: they name their address, open the link in a letter sent there, and
  give their name, which visitors of their website see in the chat, and a password.

Then they are in [an account for that website](#an-account-for-a-website), on its
setup, which gives them the code that puts its chat on their site, or without a site the
chat's link. Whoever comes in to an account they already had sees its dashboard. The page is in English and
Ukrainian, by the visitor's browser and by their choice, and that is the language of
the letter and of the account too.

The store app is told of such an account within about a minute, as
[of every account of a website](#what-the-store-app-is-told-of-website-accounts).
Neither the person nor their visitors wait for that. While `INCLAMO_APP_URL` is not
set the accounts are made all the same, and the app hears of them once it is.

**It is closed until you open it.** Each way has a switch of its own, opens and
closes without the other, and stays closed while one of its settings is missing.
The page offers the ways that are open. The addresses of a closed way
(`/inclamo/sign-up/google`; `/inclamo/sign-up/email` and
`/inclamo/sign-up/confirm`) answer `404` like any unknown address, and so does
`/inclamo/sign-up` itself while both are closed; no page links to it then. Set for
the web and the worker processes, and create the containers anew:

| Setting | What it is |
| --- | --- |
| `INCLAMO_SIGNUP_GOOGLE` | The switch of the way with Google: `true` and nothing else opens it. It also needs what [signing in with Google](#signing-in-with-google) does |
| `INCLAMO_SIGNUP_EMAIL` | The switch of the way by e-mail: `true` and nothing else opens it. It also needs the shared secret (`INCLAMO_APP_PROVISIONING_SECRET`), request limits (`ENABLE_RACK_ATTACK`, on by default) and the two of mail below, and no Google client |
| `SMTP_ADDRESS`, `MAILER_SENDER_EMAIL` | The mail server and the sender of all the installation's mail ([install.md](install.md)). A sender that is no address counts as missing |
| `INCLAMO_SIGNUP_CAPTCHA_SITE_KEY`, `INCLAMO_SIGNUP_CAPTCHA_SECRET` | The two keys of an [hCaptcha](https://www.hcaptcha.com/) site made for this helpdesk's domain. Chatwoot's `HCAPTCHA_SITE_KEY` and `HCAPTCHA_SERVER_KEY` are other settings |
| `INCLAMO_SIGNUP_TERMS_URL`, `INCLAMO_SIGNUP_PRIVACY_URL` | The addresses of your terms and your privacy policy, `https://...`. One that is not a web address counts as missing. The chat of an account for a website links to the policy too when [its link](website-widget.md#the-chats-own-link) opens it, also while sign-up is closed, and says there that the installation, [by its name](install.md#the-name-of-the-instance), processes the messages: give it the name your policy has |
| `INCLAMO_SIGNUP_TERMS_URL_UK`, `INCLAMO_SIGNUP_PRIVACY_URL_UK` | The same two in Ukrainian, when you have them: whoever reads the sign-up page, a letter's page or such a chat in Ukrainian gets these. Unset, or no web address, they get the two above, which sign-up needs in any case. The version below is one for all languages |
| `INCLAMO_SIGNUP_TERMS_VERSION` | The version of those terms, such as `2026-01`. It is kept with each account. Change it together with the terms: a page opened before shows itself again and asks for the tick anew, and the page of a letter for its button |
| `INCLAMO_SIGNUP_DAILY_LIMIT` | Accounts people may make in a day (UTC), both ways together, 50 when unset |
| `INCLAMO_SIGNUP_DAILY_LETTERS` | Letters people may ask for in a day (UTC), all mailboxes together, 100 when unset |
| `INCLAMO_SIGNUP_ADDRESS_LIMIT` | Attempts from one network address in half an hour, both ways together, 5 when unset |
| `INCLAMO_SIGNUP_AI_TICKETS`, `INCLAMO_SIGNUP_AI_VOICE_MINUTES` | What the page says a new account gets of the AI for free in a month: the conversations it answers and the minutes it speaks in the chat on the website. Two whole numbers above zero, such as `50` and `30`; anything else counts as missing. Unset by default |

The worker sends the letters, and sends none while the way by e-mail is not open
for it as well: give both processes the same values, as the installation of
[install.md](install.md) does.

`bundle exec rake inclamo:sign_in:status` answers, after the lines of signing in
with Google, which of them is missing and never a value, and whether the backup
and the restore test of [the health page](install.md#health-and-alarm) are good.
Those two close nothing; have both good before you open. Nor do the lines after them,
which say whether answers from the chat [go by e-mail](install.md#mail) and whether the
page has both numbers of the free AI. When Google or hCaptcha did not take what is set,
the last lines say when, and what to compare:

```
INCLAMO_SIGNUP_GOOGLE: set
INCLAMO_SIGNUP_CAPTCHA_SITE_KEY: set
INCLAMO_SIGNUP_CAPTCHA_SECRET: missing
INCLAMO_SIGNUP_TERMS_URL: set
INCLAMO_SIGNUP_TERMS_VERSION: set
INCLAMO_SIGNUP_PRIVACY_URL: set
Website sign-up with Google is closed.
INCLAMO_SIGNUP_EMAIL: missing
SMTP_ADDRESS: set
MAILER_SENDER_EMAIL: set
Website sign-up by e-mail is closed.
Health check backup: good
Health check restore_test: failing
MAILER_INBOUND_EMAIL_DOMAIN: missing, so answers in the chat are not sent by e-mail
INCLAMO_SIGNUP_AI_TICKETS: set
INCLAMO_SIGNUP_AI_VOICE_MINUTES: missing, so the page does not say what the free AI gives
Refused at 2027-01-15T10:00:00Z, and not accepted since: hCaptcha does not take the captcha's keys (invalid-input-secret), so nobody can sign up. Compare INCLAMO_SIGNUP_CAPTCHA_SITE_KEY and INCLAMO_SIGNUP_CAPTCHA_SECRET with the site key and the secret in hCaptcha.
```

The last line is there from such a refusal to the next captcha hCaptcha confirms. It is
posted to the operator's chat too, once a day: the page only tells people to try again.

A way that is switched on and stays closed is also named in the log when a
process starts: `[inclamo sign-up] closed, missing: INCLAMO_SIGNUP_CAPTCHA_SECRET`
for the one with Google, `[inclamo sign-up] by e-mail closed, missing: SMTP_ADDRESS`
for the one by e-mail.

**What the page says of the free AI.** With both numbers set, one line more stands under
"Free for up to 5 people. No card needed.", in the page's language: "Every month: up to 50
conversations answered by AI and up to 30 minutes of AI voice in the chat on your website."
Without one of them the page says nothing of the AI, and when the other is set the log
says so at the start of a process: `[inclamo sign-up] the page does not say what the free
AI gives, missing: INCLAMO_SIGNUP_AI_VOICE_MINUTES`. The numbers are your promise and
limit nothing here. What an account really has is the store app's to say (`allowance` in
[its answer](app-website-account.md#10-the-articles-the-move-of-a-site-and-the-agent)):
set the same here, and change them together. Promise minutes only while new accounts
[may offer voice](website-widget.md#before-voice-opens).

**Chatwoot's own sign-up is another one** and stays closed on a hosted
installation: with `INCLAMO_APP_PROVISIONING_SECRET` set, `/api/v1/accounts`, `/auth`
and Chatwoot's way through Google make nobody, whatever `ENABLE_ACCOUNT_SIGNUP` says
in the environment or in the super admin console.

**Who gets an account with Google.** Google has to name a verified address at
gmail.com or one of a Google Workspace. For any other address nothing is made, and
the page says which ones it takes. Then:

- a person with an account of their own, made by the store app, here or by the
  operator, is signed in to it, and nothing is made or changed;
- a person who joined other accounts by an invitation, or is in none, gets one of
  their own and keeps their places elsewhere. An invitation they have not answered
  waits on. One who never confirmed the email is made safe first
  ([below](#an-email-registered-and-never-confirmed));
- a throw-away address, and one of a domain in `BLOCKED_EMAIL_DOMAINS`, gets none;
- a user with a second factor, or who has to set one, is led there as from the
  login page, and is in their own account after it.

**Who gets an account by e-mail.** Any address will do but a throw-away one and one
of a blocked domain, and the page refuses those at once. To everybody else it says
the same, that a letter was sent, whether or not anybody here has the address; what
the letter says is for the owner of the mailbox alone:

- a person with an account of their own gets the address of the login page, and nothing
  that makes or changes anything;
- a user who has confirmed the address and has none, such as an invited colleague or one
  whose account you deleted, gets a link that makes one, and the word that they sign in
  the same way as now;
- anybody else gets such a link too. So does a person who was invited here and has not
  answered: whoever invited them does not keep them from an account of their own.

A link works for 24 hours, which the letter to a new person says, and once.

Until the link is used there is no user, no account and nothing in the database,
only what the person gave, in Redis. Opening it makes nothing, so a mail service
that opens links by itself does no harm. The page it opens names the website and the
e-mail, asks for a name and a password, and says with links to both that its button
accepts the terms and the privacy policy. Whoever asked for the letter may have been
somebody else, so it is this press that counts: the record has its moment and the
version that page showed. With a name and a password the helpdesk takes, the account is
made and the person is in it; a user nobody had confirmed is made safe first
([below](#an-email-registered-and-never-confirmed)) and then gets that name and that
password.

A user who has confirmed the address is asked for neither: the page has the website, the
e-mail, the terms and the button. The button makes the account and gives no session, and
their name, password and second factor stay as they are. They are sent to the login page,
which says in the language they signed up in that the account is ready and that they sign
in with the password they have; "Forgot your password?" stands there. So is a person who
got an account of their own in the meantime, such as by the store app, for whom nothing is
made, and one whom an account they are in asks for a second factor. Once they are signed
in, an account made just now opens on its setup.

**What visitors see.** The name a person gives, or Google names, stands under their
answers in the chat. It is never their e-mail: where there is no name, or the e-mail
stands for it, it is the part before the @. They change it in their profile.

**One mailbox has one website account.** `name+shop@example.com` is taken for
`name@example.com`, at any mail service, dots in a name at gmail.com count for nothing,
and googlemail.com is gmail.com. A mailbox that has a website account gets no second one
under another spelling: by e-mail the letter is the one of a person who has an account,
and with Google the person is signed in to the account the mailbox has. Accounts of the
store app and invited people are not compared this way.

While the page is open, the login page has a link to it, and "Sign in with Google"
sends a person without an account there.

**Limits.** An attempt over the address's limit is answered with the page, the
minutes to wait and `429`; an attempt the page turned back counts as well. The page of
a letter has a limit of its own, answered the same way: 20 passwords from one address
in 5 minutes. The address is read, and an IPv6 one counted by its network, as for
[signing in with Google](#signing-in-with-google).

One mailbox gets at most 3 letters in an hour, whoever asks for them and however it is
spelled; the page says the same when none goes for that reason. All mailboxes together
get no more in a day than the day's letters: a letter counts when the page takes the
request for it. When they are asked for, or the day's accounts are made, the page tells
the next person to come back tomorrow, whoever has the e-mail, and sends no letter. A
way that is not out of its number goes on: with the day's letters gone people still
sign up with Google.

For each of the two numbers one line goes to the operator's chat at
`ALERT_WEBHOOK_URL`, once that day. A link opened on a day whose accounts are made
still works the next, while its 24 hours last. Accounts the operator makes do not
count, and nobody who has an account is kept from signing in. Every such line is in
the log too, also without a webhook:

```
[inclamo alarm] website_sign_up_day: Website sign-up on helpdesk.example.com: 50 accounts were made today (UTC), and nobody else can sign up until tomorrow. INCLAMO_SIGNUP_DAILY_LIMIT is the number. (posted)
[inclamo alarm] website_sign_up_letters_day: Website sign-up on helpdesk.example.com: 100 letters were asked for today (UTC), and nobody else can sign up by e-mail until tomorrow. INCLAMO_SIGNUP_DAILY_LETTERS is the number. (posted)
```

The day's letters are few on purpose. A stranger who makes the helpdesk write to many
mailboxes costs your sender its good name with mail services, and every other letter
of the helpdesk needs it.

The end of the line says what became of the post: `posted`, `posted_before`,
`not_posted` (the next time it is tried again) or `no_webhook`.

**A letter that does not go.** A letter the mail server does not take is sent again
after 1, 4, 10, 20 and 25 minutes, an hour in all; one it refuses for good, such as
for an address that does not exist, is not. Either way one line then goes to the
operator's chat, at most once an hour, with the kind of the failure and the server's
number, and neither the address nor the link:

```
[inclamo alarm] website_sign_up_letter: Website sign-up on helpdesk.example.com: the mail server did not take a letter (Net::SMTPAuthenticationError 535), so a person waits for a link that does not come. If more follow, look at the mail settings: SMTP_ADDRESS, MAILER_SENDER_EMAIL and those beside them. (posted)
```

A single one with `Net::SMTPFatalError 550` is most often somebody who mistyped their
own address. The line is in the worker's log too. Before you open this way, ask for a
letter yourself, to a mailbox at Gmail and to one at another service, and see that it
does not land in spam.

**The log.** One line for each attempt the page turned back, each one that came back
from Google, each letter asked for, what became of it, and each press on a letter's
page, with the numbers of the user and the account when there are any, and nothing
that says who it was. The lines of the letters are the worker's, the others the web
process's. A link's secret is taken out of the path before anything logs it: the log
shows `GET /inclamo/sign-up/confirm`. Nor does a line hold a digest of the e-mail, by
which Gravatar names people's pictures: the helpdesk asks it nothing about people who
signed up here, and keeps the address it asks about others out of the log.

```
[inclamo sign-up] outcome: signed_in, user: 42, account: 17, account made
```

| Outcome | Meaning |
| --- | --- |
| `signed_in` | The person has a session. With `account made`, the account is new |
| `code_asked`, `password_page` | As in the table above; `account made` says whether the account is new |
| `website_unreadable`, `terms_missing`, `terms_changed` | What the person entered: not a website, no tick, or a page, also that of a letter, with another version of the terms |
| `captcha_missing`, `captcha_refused` | There was no answer to the captcha, or hCaptcha did not confirm it |
| `captcha_keys_wrong` | hCaptcha does not take the keys, so nobody can sign up: the status command above says what to compare |
| `captcha_unreachable`, `captcha_unreadable` | hCaptcha did not answer within 5 seconds, or not in a way that reads |
| `too_many_attempts` | Over the limit of one network address, for attempts or for the passwords sent from a letter's page |
| `form_unknown` | The form was not of a page this browser had opened, or was left open too long |
| `email_unreadable` | What the person entered is not an e-mail address, or, of one who came back from Google, as in the table above |
| `letter_asked` | The page said that a letter was sent. One of the next seven follows in the worker's log, or `closed`, or `too_many_today` when the last of the day's accounts was made in between |
| `letter_to_new` | The mail server took the letter with the link |
| `letter_to_user` | The mail server took the letter with the link for a user who has no account of their own |
| `letter_to_known` | The mail server took the letter for a person who has an account of their own |
| `letters_limited` | That mailbox had its 3 letters in this hour, and none was sent |
| `letter_refused` | The mail server refused the letter for good |
| `letter_not_sent` | The mail server did not take it for an hour |
| `letter_too_late` | The request was more than 24 hours old when its turn came |
| `name_missing` | No name was given; the link still works |
| `password_refused` | The helpdesk does not take the password; the page said what it lacks, and the link still works |
| `asked_to_sign_in` | The account is made for a user who had none: they were sent to the login page to sign in with the password they have |
| `known` | The person got an account of their own, or their mailbox a website account, after the letter: they were sent to the login page |
| `second_factor` | The account is made, and an account the person is in requires a second factor: they were sent to the login page to set it up |
| `link_used` | A link that was used, such as by a second press of the button: the person was sent to the login page |
| `link_too_old` | A link older than 24 hours, or none of ours |
| `other_mailbox` | Google does not run the mailbox |
| `throw_away` | A throw-away address or a blocked domain |
| `too_many_today` | The day's accounts are made |
| `too_many_letters` | The day's letters are asked for |
| `refused` | Chatwoot would not let this user sign in |
| `closed` | Sign-up was closed while the person was at Google, or while their letter waited |
| `not_made` | Making the account failed and nothing of it is left. The line `[inclamo] website account not made: ...` before it names the error's class |

The other outcomes are those of the table above, such as `declined`. An attempt with
Google that is older than 15 minutes, or was used already, is no longer known as one
of this page: its line is the login's, `attempt_unknown`.

**Turning it off.** Take `INCLAMO_SIGNUP_GOOGLE` or `INCLAMO_SIGNUP_EMAIL` away, or
both, and create the containers anew. The accounts stay, and their people sign in as
before, with Google or with the password they chose. The links of letters sent before
answer `404` while the way by e-mail is closed. Take the Google client away as well
only when those who came with Google have passwords: most of them never set one, and
"Forgot your password?" sends them a letter.

## An email registered and never confirmed

Where Chatwoot's own sign-up is open, anybody can register an email that is
not theirs. On a hosted installation it is closed, but may have been open before
it became one. The user it makes waits, unconfirmed, with a password its maker
knows, and on an installation without pages (`CW_API_ONLY_SERVER`) also with a
session and an API key. When the store app then names that email, which Shopify
verified, for a store's account or for an entry, the helpdesk first makes the
user safe, in the same transaction. A request
[that sets up no password](#a-request-that-sets-up-no-password) is the
exception and leaves the user as they are. Making the user safe means that:

- the password becomes a random one nobody knows, every session ends, and the
  API key and the key of live updates are replaced;
- push subscriptions, the second factor and a pending change of email are
  removed, and every confirmation or password letter sent before stops working;
- the user is confirmed, without a letter, and gets the name the app gives, or the
  part of the email before the @ when it gives none (an entry changes no name);
- the user leaves every account that is no store's and to which nobody added
  them, such as the one the registration made. The account stays, with whoever
  else is in it. Accounts somebody added them to keep them.

The answer to the store's `PUT` then carries a password link, as for a person
the helpdesk has just created. An agent
[added before people were asked first](#adding-a-person-to-an-account) who never
opened Chatwoot's letter is such a user too: the letter stops working once they came
in from the app or were named by it, other than in a request that sets up no
password. A confirmed user is never touched.

Each time is a row `user_claimed` of `inclamo_provisioning_events`, with the
user, the store's account and the request id, next to the row of the request
itself. The accounts the user left are in the web process's log, by number:

```
[inclamo provisioning] unconfirmed user 42 made safe for account 17, accounts left: 12
```

A row without a store and a request id is of
[an account for a website](#an-account-for-a-website), made for such a user by the
task or on the sign-up page.

Next to `created` there is nothing more to do: the user had no place in the
store's account before. Next to `existed`, `restored` or `entry_given` they may
have had one, with whatever sign-in they held then. If they were its
administrator, look through what was made there: the account's webhooks, agent
bots and integrations, API inboxes with a webhook address, and the people that
user invited:

```sql
SELECT user_id, role, created_at FROM account_users WHERE account_id = 17 AND inviter_id = 42;
```

A dashboard open at that moment with an earlier session is refused its next
request. A request it has under way is answered `409`: it shows nothing, and
changes nothing of the user's sign-in. What else it was making at that moment
stays, so a webhook, say, can be a second younger than the `user_claimed` row.
A live connection the dashboard already had to an account of the user is not
cut: it can go on showing that account's changes to contacts until it drops or
the web process restarts.

A person you added by hand to an account that is no store's, before they
confirmed their email, leaves it as well: add them again.

[Signing in with Google](#signing-in-with-google) makes such a user safe in the
same way, on Google's word for the mailbox. Its row has no store and no request
id.

```sql
SELECT created_at, shop_domain, account_id, user_id, request_id
FROM inclamo_provisioning_events
WHERE outcome = 'user_claimed'
ORDER BY created_at DESC
LIMIT 50;
```

## What is kept

- `inclamo_provisioned_accounts`: one row per store, with its account, which
  of the account's inboxes is the storefront chat (empty once the team deletes
  that inbox), whether the app is installed (`active`) or was removed
  (`suspended`), and the app's address for the store's key requests when the
  app's latest request that gave one named it (`store_access_url`; every later
  request that gives one replaces it), and the storefront's address last named
  by the app or read from Shopify (`storefront_url`; see
  [The address of the storefront chat](#the-address-of-the-storefront-chat)).
  Suspension itself is Chatwoot's account status, as the super admin console
  shows it; nothing of a suspended account is deleted.
- `inclamo_provisioning_events`: one row per request and removal notice, with
  the time, the store's domain, the request id and the outcome (`created`,
  `existed`, `restored`, `suspended`, `none`, `refused`, `limited`;
  `user_claimed`, one row more, with the user and the account, when the
  request met [a user who never confirmed the email](#an-email-registered-and-never-confirmed);
  for the storefront chat's request `chat_created`, `chat_existed`,
  `chat_address_changed` (the inbox existed and took the address the request
  named), `chat_refused`; for the erasure request `erasure_scheduled`, `erasing`,
  `erased`, `none` or `refused`; `erasure_cancelled` when a scheduled erasure
  is withdrawn, with the request id of the `PUT` that restored the account, or
  without one when the daily run finds the account made active by hand; and
  `erased`, without a request id, when an erasure is completed; for the
  requests about one shopper `shopper_ticket_made`, `shopper_ticket_found` (a
  repetition answered from the ticket there is), `shopper_none`,
  `data_request_made`, `data_request_found`, `data_request_none` or `refused`,
  and, without a request id, `shopper_deleted`, `shopper_held`,
  `shopper_hold_lifted` and `data_request_answered` when a ticket is acted
  on). The
  helpdesk's own requests for a store key are recorded here too, with the
  account: `key_granted`, `key_refused:<the app's code>`
  (`store_not_installed`, `account_mismatch`, `store_unavailable`,
  `unauthorized`, `rate_limited`, ...), `key_no_answer`, and
  `key_invalid:<why>` for a key that was not taken (`other_store`,
  `short_life`, `unreadable`). So is each request that
  [tells the app of a website account](#what-the-store-app-is-told-of-website-accounts),
  with the account while it exists: `notice_active`, `notice_suspended` or
  `notice_erased` when the app confirmed it, `notice_refused:<the app's code>`,
  `notice_no_answer`, and `notice_invalid:<why>` for a success that confirms
  nothing (`unreadable`, `other_account`, `other_state`, `redirect`). The app's
  answers with [the pages of a site](#the-help-center-of-an-account-for-a-website)
  are `site_pages_taken`, `site_pages_unreadable` (the app could not read the site),
  `site_pages_existed` (answered before) and `site_pages_refused`, with the account
  too. It never
  holds an email, a name, a signature, a password link, a website
  token or a key. Rows older than 90
  days are removed once a day by `Inclamo::ProvisioningEventsCleanupJob`, on
  the `scheduled_jobs` queue of the normal Sidekiq schedule.
- `inclamo_website_accounts`: one row per account that belongs to a website,
  with the user it was made for, the way (`operator` for the task above, `google`
  or `email` for the sign-up page), the
  account's language at that moment, the version and the time of the terms the
  person accepted (empty for `operator`) and the time it was made. It holds no
  email, no name and no network address, but a digest of the person's mailbox
  (`mailbox_digest`), by which another spelling of it is known; the key is derived
  from `SECRET_KEY_BASE`. It is deleted with its account, whichever way that goes;
  when the user is deleted it stays without them and without the digest.
- `inclamo_site_moves`: one row per website account, with its own help center, when
  and by whom its site was last asked to be moved into articles, and what came of it:
  the site's host, how many pages became what, and the paths and titles of up to 100
  pages that were left out. `inclamo_site_articles`: one row per page of a site that
  was made an article, with the host, the path, the article and a digest of what was
  written; when the article is deleted the row stays without it. Both are deleted
  with the account. The texts themselves are in Chatwoot's `articles` alone.
- `inclamo_website_account_notices`: one row per website account, with what the
  store app confirmed of it: the account's id and creation time, the state, a
  digest of the site's address, the wish and the moments the articles changed at, the
  request under way, and when to try again. It
  outlives its account, so that the app can be told of the erasure, and is
  deleted once the app confirmed that, or answered that it has erased the account
  already.
- For a sign-up by e-mail, in Redis and for 24 hours at most from the request: the
  e-mail, the website, the language and the time of the request, first
  under a random name (`INCLAMO_SIGN_UP_LETTER::<name>`) until the letter is sent,
  then under a digest of the link's secret (`INCLAMO_SIGN_UP_LINK::<digest>`). Of a
  link that was used only that and the language are left. The letters a mailbox got are
  counted for an hour under its digest (`INCLAMO_SIGN_UP_LETTERS::<digest>::<number>`),
  and those of a day under the day (`INCLAMO_SIGN_UP_DAY_LETTERS::<day>`).
- `inclamo_invitations`: one row per account and person who was
  [invited](#adding-a-person-to-an-account): the email, the name the administrator
  typed, the role and the availability the person would have, the inviter, the time,
  that of the letter, who said yes, and a random number that does not open the link by
  itself. It is deleted within a day after its 7 days, when it is withdrawn, when the
  person leaves the account, and with the account, the inviter or the user of the email.
  It stays when that user is deleted because the last account they had removed them, or
  with the erasure of a store whose account was their only one: it holds an address that
  the account which invites typed itself, and nothing of the store's.
  The time of each account's last letter to a mailbox, gone or to come, is in Redis for 7
  days under the mailbox's digest (`INCLAMO_INVITATION_LETTERS::<digest>`).
- For an hour, that a mailbox got a letter to
  [a person's new address](#a-persons-e-mail-address), in Redis under the mailbox's digest
  (`INCLAMO_NEW_ADDRESS_LETTERS::<digest>::<number>`).
- For an account that has a number of [letters](#letters-per-account), how many of each
  kind it sent, in Redis for a day
  (`INCLAMO_ACCOUNT_LETTERS::<account>::<day>`); for an hour, that a visitor asked for
  the transcript of a conversation (`INCLAMO_VISITOR_TRANSCRIPT::<conversation>`); and
  until the day ends, that a note in a conversation said that an answer was not sent
  (`INCLAMO_ACCOUNT_LETTERS_TOLD::<conversation>`). For a week after a visitor of its
  website chat last wrote, a digest of the network they wrote from
  (`INCLAMO_VISITOR_NETWORK::<conversation>`), and for a day digests of the addresses
  that letters to visitors of that network were meant for
  (`INCLAMO_NETWORK_ADDRESSES::<account>::<digest>::<day>`); the key of the digests is
  derived from `SECRET_KEY_BASE`.
- Request ids and their answers for ten minutes, in Redis. This is the only
  place a password link is held, and only for those ten minutes: a stored
  answer is never written to a log or to the record above.
- For a staff member's entry, the outcomes of
  [its table](#a-staff-members-entry-from-the-app) in
  `inclamo_provisioning_events`, with the user found in `user_id` (emptied
  when that user is deleted). Its request ids are kept for ten minutes with no
  answer, and each one-time address for its 60 seconds in Redis, under a
  digest of its token (`INCLAMO_ENTRY::<digest>`), with the user, the account
  and the store it was made for; using it deletes it.
- For [signing in with Google](#signing-in-with-google), each attempt for its 15
  minutes in Redis, with nothing about the person. An attempt of the
  [sign-up page](#sign-up-on-the-website) also holds the website, the language and
  the version and time of the terms the person gave there, until it comes back or
  its 15 minutes end.
- When hCaptcha or Google did not take what is set for it, the service's word for the
  reason and the time (`INCLAMO_REFUSED_SETTINGS::<service>`), in Redis until it takes it.
- For the operator's chat, that a line was posted, by the name of its reason
  (`INCLAMO_OPERATOR_ALARM::<reason>`), in Redis until it may be posted again.

The request log shows the addresses with the store's domain in the path.
The person's email and name and the password link are filtered out of it.

The password link in an answer is a Devise reset link. It works once and for
the installation's `reset_password_within` (6 hours in Chatwoot v4.19.1), or
until a later answer carries a newer one; a request
[that sets up no password](#a-request-that-sets-up-no-password) leaves it
working. The helpdesk sends no letter when it creates an account this way.

## Turning it off

Unset `INCLAMO_APP_PROVISIONING_SECRET` and restart: the addresses are gone
and the app's requests are answered `404`. Accounts created through it stay as
ordinary accounts, and their rows stay for the day it is turned on again.
[Signing in with Google](#signing-in-with-google) and the
[sign-up page](#sign-up-on-the-website) are closed with it, whatever their own
settings say. So are the links of
[invitations that wait](#adding-a-person-to-an-account), which the page of the agents
lists no more: from then on an administrator who adds a user makes them a member at
once. The letter to [a person's new address](#a-persons-e-mail-address) is Chatwoot's own
again. And no account has a limit of [letters](#letters-per-account) any more.

Without the secret, or without any address of the app, the store connections
made through the app can no longer be renewed: each keeps working until its key
ends, then shows the store's data as unavailable. The app is told nothing of
website accounts either; while there are any, a line in the operator's chat says
so once a day, and when both settings are back the job catches up.

Erasures Shopify asked for and the helpdesk already scheduled are still
carried out on their dates by the daily run.
