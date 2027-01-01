# Shops on marketplaces

An administrator connects a shop on a marketplace to the helpdesk with a key of
that platform, and the shop's dialogs get an inbox of their own beside the
other channels. This version knows one platform, Prom.ua (`prom`), where buyers
write to the seller. The behavior is described in
[behavior/marketplace-connection/spec.md](behavior/marketplace-connection/spec.md).

**This version only connects shops.** It checks the key, makes the inbox and
keeps both. It does not bring in the messages yet, and a reply written in such
an inbox does not reach the buyer: it is marked failed, with the reason. Until a
later version adds both, keep the setting of section 1 empty on an installation
people work in, and answer in the marketplace's own cabinet.

Sections 1 to 3 are for the operator of the installation, sections 4 to 8 for
the administrator of an account.

## 1. Offer a platform

`INCLAMO_MARKETPLACES` in the instance's environment file (see
[install.md](install.md) and `deploy/env.template`) names the platforms a shop
can be connected on, by their short names and separated by commas:

```
INCLAMO_MARKETPLACES=prom
```

It is empty by default, and then no shop can be connected. There is no word for
"all": each platform is switched on knowingly. A name this version does not know
is ignored, and the log says so once. After changing the variable create the
containers anew, as [install.md](install.md) shows; `restart` would keep the old
value.

The setting is for the whole installation: every account on it is offered the
same platforms. **Settings, Marketplaces** is in the menu of administrators
while the setting names a platform, or while a shop is connected somewhere on
the installation.

Taking a platform off the setting only stops new connections. The shops already
connected stay connected, and their administrators can still give them a new key
or disconnect them.

## 2. What the installation needs

- **Encryption.** The keys are stored encrypted, so the three
  `ACTIVE_RECORD_ENCRYPTION_*` keys must be set, as they are on every instance
  `deploy/install.sh` sets up. Without them a shop cannot be connected: the page
  says so and offers no button for it.
- **Outgoing HTTPS** to the platform. For Prom.ua that is `https://my.prom.ua`,
  under `/api/v1`. The helpdesk waits ten seconds at most for the answer to a
  key. Nothing has to reach the helpdesk from outside, and the platform needs no
  address of yours.

## 3. What the helpdesk keeps

For each shop: the platform, the name the administrator gave it, the key
(encrypted), a fingerprint of the key by which the same key is recognised, the
shop's number on the platform where that is known, the day the key ends if it
was entered, and the inbox. The key is in no page, no answer of the API and no
log. An installation that reports errors to Sentry (`SENTRY_DSN`) sends what was
typed in a form along with an error; the key is taken out of the report first.

Disconnecting a shop erases its key and the fingerprint. The rest stays with the
inbox, so that the shop can come back to it. Deleting the inbox, or the account,
deletes all of it.

## 4. Make a key on Prom.ua

The owner of the company, or a user with the administrator's role there, makes
the key in the Prom cabinet: **Налаштування → Управління API-токенами**
(Settings, API tokens).

1. Create a token, or open one you have.
2. In its rights find the chat and choose **Чат: читання та запис** (Chat: read
   and write). A token made for orders often lacks this right. The helpdesk
   needs no other.
3. Choose how long it lives, from a day to a year, and note the last day.
4. Copy the token.

A token of its own for the helpdesk is best: it can then be changed or closed
without touching your other programs.

These steps follow Prom's own help pages; the cabinet may name things
differently by the time you read this.

## 5. Connect the shop

1. Open **Settings, Marketplaces** and press **Connect a shop**.
2. Enter the shop's name as your team should see it, the key, and the day the
   key ends. The day is optional, but Prom does not tell it to the helpdesk:
   without it nobody is warned here.
3. Press **Connect**. The helpdesk reads the shop's dialogs with the key, and
   only when Prom gave them does it make anything.

The shop is then listed as Connected, with a line that says who writes there:
on Prom.ua, the buyers. The account has a new inbox, "Prom.ua · *shop's name*",
with the account's administrators as its members. Add the rest of the team under
Settings, Inboxes. People answer there: an AI agent the account may have does not
get the new inbox by itself, and an administrator can tick it under Settings, AI
agent, as any other.

When the form refuses, nothing was made, and what you typed is still there:

| The form says | What to do |
| --- | --- |
| Prom.ua does not accept this key. It is wrong or out of date. | Copy the whole key again. If its last day has passed, extend it in the cabinet or make a new one. |
| The key works but may not read chats. | Open "Chat: read and write" for the key in the cabinet, then press Connect again. |
| Prom.ua does not answer. | Try again in a few minutes. If it goes on, ask the operator whether the installation reaches `my.prom.ua`. |
| This shop is already connected on this installation. | A shop is connected once on an installation, in one of its accounts. Disconnect it there first. The form does not say which account that is. |

Two things the check cannot see on Prom.ua:

- **Whether the key may write.** A key with the right to read only is accepted,
  and would show itself only when a reply is sent. Choose "read and write".
- **Whose key it is, while the shop has few dialogs.** Prom names the shop only
  inside its dialogs, and the helpdesk is sure of it once at least two buyers
  have written. Until then it recognises the same key, but not another key of a
  shop that is already connected, nor a key of a different shop entered as the
  new key of this one. Check the shop yourself in those cases.

## 6. When the key ends

If the day was entered, the page warns from 14 days before it. Then either:

- extend the token in the Prom cabinet, press **New key or date** and enter
  only the new day. The key stays as it is; or
- make a new token, press **New key or date** and enter it with its day. A new
  key has a day of its own: without one the shop has none.

A new key is checked like the first one. When it is refused, or belongs to
another shop, the earlier key stays in use. The inbox, its conversations, its
members and its settings stay in any case.

## 7. Stop and come back

**Disconnect** erases the key in the helpdesk. The inbox and its conversations
stay, and the team can read them. The token itself still exists on Prom.ua: close
it in the cabinet if nothing else uses it.

**Connect again** asks for a key and brings the shop back to the same inbox. The
earlier key will do if it is still valid.

Deleting the inbox under Settings, Inboxes deletes its conversations and ends
the connection. The shop can then be connected anew, with a new inbox. The
helpdesk deletes an inbox in the background, so this may take a moment.

## 8. Who writes first

Only the buyer. A dialog begins on the marketplace, so the inbox is not offered
when somebody starts a new conversation from a contact.

## 9. Testing without a marketplace

The end-to-end tests (`e2e/tests/marketplace-connection.spec.mjs`, one test per
scenario of the behavior contract) run on a stack without a store
(`e2e/marketplaces`), against a stand-in for the marketplaces
(`e2e/stand-in-marketplaces`) that answers and refuses as the platform's
documentation says. No live shop or key is used. They need Docker, and an image
of the helpdesk:

```sh
scripts/assemble.sh build/chatwoot
docker build -f build/chatwoot/docker/Dockerfile -t inclamo-helpdesk:marketplaces build/chatwoot
export HELPDESK_IMAGE=inclamo-helpdesk:marketplaces
sh e2e/marketplaces/prepare.sh
sh e2e/marketplaces/run.sh
```
