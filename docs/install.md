# Installing and running an instance

For the operator of one production instance of the helpdesk on one machine:
how to install it from the published image, what the first visit does, where
mail, attachments and backups go, how to restore, upgrade and roll back, how
its health is watched, and what to check on every new machine.

Everything here is done by the scripts in `deploy/`. They are run as root, on
the machine, from a checkout of this repository at the release you install.
The behavior they keep is written down in
[the behavior contract](behavior/instance-installation/spec.md), and the
install tests (`e2e/install-run.sh`) run every scenario of it against a
throwaway instance.

| Script | What it does |
| --- | --- |
| `deploy/harden.sh` | closes the machine: ssh keys only, firewall, security updates, bounded logs |
| `deploy/install.sh` | installs the instance, once |
| `deploy/backup.sh` | backs up off the machine; run every night by a timer |
| `deploy/restore-test.sh` | proves a restore on a throwaway stack; run every month by a timer and after an upgrade |
| `deploy/restore.sh` | rebuilds the instance on an empty machine from a backup and the restore key |
| `deploy/upgrade.sh <tag>` | moves the instance to another release, and back when it fails |

## The machine

- Debian or Ubuntu with systemd, Docker Engine and the Compose plugin
  (`docker compose version` answers). `deploy/harden.sh` knows `apt-get` only.
- A public address, and a domain whose DNS record points at it **before** the
  install: the install compares them and asks for no certificate otherwise.
- Ports 80 and 443 free. Nothing else of the stack is published: the database
  and Redis are reachable from inside the stack only.
- A user that signs in with an ssh key and may use `sudo`.
- `age` and `curl`; the install installs them with `apt-get` when they are
  missing.
- Size: not recommended here yet. The smallest machine that runs the stack
  comfortably is measured on the first instance and will be written here. The
  restore test starts a second, throwaway database beside the running one, so
  leave room for the database twice. The health page fails when less than 15 %
  of the disk that holds Docker's data is free.

One machine is one point of failure: what protects the data is the nightly
backup (at most a day is lost) and the restore, not the machine.

## What you need before you start

| What | Why | Given to the install as |
| --- | --- | --- |
| The domain | the address of the instance | `--domain` |
| An SMTP account and a sender address | invitations, password resets, notifications | `SMTP_ADDRESS`, `SMTP_PORT`, `MAILER_SENDER_EMAIL`, and as the server needs `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_AUTHENTICATION`, `SMTP_DOMAIN`, `SMTP_ENABLE_STARTTLS_AUTO`, `SMTP_OPENSSL_VERIFY_MODE`, `SMTP_SSL`, `SMTP_TLS`; optionally `MAILER_INBOUND_EMAIL_DOMAIN`, for [answers from the chat](#mail) |
| A mailbox you can read | the install sends a test message there | `--mail-to` |
| A bucket for backups on S3-compatible storage, in another region than the machine | nightly backups | `BACKUP_S3_ENDPOINT`, `BACKUP_S3_REGION`, `BACKUP_S3_BUCKET`, `BACKUP_S3_ACCESS_KEY_ID`, `BACKUP_S3_SECRET_ACCESS_KEY`, optionally `BACKUP_S3_PREFIX` (default `helpdesk`) and `BACKUP_S3_FORCE_PATH_STYLE` |
| A restore key | only its holder can read a backup | `BACKUP_AGE_RECIPIENT` (the public half) |
| An incoming webhook of your chat | failed backups, restore tests and upgrades are posted there, and what the helpdesk itself needs you to look at | `ALERT_WEBHOOK_URL` |
| Where attachments live | see [Attachments](#attachments) | `ACTIVE_STORAGE_SERVICE` and, for object storage, `STORAGE_BUCKET_NAME`, `STORAGE_ACCESS_KEY_ID`, `STORAGE_SECRET_ACCESS_KEY`, `STORAGE_REGION`, `STORAGE_ENDPOINT`, optionally `STORAGE_FORCE_PATH_STYLE` |

`deploy/env.template` lists every variable with a comment.

### The restore key

Backups are encrypted with [`age`](https://age-encryption.org) to a public
key. Make the pair on your own computer, never on the machine:

```sh
age-keygen -o helpdesk-restore-key.txt
```

It prints the public key (`age1...`): that is `BACKUP_AGE_RECIPIENT`. The file
is the restore key. Keep it and a second copy outside the machine. Without it
no backup can be read, the environment file with the instance's secrets
included: the store connection could be made again, the conversations could
not. The machine never needs it except during a restore.

## Close the machine

```sh
sudo deploy/harden.sh
```

Run it before the install, from the session of a user that signs in with an
ssh key and may use `sudo`; it refuses when there is no such user, because
afterwards root and passwords cannot sign in. It leaves the machine with:

- ssh by key only, no root login;
- a firewall that lets in ports 22, 80 and 443 and nothing else;
- security updates installed automatically;
- every container's log bounded (10 MB a file, 5 files). The stack sets the
  same limits itself.

Docker publishes ports past the firewall, which is why the stack publishes 80
and 443 only. The script can be run again; it changes nothing that is already
as it should be. [The checklist](#checklist-for-each-new-machine) shows what
it cannot show from inside.

## Install

Check out the release and run the install with what you collected above. Give
the settings as environment variables of the names in the table; a secret that
is not in the environment is asked for without echo.

```sh
git clone --branch v<version> https://github.com/aceverseco/inclamo-helpdesk.git /opt/inclamo-helpdesk
cd /opt/inclamo-helpdesk

sudo SMTP_ADDRESS=smtp.example.com SMTP_PORT=587 SMTP_USERNAME=helpdesk \
     MAILER_SENDER_EMAIL='Example Support <support@example.com>' \
     BACKUP_S3_ENDPOINT=https://s3.example.net BACKUP_S3_REGION=eu-west \
     BACKUP_S3_BUCKET=example-helpdesk-backups BACKUP_S3_ACCESS_KEY_ID=... \
     BACKUP_AGE_RECIPIENT=age1... \
     ALERT_WEBHOOK_URL=https://chat.example.com/hooks/... \
     ACTIVE_STORAGE_SERVICE=local \
     deploy/install.sh --domain support.example.com --mail-to you@example.com
```

Keep the checkout where it is: the timers run the scripts from it.

What the install does, in this order:

1. checks that the domain resolves to an address of this machine, and stops,
   naming the address it resolves to, when it does not; no certificate has
   been asked for at that point;
2. uploads a test object to the backup target, and stops with the target's
   answer when the target refuses it;
3. pulls the image of the release and pins it by tag and digest;
4. draws the instance's secrets (the Rails secret, the three Active Record
   encryption keys, the database and Redis passwords) and writes
   `/etc/inclamo-helpdesk/helpdesk.env`, readable by root only. No secret is
   printed, by the install or by the containers;
5. prepares the database once (Chatwoot's schema and migrations and the
   overlay's), before the helpdesk starts;
6. sends the test message through your SMTP server, and stops with the
   server's answer when it is refused;
7. starts the helpdesk, its workers and the web server, which obtains the
   certificate and redirects HTTP to HTTPS;
8. installs the two timers, writes a first backup, runs a first restore test,
   and waits until the health page answers 200.

It does not finish when mail or backups would fail silently: without an SMTP
server, with one that refuses the test message, or with a backup target that
cannot be written, it stops and names what failed. A run that stops removes
what it made, so you can run it again.

It installs once. On a machine that has `/etc/inclamo-helpdesk/helpdesk.env`
it stops and changes nothing: the secrets in that file are the only key to
what the database holds, and they are never drawn twice.

The instance runs the published image and nothing else: no source is mounted
into its containers, and nothing is built on the machine.

## First run

Open `https://<domain>`. The first visit shows the onboarding page, which asks
for the name, company, email and password of the first administrator and
creates that administrator, with access to the installation's super-admin
console, and the first account. Do it right after the install: until then,
whoever opens the address first becomes the administrator.

After that the onboarding page is gone (it leads to the sign-in page), and
nobody can create an account by signing up, unless you open the
[sign-up page](app-provisioning-setup.md#sign-up-on-the-website) of a helpdesk that works
with a store app: further people are invited by an administrator.

### The name of the instance

A new instance is called Inclamo. The name stands in the browser's tab and, as "Powered
by", under the website chat and under a satisfaction survey. The page that
[the link of a website account's chat](website-widget.md#the-chats-own-link) opens also
tells visitors that the company of this name processes their messages for the business.
If that is not who runs your instance, give it your own name before visitors open a
chat, and before you open the [sign-up page](app-provisioning-setup.md#sign-up-on-the-website):
the name your privacy policy has. The console does not list the setting, so it takes one
command, after which the console lists it as `INSTALLATION_NAME`:

```sh
sudo docker compose -p inclamo-helpdesk --env-file /etc/inclamo-helpdesk/helpdesk.env \
  -f deploy/docker-compose.yaml exec rails bundle exec rails runner \
  'InstallationConfig.find_by!(name: "INSTALLATION_NAME").update!(value: "Example Support", locked: false)'
```

It counts from the next page load, and no upgrade changes it. On these pages an instance
without a name, or with Chatwoot's default one, is called Inclamo too.

### The mark under the chat

"Powered by" under the website chat and under a satisfaction survey leads to the
instance's own address, `https://<domain>`. That is written once, when the install
makes the database. To lead people to another page of yours, such as your website,
open `https://<domain>/super_admin/installation_configs` as the first administrator and
change `WIDGET_BRAND_URL`. It counts from the next page load, and no upgrade changes it.

An instance made by an earlier release keeps the address it has, and its console does
not list the setting. Name yours with one command, after which the console lists it:

```sh
sudo docker compose -p inclamo-helpdesk --env-file /etc/inclamo-helpdesk/helpdesk.env \
  -f deploy/docker-compose.yaml exec rails bundle exec rails runner \
  'InstallationConfig.find_by!(name: "WIDGET_BRAND_URL").update!(value: "https://example.com", locked: false)'
```

## Mail

The instance sends all its mail (invitations, password resets, notifications)
through the SMTP server you gave, from `MAILER_SENDER_EMAIL`, with links to
`https://<domain>`. There is no fallback: this is why the install insists on
a working server. What an account sends from its conversations leaves from its own
support address when it has one, as in Chatwoot, unless the account
[belongs to a website](app-provisioning-setup.md#letters-per-account). The install's
test message proves that the server accepts the mail, not that it reaches an inbox; set
up SPF and DKIM for the sender's domain with your mail provider, and see the checklist.

**Answers from the chat.** A visitor who left an address and has not seen an answer in
the website chat gets it by e-mail two minutes later, but only once
`MAILER_INBOUND_EMAIL_DOMAIN` is set (or the account has a domain of its own): Chatwoot
writes a domain into the header of each such letter and sends none without it. Any
domain of yours will do, such as that of the sender. It is a setting for all accounts:
from then on each of them sends these letters. Give it to the install with the others, or
add it to the environment file and create the containers anew.

Sending needs nothing more. The setting does not receive mail: a reply to such a letter
goes to `reply+<number>@<that domain>`, where nobody reads it unless you set up incoming
mail as Chatwoot describes (`RAILS_INBOUND_EMAIL_SERVICE` and what goes with it). An
account that belongs to a website can have a support address, and then the reply goes
there. With the setting on, the settings of an e-mail inbox also show an address at that
domain to forward mail to. It too works only with incoming mail set up.

## Attachments

Files attached to conversations are kept outside the containers, so
recreating or upgrading the containers loses none. Choose where at install:

- `ACTIVE_STORAGE_SERVICE=s3_compatible`: a bucket on S3-compatible object
  storage (`STORAGE_*`). Turn on versioning for the bucket, so a deleted file
  can be brought back. The nightly backup then carries the database and the
  environment file; the files themselves stay in the bucket.
- `ACTIVE_STORAGE_SERVICE=local`: a volume on the machine. The nightly backup
  carries it too.

## Late replies in Messenger and Instagram

Meta lets a store write to a person for 24 hours after that person's last
message. Its Human Agent permission adds time until the seventh day for a reply
that a person writes about the same request. The behavior is described in
[behavior/meta-human-agent/spec.md](behavior/meta-human-agent/spec.md).

`INCLAMO_META_HUMAN_AGENT_ACCOUNTS` in the instance's environment file names the
accounts that may use it: ids separated by commas, or `*` for all. Empty, the
default, leaves everybody the 24 hours. Request Human Agent for your Facebook app
from Meta first, and name accounts once it is approved: until then Meta refuses
such a reply to everybody without a role in the app. After changing the variable,
create the containers anew; `restart` would keep the old value:

```sh
sudo docker compose -p inclamo-helpdesk --env-file /etc/inclamo-helpdesk/helpdesk.env \
  -f deploy/docker-compose.yaml up -d
```

- It covers Messenger, and Instagram connected through a Facebook Page. There it
  replaces Chatwoot's switch `ENABLE_MESSENGER_CHANNEL_HUMAN_AGENT`, which no
  longer changes anything. An Instagram account connected with its own login
  keeps `ENABLE_INSTAGRAM_CHANNEL_HUMAN_AGENT`.
- Only a reply typed in the dashboard by a signed-in person is sent late. An
  automation rule, a macro, an AI agent, a satisfaction survey and a program with
  an access token have the 24 hours, also when the token is a person's.
- Taking an account out of the variable, in the same way, is the way back. A
  reply that waits to be sent then fails with the reason.

## Comments under Facebook and Instagram posts

Two variables of the same file, written the same way and empty by default, open
them: `INCLAMO_META_COMMENT_ACCOUNTS` names the accounts that are offered comments,
and `INCLAMO_META_COMMENT_AI_ACCOUNTS` those among them whose comments a connected
AI agent may answer; in the others people do. Read [meta-comments.md](meta-comments.md)
first: switching comments on at Meta has an order.

## Shops on marketplaces

`INCLAMO_MARKETPLACES` in the same file names the marketplaces whose shops the
accounts of the installation may connect, by short names separated by commas.
This version knows `prom` (Prom.ua with Bigl), `rozetka` (Rozetka), `epicentr`
(Epicentr), `monomarket` (the requests of monomarket's support) and `olx` (OLX in Ukraine).
Empty, the default, offers none, and there is no word for all. Unlike the variables above it
does not name accounts: it is the same for everybody. Create the containers anew after
changing it, as above.

OLX also needs `OLX_UA_CLIENT_ID` and `OLX_UA_CLIENT_SECRET`, an application OLX
approved for you with the return address
`https://<address of the helpdesk>/inclamo/olx/callback`. Its terms forbid passing
the secret on, so every installation files one of its own
([marketplaces.md](marketplaces.md), section 11). Without both variables OLX is not
offered. monomarket needs `INCLAMO_MARKETPLACE_MONOMARKET_URL`, the address of its API,
which monomarket tells you (section 16 there).

`INCLAMO_MARKETPLACE_PUBLIC` names, in the same way, the marketplaces whose public
questions and reviews the team reads and answers in the helpdesk. This version knows
`rozetka` there, and the default is none ([marketplaces.md](marketplaces.md),
section 17).

Taking a marketplace out stops new connections only; the shops connected before
stay, and go on being read and answered. Read [marketplaces.md](marketplaces.md)
first: offer `prom`, `olx`, `rozetka`, `epicentr` and `monomarket` only after you have tried
each with one shop (sections 1 and 14 to 17). `INCLAMO_MARKETPLACE_EPICENTR_URL` names
another address of Epicentr's API, should the usual one take no token (section 15). OLX
fetches the pictures of replies from the helpdesk, so its address has to be open to the
internet. A worker (Sidekiq) reads the shops, and asks more of the platforms with every
shop: [scaling.md](scaling.md) has the numbers.

## What the instance does not report

The instance sends nothing about itself to Chatwoot's hub or to any other
third party: no usage counts, no daily version check, no registration at
onboarding (whatever is ticked there), no push notifications relayed by the
hub. Two consequences: the super-admin console does not announce new Chatwoot
versions, so follow this repository's releases; and Chatwoot's mobile app gets
no push notifications from the instance.

Nor does the login page load anything from Google, unless you set up sign-in with
Google for a hosted helpdesk
([Signing in with Google](app-provisioning-setup.md#signing-in-with-google)).
Then Google learns the instance's address from the person who signs in, and
nothing else about it. An instance installed by this page alone has no such
button. A public Help Center loads what its administrator added to it, such as
Google's analytics or a YouTube video.

The page where people make an account without a store is closed too, unless you
open it for a hosted helpdesk
([Sign-up on the website](app-provisioning-setup.md#sign-up-on-the-website)). Then
hCaptcha learns the instance's address from the person who opens that page, and
nothing else about it.

## Backups

`inclamo-helpdesk-backup.timer` runs `deploy/backup.sh` every night (02:30
UTC, a run missed while the machine was off happens at boot). A backup is, on
the target under `<prefix>/backups/<UTC time>/`:

- `database.dump.age`, the database;
- `storage.tar.age`, the attachments, when they are kept on the machine;
- `helpdesk.env.age`, the environment file with the instance's secrets;
- `manifest.txt`, the checksums, uploaded last: a backup without it is not
  finished and is never restored.

Each file is encrypted to the restore key before it leaves the machine, and
the upload is checked against the checksums. Then the retention: the newest
backup of each of the last 14 days and of each of the last 8 weeks is kept,
older ones are deleted.

A backup that fails posts to the alarm webhook at once, naming the step and
the target's answer, and the health page fails when the last successful backup
is older than 26 hours. To back up now: `sudo deploy/backup.sh`.

`inclamo-helpdesk-restore-test.timer` runs `deploy/restore-test.sh` on the
first of every month, and every upgrade runs it: it restores a fresh dump into
a throwaway stack on the machine (no published port), compares the numbers of
users, conversations and attachments with the running instance, reads the
store connection with the restored data, and checks that the objects of the
last backup are on the target with the recorded checksums. It needs no restore
key. The health page fails when the last successful test is older than 35
days.

## Restore

On an empty machine (closed with `deploy/harden.sh`, the domain pointing at
it, a checkout of the release the instance ran), with the restore key brought
for the occasion:

```sh
sudo BACKUP_S3_ENDPOINT=... BACKUP_S3_REGION=... BACKUP_S3_BUCKET=... \
     BACKUP_S3_ACCESS_KEY_ID=... BACKUP_S3_SECRET_ACCESS_KEY=... \
     deploy/restore.sh --identity /root/helpdesk-restore-key.txt
```

It restores the newest finished backup (`--backup <UTC time>` names another):
the environment file with the instance's own secrets, the database, the
attachments when they were kept on the machine. Then it starts the stack,
installs the timers, writes a first backup from the new machine, runs a
restore test and waits for the health page. Users sign in with their
passwords; conversations, attachments and the store connection are there; no
onboarding is offered.

Where the installation works with a store app, the restore also numbers new accounts
past those the app may hold and has the app told of the website accounts again. It
does so before the web server starts, so nobody signs up before it. One thing is left
to you when you keep a journal of erasures: put its newest copy in its place and run
the command that erases again what the backup brought back. Until then the page where
people sign up stays closed; the restore says at its end what to run and which
settings open the page again, also when its last step (the first backup, the restore
test or the health) failed and the helpdesk stays as it is:
[After a restore](app-provisioning-setup.md#after-a-restore).

Without the restore key it stops before touching anything, and it never
restores over an existing installation. Take the key off the machine when it
has finished.

## Releasing a version

A release is a tag on the commit of `main` that goes to production; nothing is
deployed from an untagged commit.

1. Raise the version in `custom/INCLAMO_VERSION` in its own pull request
   (label `docs:none`) and merge it.
2. Tag the merged commit and push the tag:

   ```sh
   git fetch origin && git checkout <sha-of-the-commit-to-deploy>
   git tag -a v$(cat custom/INCLAMO_VERSION) -m "Production <date>"
   git push origin v$(cat custom/INCLAMO_VERSION)
   ```

   The tag must be `v` + `custom/INCLAMO_VERSION`; otherwise the `Image`
   workflow refuses it and publishes nothing.
3. The `Image` workflow builds the tagged commit, checks the overlay and
   publishes `ghcr.io/aceverseco/inclamo-helpdesk:<version>-cw<Chatwoot version>`;
   its run summary prints the digest.
4. Upgrade the instance to that image (below).

The same tag marks the documentation issues of every pull request it contains
as `released` (workflow `docs-signal`, [CONTRIBUTING.md](../CONTRIBUTING.md#docs-labels-and-release-tags)).

## Upgrade and rollback

Check out the new release, then give the upgrade the tag of its image
(`<overlay version>-cw<Chatwoot version>`):

```sh
cd /opt/inclamo-helpdesk && sudo git fetch --tags && sudo git checkout v<version>
sudo deploy/upgrade.sh <version>-cw<Chatwoot version>
```

In this order: a backup off the machine; pulling the image; stopping the
helpdesk and its workers; a dump of the database as it stands; the migrations
of Chatwoot and of the overlay with the new image; start; the health page
polled for up to five minutes; a restore test.

- When the backup fails, the upgrade does not start: nothing is pulled and the
  instance keeps running.
- When the migrations fail or the helpdesk does not become healthy, the
  previous image and the dump taken after the helpdesk stopped are put back,
  the stack is started, and the alarm names the failed tag.
- The schedule of the background jobs is kept in Redis, which neither the dump nor
  the image brings back. The script takes this product's jobs out of it while the
  helpdesk is stopped, before an upgrade and before a rollback, and the worker that
  starts writes those of its own release. So after an upgrade that failed, no job of
  the newer release stays behind.

The helpdesk does not take messages for the length of the upgrade (minutes).
A rollback returns to the database of that moment; migrations are not run
backwards.

### Going back to an older release later

An older release's own `deploy/upgrade.sh` may not take the jobs of the newer one out
of the schedule, and its workers would then be asked, every minute at worst, for jobs
they do not have. So go back with the script of the newer release, **before** you
check the older one out:

```sh
cd /opt/inclamo-helpdesk
sudo deploy/upgrade.sh <older version>-cw<Chatwoot version>
sudo git checkout v<older version>
```

If the older release was checked out first and its script has run, take the jobs out by
hand. The worker writes those of its own release when it starts again, and gives up
what it could not run after a few retries:

```sh
cd /opt/inclamo-helpdesk
sudo docker compose -p inclamo-helpdesk --env-file /etc/inclamo-helpdesk/helpdesk.env \
  -f deploy/docker-compose.yaml stop sidekiq
sudo docker compose -p inclamo-helpdesk --env-file /etc/inclamo-helpdesk/helpdesk.env \
  -f deploy/docker-compose.yaml exec -T redis sh -c '
    export REDISCLI_AUTH="$REDIS_PASSWORD"
    redis-cli smembers cron_jobs:default | grep "^cron_job:default:inclamo_" | while read -r job; do
      redis-cli srem cron_jobs:default "$job"
      redis-cli del "$job" "$job:enqueued" "$job:jid_history"
    done' < /dev/null
sudo docker compose -p inclamo-helpdesk --env-file /etc/inclamo-helpdesk/helpdesk.env \
  -f deploy/docker-compose.yaml up -d sidekiq
```

Either way this is an upgrade to another tag: the database stays as the newer release
left it, with everything written since.

## Health and alarm

`GET https://<domain>/inclamo/health` answers 200 when every check is good and
503 otherwise, with the names of the failing checks and the versions that run,
and nothing else (no counts, no settings, nothing of the merchant's):

| Check | Fails when |
| --- | --- |
| `database` | a query does not answer |
| `redis` | Redis does not answer |
| `workers` | no background worker has reported in the last minute |
| `backup` | the last successful backup is older than 26 hours |
| `restore_test` | the last successful restore test is older than 35 days |
| `disk` | less than 15 % of the disk is free |

Two things raise the alarm, and both are needed:

- **A monitor outside the machine** requests the health page every minute and
  posts to your chat after three failures in a row, naming the instance and
  the failing checks. Any uptime monitor that can do this will do; it is not
  part of this repository, and it must not run on the machine it watches.
- **The machine itself** posts to `ALERT_WEBHOOK_URL` when a backup, a restore
  test or an upgrade fails. The helpdesk posts there too, once a day for one
  reason, or once an hour for letters that do not go:
  - a store app is [not told of website accounts](app-provisioning-setup.md#what-the-store-app-is-told-of-website-accounts);
  - people made as many accounts in a day as you let them, asked for as many letters,
    or a letter to one of them could not be sent; or hCaptcha, or Google, does not take
    what you set for it ([Sign-up on the website](app-provisioning-setup.md#sign-up-on-the-website));
  - a letter that [asks a person to join an account](app-provisioning-setup.md#adding-a-person-to-an-account)
    could not be sent;
  - an account reached its number of [letters](app-provisioning-setup.md#letters-per-account)
    for the day, or the central support did with those that
    [verify an address](workspace-widgets-and-support.md#delivery-replies-and-email).

## Checklist for each new machine

After the install, before anybody is given access. The first two and the
monitor cannot be shown by the install tests; do them from another computer.

1. **Password login is refused.**
   `ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password <user>@<machine>`
   answers `Permission denied (publickey)` without asking for a password, and
   `ssh root@<machine>` is refused with your key as well.
2. **Only 22, 80 and 443 answer from the internet.** From another computer,
   `nc -zv -w 3 <machine> 5432`, `6379` and `3000` fail, and a port scan
   (`nmap -Pn <machine>`) shows 22, 80 and 443 only.
3. **Only the web server publishes ports.**
   `sudo docker ps --format '{{.Names}} {{.Ports}}'` shows `0.0.0.0:80` and
   `0.0.0.0:443` on the `caddy` container and no other published port.
4. **HTTP is redirected.** `curl -sI http://<domain>/` answers with a redirect
   to `https://<domain>/`.
5. **Security updates are automatic.**
   `systemctl is-enabled unattended-upgrades` answers `enabled`.
6. **Container logs are bounded.**
   `sudo docker inspect --format '{{.Name}} {{.HostConfig.LogConfig}}' $(sudo docker ps -q)`
   shows `json-file` with `max-size` and `max-file` for every container.
7. **The timers are set.** `systemctl list-timers 'inclamo-helpdesk-*'` shows
   the nightly backup and the monthly restore test.
8. **Health answers from outside.** `curl -s https://<domain>/inclamo/health`
   from another computer answers `"status":"ok"`.
9. **The monitor alarms.** Point the monitor at the health page, then stop the
   workers:
   `sudo docker compose -p inclamo-helpdesk --env-file /etc/inclamo-helpdesk/helpdesk.env -f deploy/docker-compose.yaml stop sidekiq`.
   After three failed checks the chat gets an alarm naming the instance and
   `workers`. Start them again (`start sidekiq` in place of `stop sidekiq`)
   and see the health page return to 200.
10. **The machine's own alarm reaches the chat.** The scripts and the helpdesk
    post `{"text": "..."}` to `ALERT_WEBHOOK_URL`. Post one yourself, with the
    address you gave the install:
    `curl -H 'Content-Type: application/json' -d '{"text":"alarm test of <domain>"}' '<webhook>'`,
    and see it arrive.
11. **Mail arrives.** Invite yourself as an agent: the invitation arrives in
    the inbox, not in spam, from the sender you configured, and its link opens
    `https://<domain>`.
12. **The restore works with the real key.** Once per instance, on a second
    machine (or on this one before it holds anything): run `deploy/restore.sh`
    with the real restore key and sign in. Note how long it took: that is how
    long the instance is away when the machine is lost.
13. **The restore key is off the machine**, and its second copy is where you
    can find it.
