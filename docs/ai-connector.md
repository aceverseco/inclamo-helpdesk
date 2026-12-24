# AI connector contract, version 1

How an AI service (chat and voice agent) works with this helpdesk. The helpdesk
is Chatwoot Community Edition with our overlay; the AI service is a separate
product. The helpdesk delivers events and offers a few calls; everything the
agent decides is the AI service's.

Version 1. Source references are for Chatwoot v4.19.1, with paths relative
to its tree; `custom/` is the overlay. External AI services implement the
registration interface in §1.2. Finished-call ingestion is not implemented
in this revision.

```
 Shopper (widget)        Helpdesk                                 AI service
 ────────────────        ────────                                 ──────────
 message ──────────▶  conversation Pending, agent bot attached
                          │  agent-bot webhook, signed (§2)
                          └──────────────────────────────────▶  answers 200 at once,
                                                                 then runs the turn
                      ◀── note, priority, hand over (§4)        ──
                      ◀── protected reply, history and files,  ──
                          labels (§5)
 call (phone) ─────────────────────────────────────────────────▶ voice agent
```

## 1. Connecting

### 1.1 The connection code

The AI service issues a code the merchant's administrator pastes on the
helpdesk's **Settings → AI agent** page:

```
aic1.<base64url of {"service_url": "https://…", "token": "…"}>
```

`service_url` is HTTPS (HTTP is accepted only on a test stack that allows
private networks). `token` is one-time and short-lived; its lifetime is the AI
service's choice. A code that does not decode, or a URL that is not HTTPS, is
refused before any request.

The administrator also picks the inboxes the agent answers in, and may change
them later without disconnecting (§1.4). An inbox that
already has another bot or a Dialogflow integration cannot be picked (Chatwoot
allows one bot per inbox, `app/models/inbox.rb:76-77`).

On a hosted installation a store app can also connect the agent without a
code (`app-agent-connection.md`); the registration below is the same.

### 1.2 Registration

The helpdesk creates the agent bot (with no webhook yet) and the **Phone** API
inbox, then calls:

```
POST {service_url}/connections
Authorization: Bearer {token}
Content-Type: application/json

{
  "contract": 1,
  "helpdesk_url": "https://helpdesk.example.com",
  "account": { "id": 1, "name": "Shop" },
  "bot": { "id": 7, "access_token": "…", "secret": "…" },
  "phone_inbox_id": 12,
  "inbox_ids": [3, 5]
}
```

| Answer | Meaning |
| --- | --- |
| `201 { "connection_id": "…", "webhook_url": "https://…" }` | connected: the helpdesk sets the bot's webhook to `webhook_url`, attaches the bot to `inbox_ids`, creates the labels of §6 |
| `4xx { "error": "…", "message": "…" }` | refused: `message` is shown to the administrator; the bot and a new Phone inbox are removed |
| anything else, or nothing within 10 s | "the AI service did not answer"; nothing is left behind |

Keep `bot.access_token` and `bot.secret` as secrets: the token acts in the
account, the secret checks the signature of every event.

`connection_id` is a string (or a number) of at most 200 characters, and
`webhook_url` an HTTPS address of at most 2000. A `201` without them is taken
as no answer; when it carried a `connection_id`, the helpdesk asks, best
effort, to remove it (§1.3). Redirects are not followed. Both calls go through
Chatwoot's SSRF filter, so `service_url` and `webhook_url` must be public
(`lib/safe_fetch.rb`); `helpdesk_url` is the installation's `FRONTEND_URL`.

### 1.3 Disconnecting

The administrator presses **Disconnect**. The helpdesk moves every Pending
conversation of the connected inboxes to the team (Open), detaches the bot,
destroys its token and the bot, then calls, best effort:

```
DELETE {service_url}/connections/{connection_id}
Authorization: Bearer {the bot's former access token}
```

Any `2xx` counts as told; anything else is shown on the AI agent page ("the
AI service could not be told"). The Phone inbox, its conversations and the
labels stay. The token is refused from that moment: a call with it answers
`401`.

### 1.4 Changing the inboxes

An addition to contract 1 (§9). An AI service that does not implement it
keeps working: the helpdesk then reports that the inboxes of the connection
cannot be changed and the administrator disconnects and connects again.

While connected, the administrator may change which inboxes the agent answers
in on the **AI agent** page. The helpdesk makes the same change by itself in
two cases: when a store's storefront chat inbox is made again after the team
deleted it (`app-storefront-chat.md` §6), the new inbox is added to the
agent's list, and the inboxes of comments follow a switch of their own (§5.6).
Before changing anything of its own the helpdesk calls:

```
PUT {service_url}/connections/{connection_id}/inboxes
Authorization: Bearer {the bot's access token}
Content-Type: application/json

{ "contract": 1, "inbox_ids": [3, 5] }
```

`inbox_ids` is the whole list after the change, not a difference. It replaces
the list of the registration (§1.2) and of any earlier change. It may be
empty: the connection then stays for calls only (`ai-connector-calls.md`) and
no conversation is held for the agent. The Phone inbox is never in it. The
call may arrive twice with the same list; the second changes nothing. A change
that keeps the list the agent already has is not sent.

Like the calls of §1.2 and §1.3, it goes through Chatwoot's SSRF filter and
does not follow a redirect.

| Answer | Meaning |
| --- | --- |
| any `2xx` | accepted: the helpdesk hands the agent's Pending conversations of the removed inboxes to the team (Open, as in §1.3), detaches the bot from the removed inboxes and attaches it to the added ones. The body is not read |
| `404`, `405` or `501` | the AI service has no such call: nothing changes, the administrator is told to reconnect instead |
| another `4xx { "error": "…", "message": "…" }` | refused: `message` is shown to the administrator, nothing changes |
| anything else, or nothing within 10 s | "the AI service did not answer"; nothing changes in the helpdesk, which then sends the earlier list back (below) |

What the AI service has to do:

- From the moment it answers `2xx`, take turns only in conversations of the
  inboxes in the list.
- For a short time after that answer it may still get events of an inbox it
  was just told is no longer the agent's (the handover of §10.2 among them).
  Answer them `2xx` and take no turn. A turn already under way in such a
  conversation ends without a reply: the protected reply (§5.4) answers
  `409 conversation_not_pending` once the conversation is with the team, and
  every call of §5 for a conversation of a removed inbox is refused once the
  bot is detached.
- Conversations that existed in an added inbox before the change stay with
  the team. Only conversations created after it are Pending and held for the
  agent. One case follows Chatwoot's own rule for an inbox with a bot
  (`app/models/message.rb`, `reopen_resolved_conversation`): a conversation of
  the added inbox that was resolved before the change, and in which the
  shopper writes again after it, comes back Pending, with no AI assignee and
  with the person it was assigned to, if any. Its events are delivered as for
  any Pending conversation of a listed inbox, and the calls of §5 accept it.
- Do not treat the list as a promise that each inbox exists. When the team
  deletes an inbox, it stops sending events at once and leaves the list only
  with the next call of this section.

If the helpdesk cannot apply a change the AI service accepted, it calls this
address again with the earlier list, best effort, and shows the administrator
that the change was not completed. It does the same when the AI service did
not answer the change: the AI service may have taken the list and only its
answer been lost or late, and would then serve other inboxes than the
helpdesk. That call waits at most 3 s, so the administrator's request still
ends within the web server's time, and whatever it gets, the administrator
is told the AI service did not answer. The earlier list is sent once, never
again. So a second call with a different list shortly after the first is
normal, and it is the list the helpdesk keeps.

The bot, its token, its secret, the webhook address and `connection_id` are
the same before and after a change.

### 1.5 A voice session

An addition to contract 1 (§9). An AI service that does not implement it
keeps working: the website widget then says voice is not available, and the
chat goes on as before.

When an inbox's widget offers voice (`docs/website-widget.md`, Voice) and a
visitor presses "Talk to us", the helpdesk asks the AI service for a session
for that visitor in that inbox:

```
POST {service_url}/connections/{connection_id}/voice-sessions
Authorization: Bearer {the bot's access token}
Content-Type: application/json

{ "contract": 1, "inbox_id": 17, "visitor": { "ip": "203.0.113.7", "time_zone": "Europe/Kyiv" } }
```

`ip` is the visitor's address as the helpdesk reads it behind its own proxy.
`time_zone` is the browser's IANA zone; it is left out when the browser gave
none or one the helpdesk does not know. Nothing else of the visitor is sent.
The helpdesk asks only for an inbox of the connection's list (§1.2, §1.4)
whose widget offers voice, and only from a page of the inbox's own website;
otherwise it refuses the visitor itself and does not call.

Like the calls of §1.2 to §1.4, it goes through Chatwoot's SSRF filter and
does not follow a redirect.

| Answer | Meaning |
| --- | --- |
| `201 { "server_url": "wss://…", "participant_token": "…", "room": "…" }` | the session: the widget joins `server_url` with `participant_token` and then turns the visitor's microphone on. `server_url` is a `wss://` address; `participant_token` is at most 8192 characters and `room` at most 200. An answer without them is taken as not answered |
| `404`, `405` or `501` | the AI service has no voice: the widget says voice is not available |
| `401` | not the connection's bot: voice is not available |
| `403 { "error": "inbox_not_connected" }` | the inbox is not in the connection's list: voice is not available |
| `409 { "error": "not_served" \| "no_agent", "message": "…" }` | not now: voice is not available |
| `429 { "error": "…", "retry_after": 120 }` | a cap was reached: the widget says when to try again. `retry_after` is in seconds; without it the `Retry-After` header is read, then 60 s is assumed. It is kept between 1 s and one hour |
| anything else, or nothing within 15 s | not answered: voice is not available |

What the AI service has to do:

- Answer within 15 s. The widget's visitor is waiting on the press.
- Keep any limit on sessions per merchant or per address itself and answer it
  `429`. The helpdesk counts nothing.
- Keep the visitor's address and zone out of its logs. The helpdesk's own
  lines about a session name the inbox, the account and the outcome only.

### 1.6 Personas

An addition to contract 1 (§9). An AI service that does not implement it
keeps working: the **AI agent** page then says the agent does not support
personas, and the website widget's starters offer no persona.

An agent may answer in several personas, each a role with its own manner and
tools, and move the conversation between them. The AI service holds them and
decides which exist; on the **AI agent** page an administrator only switches
them on and off. Each time the page is opened, and when the website widget's
editor offers personas for its starters, the helpdesk reads them:

```
GET {service_url}/connections/{connection_id}/personas
Authorization: Bearer {the bot's access token}
```

```json
{
  "contract": 1,
  "agents": [
    {
      "agent_id": "agent-chat-1",
      "channel": "chat",
      "personas": [
        { "slug": "order_status", "name": "Order status", "description": "Finds an order and says where it is.",
          "enabled": true, "starts": true, "switchable": true },
        { "slug": "handoff", "name": "Handoff", "description": "",
          "enabled": true, "starts": false, "switchable": false }
      ]
    }
  ]
}
```

`channel` is `chat` or `voice`. `starts` marks the persona the conversation
opens in. `switchable` is false where the AI service will refuse a switch (the
handoff persona, the last persona on besides it); the page shows such a switch
locked. `description` is one line, empty when there is none; a missing `name`
is shown as the slug. A slug matches `^[a-z][a-z0-9_]{0,63}$`; a persona
of another shape is left out. The helpdesk reads at most 20 agents of 50
personas each and keeps nothing of the answer.

A switch is saved at once:

```
PUT {service_url}/connections/{connection_id}/personas
Authorization: Bearer {the bot's access token}
Content-Type: application/json

{ "contract": 1, "agent_id": "agent-chat-1", "enabled": { "order_status": false } }
```

The personas `enabled` names take the given state; the others keep theirs.
The answer is the agent after the change, the same shape as one entry of
`agents`, without a wrapper.

Like the calls of §1.2 to §1.5, both go through Chatwoot's SSRF filter and do
not follow a redirect.

| Answer | Meaning |
| --- | --- |
| `200` with the body above | read, or changed: the page shows the answer |
| `404`, `405` or `501` | the AI service has no such call: the page says the agent does not support personas |
| another `4xx { "error": "…", "message": "…" }` | refused (a locked persona, the last one on, an unknown agent or persona): `message` is shown to the administrator, nothing changes |
| anything else, or nothing within 10 s | "the AI service did not answer"; nothing changes |

The website widget's starters may name a persona of the chat agent
(`docs/website-widget.md`). The widget then sets the conversation attribute
`inclamo_persona` to its slug when it creates the conversation, before the
starter's message (§2.3). The visitor's browser sets it, so the AI service
checks it: a persona that is off, gone or of another shape opens the
conversation as any other. Read it on the conversation's first turn only.

## 2. Events

### 2.1 Delivery

Each event is one `POST {webhook_url}` with a JSON body (`lib/webhooks/trigger.rb`):

| Header | Value |
| --- | --- |
| `X-Chatwoot-Timestamp` | Unix time of the delivery |
| `X-Chatwoot-Signature` | `sha256=` + hex HMAC-SHA256 of `"{timestamp}.{raw body}"` with `bot.secret` (lines 54-63) |
| `X-Chatwoot-Delivery` | a UUID per event, the same on its retries |

The AI service SHALL:
- check the signature over the raw body and refuse a timestamp older than five
  minutes;
- drop a delivery id it has seen;
- **answer `200` at once and run the turn after.** The helpdesk waits 5 s
  (`WEBHOOK_TIMEOUT`, lines 118-123).

Only `429` and `500` are retried: three attempts, three seconds apart (line 3,
lines 125-127). Any other failure (another status, a timeout, no connection)
ends the delivery, and **a Pending conversation goes to the team** (Open, with
Chatwoot's activity message, lines 65-89; the helpdesk keeps the account
setting `keep_pending_on_bot_failure` off). The helpdesk shows the last
delivery and the last failure on the AI agent page.

### 2.2 Which events, which to act on

The bot gets `message_created` and `message_updated` for every incoming,
outgoing or template message of its inboxes, whatever the conversation's
status (`app/listeners/agent_bot_listener.rb`,
`app/models/concerns/message_filter_helpers.rb:8-10`): the shopper's, its own
replies, the team's replies **and the team's private notes**. It also gets
`conversation_opened`, `conversation_resolved`, `conversation_status_changed`,
`conversation_updated` and `webwidget_triggered`, and one event of the helpdesk's
own, `inclamo_comment_draft_sent` (§5.6), which has no message and asks for no
turn.

Take a turn only for a `message_created` where:
- `message_type` is `incoming` (only the shopper's messages are; the
  contact in `sender` carries no `type`);
- `private` is `false`;
- `conversation.status` is `pending`;
- `conversation.inbox_id` is one of the connected inboxes.

Ignore everything else for turns: your own replies come back as events
(outgoing, `sender.type` `agent_bot`), and a private note is the team's
(outgoing, `sender.type` `user`, `private` `true`), never the shopper's.
`conversation_status_changed` to `open` means the team has the conversation:
stop.

### 2.3 Fields read

Message (`app/models/message.rb:184-202`): `id`, `content`, `content_type`,
`content_attributes`, `message_type`, `private`, `created_at`, `source_id`,
`sender`, `inbox`, `account`, `conversation`, `attachments` when there are
any. `sender` is a person (`type` `user`), a bot (`type` `agent_bot`) or the
contact, which has no `type` but `contact_type` (`app/models/contact.rb`,
`webhook_data`; seen on the stand, §10).

Conversation in the payload
(`app/presenters/conversations/event_data_presenter.rb:2-50`): `id` (the
display id every call takes), `inbox_id`, `status`, `priority`, `labels`,
`custom_attributes`, `meta.sender` (the contact), `meta.assignee`,
`meta.assignee_type`, `meta.team`, and **only its last message**: read the
history through §5.1.

`custom_attributes.inclamo_persona`: the slug of the chat agent's persona the
conversation was opened in from a website widget's starter (§1.6). The
widget sets it when it creates the conversation, so the event of the first
message carries it; it is absent otherwise. The visitor's browser sets it:
check its shape and that the persona is on, and read it on the first turn
only.

## 3. Files

The widget sends each file as a message of its own, **with no text**
(`app/javascript/widget/api/endPoints.js:46-62`); two photos are two messages
with one attachment each. The attachment is on the message before it is saved,
so `message_created` carries it. The upload limit is 40 MB by default
(`MAXIMUM_FILE_UPLOAD_SIZE`, `app/models/attachment.rb:208-212`).

An attachment (`app/models/attachment.rb:50-54`, `:124-135`): `id`,
`message_id`, `file_type` (`image`, `audio`, `video`, `file`, …), `extension`,
`content_type`, `file_size`, `width`, `height`, `data_url`, `thumb_url`.

What the AI service does with a file is its own rule. To count the shopper's
files in a conversation, use `shopper_files` of §5.1, not a sentence typed in
the chat.

## 4. Chatwoot calls with the bot's token

Send the token as `api_access_token: …` or `Authorization: Bearer …`
(`app/controllers/concerns/access_token_auth_helper.rb:18-27`). A bot token
reaches only these endpoints (lines 2-7); everything is under
`/api/v1/accounts/{account_id}/conversations/{conversation_id}`.

| Action | Call |
| --- | --- |
| Reply to the shopper | use §5.4; Chatwoot's `POST …/messages {"content": "…"}` (`message_type` defaults to `outgoing`) still works but is **not protected** against a take-over |
| Note for the team | `POST …/messages {"content": "…", "private": true}` |
| Typing indicator | `POST …/toggle_typing_status {"typing_status": "on" \| "off"}` |
| Hand over to the team | `POST …/toggle_status {"status": "open"}` (on Pending: Chatwoot's `bot_handoff!`, `conversations_controller.rb:83-100`) |
| Resolve | `POST …/toggle_status {"status": "resolved"}` |
| Priority | `POST …/toggle_priority {"priority": "low" \| "medium" \| "high" \| "urgent"}` |
| Give it to a team | `POST …/assignments {"team_id": 4}` |
| Conversation attributes | `POST …/custom_attributes {"custom_attributes": {…}}` |

Do **not** use Chatwoot's `POST …/labels`: it replaces every label of the
conversation, the team's included. Use §5.2.

**Act only on conversations of the connected inboxes, as delivered to you.**
Chatwoot lets a bot act on any conversation of its account
(`app/policies/conversation_policy.rb:11`, `:24-25`); our endpoints refuse
others, Chatwoot's do not, so the rule is yours to keep.

The API is throttled per IP, 3000 requests a minute by default
(`config/initializers/rack_attack.rb:128`).

## 5. Our calls with the bot's token

Under `/api/v1/accounts/{account_id}/inclamo/ai/conversations/{conversation_id}`,
the same token. Any other token, a person's session, or the token of a
disconnected account is `401`; a conversation outside the connected inboxes,
or one that does not exist, is `403` with nothing about it in the answer.

### 5.1 History and files

```
GET …/messages?limit=30        (at most 100)
```

```json
{
  "channel": null,
  "status": "pending",
  "inbox_id": 3,
  "priority": null,
  "labels": ["inclamo_intent_return"],
  "shopper_files": 2,
  "messages": [
    { "id": 901, "created_at": "2026-11-07T14:00:06Z", "role": "shopper", "text": "The box came broken", "files": [] },
    { "id": 902, "created_at": "2026-11-07T14:00:20Z", "role": "shopper", "text": "",
      "files": [{ "id": 55, "file_type": "image", "content_type": "image/jpeg", "file_size": 284113, "url": "https://…" }] },
    { "id": 903, "created_at": "2026-11-07T14:00:25Z", "role": "agent", "text": "Thank you, I see the photo.", "files": [] }
  ]
}
```

The last public messages, oldest first. `role` is `shopper` (incoming),
`agent` (our bot) or `team` (a person, or the helpdesk's own automation).
Private notes, activity messages and Chatwoot's template messages are left
out. `limit` is 30 by default, 100 at most. `url` is the file's address as in
the event's `data_url` (`app/models/attachment.rb`). `shopper_files` counts the files in all the shopper's public
messages of the conversation.
`channel` is `"tiktok_shop"` for a TikTok Shop conversation (§5.5),
`"facebook_comment"`, `"instagram_comment"` or `"tiktok_comment"` for one of
public comments (§5.6) and `null` for every other conversation.

### 5.2 Labels

```
POST …/labels {"add": ["inclamo_intent_return", "inclamo_request_ready"]}
```

Adds the names and keeps every other label; answers the full list,
`{"labels": [...]}`. Only names starting `inclamo_` in Chatwoot's label form
(lower case letters, digits, `_`, `-`; `app/models/label.rb:25-34`), at most
100 characters each and 20 a request, are accepted; otherwise the answer is
`422` with `error` `invalid_label`, `too_many_labels` or `no_labels`, and none
of the request is added. A name the
account does not list yet is added to its labels with the description "Set by
the AI agent", so the team sees it.

### 5.3 A finished call

```
POST /api/v1/accounts/{account_id}/inclamo/calls
```

After a call of the AI phone agent ends, the AI service files it with one
request and the bot's token. The helpdesk puts it in the Phone inbox as a
conversation on the caller's contact, the turns as messages and the record as
a private note. The request, the answer, the contact rule and the refusals are
in [ai-connector-calls.md](ai-connector-calls.md). Telephony and recordings
stay in the AI service: the Phone inbox provides no voice service by itself.

### 5.4 Protected reply

```
POST …/reply {"content": "We have your order."}
```

Posts the text as the agent's public reply **only while the conversation is
Pending**. The helpdesk locks the conversation, reads its status and saves the
reply in one step; a person's take-over (a public reply, an assignment, the
dashboard's "Take over") changes the status inside its own step on the same
conversation. So the reply is either posted before the take-over or refused,
and never appears after it.

| Answer | Meaning |
| --- | --- |
| `201 {"id": 904, "created_at": "…"}` | posted; the message is the same as one made through Chatwoot's `POST …/messages` and gives the same events |
| `409 {"error": "conversation_not_pending", "status": "open", "message": "…"}` | the conversation is no longer the agent's (taken, handed over, resolved or snoozed); **nothing was posted** |
| `422 {"error": "empty_reply", "message": "…"}` | `content` is missing or blank |
| `422 {"error": "invalid_request"}` | Chatwoot refused the message itself, for example its limit of messages a minute in one conversation; nothing was posted |
| `401` / `403` | as for every call of §5 |

On `409 conversation_not_pending` **the turn did not happen**: do not send the
reply again, do not hand the conversation over, and make no further call for
that turn. The team has the conversation; the next shopper message in a
Pending conversation starts a new turn.

Send every reply to the shopper through this call. Chatwoot's
`POST …/messages` stays available and unchanged, but nothing in it looks at
who has the conversation: a reply composed before a take-over and sent through
it is posted after the take-over. Private notes, typing, labels, priority,
team assignment and resolving are not covered by this call.

### 5.5 TikTok Shop conversations

An account may connect TikTok Shop shops ([tiktok-shop-channel.md](tiktok-shop-channel.md)). Each
shop has an API inbox of its own, and each buyer's TikTok conversation is a
conversation of that inbox. Such a conversation carries the custom attribute
`inclamo_channel` = `"tiktok_shop"` from its creation (in the events' custom
attributes, §2.3), and §5.1 answers `"channel": "tiktok_shop"`. The helpdesk
decides that a conversation is a TikTok Shop conversation by its inbox, not
by that attribute; the calls below refuse any other conversation with
`409 {"error": "not_tiktok_shop", "message": "…"}`.

```
GET  …/tiktok/orders                    the buyer's orders
GET  …/tiktok/orders/{order_id}         one of them, with tracking
GET  …/tiktok/products?query=…          the shop's live products
POST …/tiktok/cards                     send a product or order card
```

| Call | Answers |
| --- | --- |
| `GET …/tiktok/orders` | `200 {"orders": [Order]}`: only the conversation buyer's orders of this shop, newest first, at most 10 |
| `GET …/tiktok/orders/{order_id}` | `200 {"order": Order + "tracking": [{"time", "description"}]}`; `404 {"error": "order_not_found"}` for an order that does not exist **and** for another buyer's order, the same answer for both, and only then: TikTok refusing to answer is `502` (below) |
| `GET …/tiktok/products?query=` | `200 {"products": [Product]}`: only products live in the shop's TikTok listing (`ACTIVATE`), by title or SKU, at most 10 |
| `POST …/tiktok/cards` `{"type": "product", "product_id": "…"}` or `{"type": "order", "order_id": "…"}` | `201 {"id": 905}` sent, only while the conversation is Pending, under the same lock as §5.4; `409 {"error": "conversation_not_pending", "status": "open"}` nothing was sent; `422 {"error": "product_not_live"}` the product is not live on TikTok; `404 {"error": "order_not_found"}`; `422 {"error": "invalid_request"}` neither a product nor an order named |

```json
Order:   {"id": "576461413038785752", "status": "IN_TRANSIT",
          "created_at": "2026-12-01T09:00:00Z", "updated_at": "2026-12-02T10:00:00Z",
          "total": {"amount": "24.90", "currency": "GBP"},
          "items": [{"product_id": "1729582718312380000", "sku_id": "1729582718312380001", "title": "Desk lamp", "quantity": 1}],
          "packages": [{"id": "1152321127278713001", "status": "FULFILLING", "carrier": "Royal Mail", "tracking_number": "TT000000001GB"}],
          "after_sales": [{"id": "4035318504086604100", "type": "RETURN_AND_REFUND", "status": "AWAITING_BUYER_SHIP"}]}
Product: {"product_id": "1729582718312380000", "sku_id": "1729582718312380001", "title": "Desk lamp",
          "price": {"amount": "24.90", "currency": "GBP"}, "stock": 12, "status": "ACTIVATE"}
```

Statuses are TikTok Shop's own words. `after_sales` lists the order's
cancellation, return and refund requests, newest first, as TikTok Shop's
Return and Refund API names them: `id` is TikTok's cancellation or return id;
`type` is `BUYER_CANCEL` (the buyer asked to cancel) or `CANCEL` (cancelled
by the seller or TikTok) for a cancellation, and `REFUND` (refund without
return), `RETURN_AND_REFUND`, `REPLACEMENT` or `EXCHANGE` for a return;
`status` is TikTok's `cancel_status` (for example
`CANCELLATION_REQUEST_PENDING`) or `return_status` (for example
`RETURN_OR_REFUND_REQUEST_PENDING`, `AWAITING_BUYER_SHIP`). `[]` means the
order has none. `after_sales` is `null` when TikTok did not answer for them:
the order itself was read, its requests are unknown. A product's price
and stock are TikTok's. A card is a message of the conversation like a reply;
the buyer sees TikTok's product or order card, never a link. Only
`POST …/tiktok/cards` sends one: a card named in `content_attributes` through
Chatwoot's messages API was not checked for the buyer, and is marked failed
without being sent.

Each call answers `409 {"error": "not_connected", "message": "…"}` when the
shop is no longer connected (or the installation offers no TikTok Shop), and
`502 {"error": "tiktok_unavailable", "reason": "…", "message": "…"}` when
TikTok did not answer or refused to; `reason` names what went wrong (for example
`throttled`, `unavailable`, `unauthorized`, or `refused`: TikTok turned the
request down, as it does while the shop's authorization lacks a permission).
Neither sends anything, and a `502` says nothing about the order or the product
asked for: it is never a reason to tell the buyer that there is no such order.

A TikTok Shop buyer's orders are TikTok's: in such a conversation the store's
order calls (`GET …/orders`, the proposals of the governed Shopify actions)
answer `409 {"error": "tiktok_shop_conversation"}`, and no store customer is
matched for the buyer.

A reply posted through §5.4 in a TikTok Shop conversation leaves to the buyer
with TikTok's `ROBOT` sender role, as plain text: markdown, links, bare
domains, email addresses, account names (`@name`) and phone numbers are
removed, and a text longer than 2,000 characters is sent as several messages
split at sentence boundaries. A
person's reply leaves with the `CUSTOMER_SERVICE` role. A message a person
writes in TikTok's Seller Center arrives as the team's and hands the
conversation over.

### 5.6 Comment conversations

An account may receive the public comments under the posts of its Facebook
Page, Instagram account and TikTok account
([social-comments.md](social-comments.md)). They have inboxes of their own, one
for each Page, Instagram or TikTok account, and a conversation of such an inbox is one commenter under one post. It carries the
custom attribute `inclamo_channel` = `"facebook_comment"`,
`"instagram_comment"` or `"tiktok_comment"` from its creation (in the events' custom attributes,
§2.3), and §5.1 answers the same value in `channel`. The helpdesk decides by
the inbox, not by that attribute; the calls below refuse any other
conversation with `409 {"error": "not_comment", "message": "…"}`.

A comments inbox is given to the agent only by the store's switch "AI answers
comments", which is off until an administrator turns it on. Turning it on or
off, and an inbox of comments made while it is on, is a change of §1.4. So an
AI service that does not know this section never gets such a conversation
unless a store turns the switch on for it.

A reply to a comment is public, so the agent does not reply there: **it
proposes, and the helpdesk decides**. In a comment conversation the protected
reply (§5.4), the store's orders and the proposals of the governed Shopify
actions answer `409 {"error": "comment_conversation", "message": "…"}` and do
nothing. History (§5.1), labels (§5.2), private notes and the hand-over (§4)
work as everywhere. The helpdesk publishes nothing else that is written into
such a conversation, a reply posted through Chatwoot's `POST …/messages`
included.

The helpdesk counts the agent's turns and its replies. Above its ceilings a new
comment goes to the team at once and no turn begins; the same for a comment
without words, only a picture or a sticker. While public AI replies of the
account are paused, only `reply` is refused (`paused`). The AI service has
nothing to count.

```
GET  …/comment                          the comment to answer, its post and thread
POST …/comment/actions                  propose one action for it
POST …/comment/finish                   the turn is over
PUT  …/comment/suggested-product        the product the post shows, for a person to confirm
```

#### What the turn reads

`GET …/comment` answers `200`:

```json
{
  "platform": "instagram",
  "post": {
    "id": "31", "kind": "post", "caption": "New oak side table is in", "url": "https://…",
    "product": null,
    "suggested_product": { "product_id": "gid://shopify/Product/8123", "variant_id": null, "title": "Oak side table",
                           "price": { "amount": "89.00", "currency": "GBP" }, "available": true }
  },
  "comment": { "id": "905", "text": "how much?", "author": "anna_k", "created_at": "2026-12-22T10:00:00Z", "attachment": null },
  "thread": [
    { "id": "904", "author": "person", "text": "so pretty", "created_at": "2026-12-22T09:58:00Z", "state": "visible", "waiting": true, "attachment": null },
    { "id": "905", "author": "person", "text": "how much?", "created_at": "2026-12-22T10:00:00Z", "state": "visible", "waiting": true, "attachment": null }
  ],
  "allowed": { "reply": true, "send_product": true, "private_message": true, "hide": true, "like": true },
  "where_to_buy": null
}
```

- `post.kind` is `post`, `video` or `ad`. `post.product` is the product a
  person confirmed for the post; `post.suggested_product` is the agent's
  earlier suggestion that nobody confirmed yet, and only that: it may not be
  offered to the commenter. Both come from the store's catalogue at the time
  of the call, and are `null` when the store does not answer.
- `comment` is the person's newest comment that waits for the agent. `thread`
  is the last 30 comments of the conversation, oldest first, `comment` among
  them. `thread[].author` is `person`, `store` (the team, here or in the
  platform's own app) or `agent`; `state` is `visible`, `hidden` or `deleted`,
  whose text is empty. `waiting` is `true` for a comment that was given to the
  agent and whose turn has not ended, `comment` among them: `finish` ends those
  written before `comment` with it, so act on each of them too, by its own `id`.
  `attachment` is what came with the words, in the platform's term (`photo`,
  `video`, `sticker` and others), or `null`: the agent does not see the picture.
- `allowed` is what the platform and the time still permit for this comment.
  Do not offer the model what is `false`. The store's mode is not in it. Under a
  TikTok video `send_product` and `private_message` are always `false`: TikTok
  takes no private message to a commenter here.
- `where_to_buy` says where a public reply sends a buyer to where no private
  message can carry the product (TikTok): `"basket"`, the basket on the video, or
  `"shop"`, Shop in the store's profile. It is `null` where a private message can,
  and while the store has not said which: then say no more than the price.

| Answer | Meaning |
| --- | --- |
| `404 {"error": "no_comment"}` | no comment of this person waits for the agent; the turn ends without an action |
| `410 {"error": "comment_deleted"}` | its author deleted the comment; the turn ends without an action |

#### What the turn does

`POST …/comment/actions`, one action a call:

```json
{ "comment_id": "905", "category": "wants_to_buy", "language": "en", "action": "send_product",
  "product_id": "gid://shopify/Product/8123", "variant_id": null, "text": "Here it is.", "introduction": "…" }
{ "comment_id": "905", "category": "wants_to_buy", "language": "en", "action": "reply", "text": "…" }
{ "comment_id": "905", "category": "order_question", "language": "en", "action": "private_message", "text": "…", "introduction": "…" }
{ "comment_id": "905", "category": "spam", "language": "en", "action": "hide" }
{ "comment_id": "905", "category": "praise", "language": "en", "action": "like" }
```

- `category` is one of `spam`, `scam`, `abuse`, `wants_to_buy`,
  `product_question`, `praise`, `order_question`, `personal_data`,
  `complaint`, `threat`, `competitor`, `other_language`, `other`. A comment
  has one: name the same in every action for it. When it was named several, in
  a refused action too, the strictest of them holds: a complaint stays visible
  under any other name, what is the team's under one stays the team's, and there
  is no public reply where one of them has none.
- `language` is the comment's language, BCP 47.
- `text` holds no address, contact or order number: the helpdesk refuses one
  that does. It is plain text: markdown is taken out first, and what is left is
  what is checked, shown to the team and sent. The helpdesk adds the AI marker
  to a public text, in that language, and the product's title, price and link to
  `send_product`, whose `text` may be left out.
- `introduction` is the store's usual AI introduction in that language. The
  helpdesk puts it first in the private message.
- `product_id` is the confirmed product, or one the comment itself names, as
  Shopify's number or its global id.

| Answer | Meaning |
| --- | --- |
| `200 {"outcome": "done", "id": "…"}` | the helpdesk carries it out: it is sent, hidden or liked, or the public reply is on its way. Do not do it again |
| `200 {"outcome": "draft", "id": "…"}` | kept for the team; nothing is public |
| `200 {"outcome": "refused", "reason": "…"}` | nothing happened; the reason is below |
| `404 {"error": "no_comment"}` | the comment's turn is over, or it never had one |
| `409 {"error": "conversation_not_pending", "status": "open"}` | the conversation is no longer the agent's; the turn ends as in §5.4 |
| `410 {"error": "comment_deleted"}` | as above |
| `422 {"error": "invalid_request"}` | a field is missing or unknown |
| `502 {"error": "platform_unavailable"}` | the platform or the store did not answer, so it is not known whether anything happened. Hand over with a note and do not repeat it |

| Reason | Why |
| --- | --- |
| `team_only` | the store keeps this category for the team |
| `topic_off` | the store switched the topic off (the persona of §1.6 the category belongs to) |
| `not_offered` | the platform has no such action for this comment, or the category has no such answer: spam, abuse, an order question and personal data have no public one |
| `complaint_not_hidden` | a complaint is never hidden |
| `limit` | a limit of the store's pace is reached; the comment is the team's |
| `paused` | public AI replies of this account are paused, because the platform objected |
| `already_sent` | the comment has its reply, or its private message, from somebody |
| `too_late` | the platform's time for a private message is over |
| `comment_hidden` | a hidden comment gets no public reply |
| `link_in_text`, `contact_in_text`, `order_number_in_text` | what the text may not hold |
| `repeated_text` | the account said the same in public within 7 days, or a draft says it |
| `text_too_long` | longer than the platform takes, a public text counted with the AI marker: 1,200 characters on TikTok, where an emoji counts as two |
| `no_product` | the product is neither confirmed for the post nor named by the comment |
| `product_not_available` | sold out, or not for sale |

After `link_in_text`, `contact_in_text`, `order_number_in_text`,
`repeated_text` and `text_too_long` the agent may try once more with another
text. After any other refusal, one it does not know included, it does not
repeat the action: it takes another one or hands over.

One turn may take several actions for the same comment, one after another: the
product in private and then the public line, or a private message and then the
hide. So **an action never moves the conversation**, which stays Pending
whatever the outcome. The same action twice for one comment answers the first
one's outcome and does nothing; an action that was refused may be proposed
again.

An automatic public reply leaves at least 20 seconds after the account's last
one, so `done` may come before the reply is under the post. When the comment
was deleted, hidden or answered by then, it does not leave at all. Nor does it
when the comment was edited since, the store changed the category's mode, public
replies were paused or the switch was turned off: the comment is then the
team's. The same when a person took the conversation by then, also one who has
resolved it again: they changed its state or its assignee, answered there, or
wrote to the commenter privately. The same when the agent
handed it over: a turn whose reply should still leave ends with `finish`, not
with a hand-over. When the platform refuses the reply, the conversation goes to
the team.

#### How the turn ends

`POST …/comment/finish {"comment_id": "905"}` answers
`200 {"status": "resolved"}`, `"open"` or `"pending"`. Call it once at the end
of every turn that did not hand over, also after one whose every action was
refused. The helpdesk then sets the conversation's state:

| State | When |
| --- | --- |
| Open, with the team | a draft waits; nothing was done or drafted for one of the comments the turn covers; or what was done leaves something to a person: a scam was hidden, personal data was hidden without a private message or is still in public, an action was refused with `team_only`, `topic_off`, `limit` or `paused`, or it is not known whether one was carried out |
| Resolved | something was done with each of them and nothing waits |
| Pending | the person wrote another comment during the turn, whose own turn follows |

The turn covers the comments the person wrote before `comment_id` too, those
that still waited; one its author deleted needs nothing.
`404 {"error": "no_comment"}` means the comment never had a turn. Asked again,
the call answers how the conversation stands.

A turn that never says that it is over is settled 10 minutes after its last
call, by the same rule; one that never began goes to the team 40 minutes after
the comment came. Never set the state of a comment conversation otherwise,
except by a hand-over: a private note with the reason, then Open, as in every
channel, and nothing in public. **Do not quote the comment in the note**, nor
name its author. When the author deletes the comment, the helpdesk erases the
words of every note the agent wrote in the conversation since the comment came.

#### The product of a post

`PUT …/comment/suggested-product {"product_id": "…", "variant_id": null}`
keeps the product the agent believes the post shows, for a person to confirm:
`200 {"suggested_product": Product}`. `409 {"error": "product_confirmed"}`
says that a person chose one already, `404 {"error": "product_not_found"}`
that the store sells no such product, and `502 {"error": "platform_unavailable"}`
that the store did not answer.

#### Events of a comment conversation

- A comment comes as the incoming `message_created` of §2.2, with the same
  rule for a turn. A failed delivery opens the conversation to the team
  (§2.1), as in any channel.
- When a person sends one of the agent's drafts, as it was or edited, the
  outgoing `message_created` of the published reply or of the private message
  carries `content_attributes.inclamo_comment` =
  `{"action_id": "…", "from_draft": true, "conversation_id": 42}`; the agent's
  own carries `"from_draft": false`. `action_id` is the `id` of the action's
  answer, `conversation_id` the comment's conversation, by its display id: a
  private message stands in the person's direct conversation, which is another
  one. The event asks for no turn.
- That event comes only from a connected inbox, and a private message may be
  written into one that is not; when the platform's echo was faster, the mark
  comes in a `message_updated`. So each time a person sends one of the agent's
  **private** drafts, the helpdesk also delivers, as in §2.1:
  `{"event": "inclamo_comment_draft_sent", "account": {"id": 1, "name": "…"},
  "conversation": {"id": 42, "inbox_id": 7}, "comment_id": "905", "action":
  "private_message", "inclamo_comment": {"action_id": "…", "from_draft": true,
  "conversation_id": 42}}`. `conversation` is the comment's; `action` may be
  `send_product`. It comes once the platform took the message, not when it is
  unknown whether it did. It asks for no turn. Count by `action_id`: the message
  may bring the same mark.
- When its author deletes a comment, `message_updated` carries
  `content_attributes.deleted` = `true` and a line in place of the text, for the
  comment's message and for each of the agent's notes erased with it. A service
  that keeps the texts of its turns erases those messages'.

## 6. Labels

Created at connection; an existing label of the same title is left alone.

| Label | Meaning |
| --- | --- |
| `inclamo_handover` | the team has the conversation from the agent |
| `inclamo_resolved` | the agent closed it |
| `inclamo_escalation` | a request was filed for the team |
| `inclamo_error` | the agent failed and handed over |
| `inclamo_limit` | the turn limit was reached, handed over |
| `inclamo_offline` | the shopper wrote through an offline form |
| `inclamo_urgent` | urgent (safety); priority `urgent` with it |
| `inclamo_request_ready` / `inclamo_request_incomplete` | a filed request with all / not all required data |
| `inclamo_intent_<id>` | the request's type; created when first added |

## 7. Who has the conversation

| What happens | The helpdesk does | The agent |
| --- | --- | --- |
| a new conversation in a connected inbox | starts it **Pending**, the bot as its AI assignee (`app/models/conversation.rb:316-333`) | answers |
| the agent hands over (`toggle_status open`) | Open, the AI assignee cleared, auto-assignment may give it to a person | stops |
| a person replies publicly or takes it (assigns; the dashboard's "Take over") | opens it in the same step as the person's action: Chatwoot's assignment service for an assignment while the bot is the AI assignee (`app/services/conversations/assignment_service.rb:16-27`), **our overlay** for a public reply (Chatwoot CE does not, `message.rb:423-433`) and for any other assignment | gets `conversation_status_changed`, stops; a protected reply (§5.4) is refused from that moment |
| a delivery fails (§2.1) | Open, the bot still its assignee (§10.3) | — |
| the agent fails after answering `200` | nothing by itself | sends one message to the shopper through §5.4 **first**, then **hands over with `inclamo_error`** (after the hand-over the protected reply is refused) |
| the shopper writes in a resolved conversation | Pending again (`message.rb:435-444`) | answers |
| the AI agent is disconnected | every Pending conversation Open | gets no more events |

The team finds the agent's conversations under **Pending** in the conversation
list; Chatwoot's default list shows Open.

## 8. Testing against this contract

The helpdesk's end-to-end tests (`e2e/tests/ai-agent-connection.spec.mjs`,
`e2e/tests/ai-reply-ownership.spec.mjs`) run a stand-in agent,
`e2e/stand-in-agent/server.mjs`, that implements this contract by fixed rules
on the shopper's text: "person" or "human" hands over with a note and
`inclamo_handover`; "urgent" sets priority `urgent`, adds `inclamo_urgent` and
hands over; "resolve" replies and resolves; "intent" adds
`inclamo_intent_test`; "slow" holds its reply until the test releases it (or
for a set time), as a model that is still thinking; a message with files gets
a reply naming the files it received and `shopper_files`; anything else gets
a reply. Every reply goes through the protected reply (§5.4), and a
`409 conversation_not_pending` ends the turn without another call. The
`ai-reply-ownership` tests that need the stand-in's log or its token are
skipped against the AI service. Its own tests
(`node --test e2e/stand-in-agent/server.test.mjs`) show that it refuses a wrong
signature, a timestamp older than five minutes and a repeated delivery.

For §1.4 the stand-in keeps the list it was last told, takes no turn outside
it, and can be switched to refuse the change, to stay silent and to answer
`404` as a service without the call; the scenarios are in
`e2e/tests/agent-inbox-selection.spec.mjs`.

For §1.6 the stand-in lists the same invented chat and voice agents for every
connection and switches their personas as an AI service would: the handoff
persona and the last persona on besides it stay on, and the voice agent's
cannot be switched. It logs the `inclamo_persona` a delivery carries, and can
be switched to refuse a change or to answer `404` as a service without the
calls. The scenarios are in `e2e/tests/agent-personas.spec.mjs` and, for the
starters, `e2e/tests/website-widget-experience.spec.mjs`; against the AI
service both skip what only the stand-in's personas can show.

The tests assert what the helpdesk shows and stores, never the agent's words.
The same file runs against the AI service:

1. Run the tests against a helpdesk the AI service can reach (public, HTTPS):
   `HELPDESK_URL`, `E2E_ACCOUNT_ID` and the test users (`STAND_ADMIN_EMAIL`,
   `STAND_ADMIN_PASSWORD`, `STAND_AGENT_EMAIL`, `STAND_AGENT_PASSWORD`), in an
   account that was never connected.
2. Have the AI service issue a connection code for that helpdesk and set it as
   `E2E_AI_CODE`. Optionally set `E2E_AI_REFUSED_CODE` to a code the AI service
   refuses (expired, for example).
3. `npx playwright test tests/ai-agent-connection.spec.mjs` in `e2e/`.

With `E2E_AI_CODE` set, the tests connect with that code and skip what only
the stand-in can show: what it received and with which signature, answering
`503` on purpose, and reading or replying with the bot's token. The
"The AI service refuses the code" test is skipped without
`E2E_AI_REFUSED_CODE`. The AI service has to act on the same kinds of text as
the stand-in (a request for a person, an urgent request, a closing thanks, a
photo) for the handover, urgency and resolution tests to pass.

## 9. Versions

The registration carries `"contract": 1`. A change that breaks a field or a
call of this document raises the number; the AI service refuses a contract it
does not know with a `4xx` and a message.

Additions that change no existing field or call keep the number. The
protected reply (§5.4) is one: an AI service written before it keeps working
through `POST …/messages`, without its protection. Changing the inboxes
(§1.4) is another: an AI service without that call answers it `404`, and the
administrator changes the inboxes by disconnecting and connecting again. A
voice session (§1.5) is a third: an AI service without it answers `404`, and
the website widget says voice is not available. Personas (§1.6) are a fourth:
an AI service without their calls answers `404`, the AI agent page says the
agent does not support personas, and the conversation attribute
`inclamo_persona` (§2.3) is one it may ignore. TikTok Shop conversations
(§5.5) are a fifth: an AI service that does not know them reads `channel` and
`inclamo_channel` as fields it ignores, and answers them as any other
conversation. Comment conversations (§5.6) are a sixth: an AI service gets
none until a store turns "AI answers comments" on, and one that does not know
them has its replies there refused.

## 10. Event examples

Examples for Chatwoot 4.19.1 with the overlay. Identifiers are synthetic;
signed file addresses, tokens and names are omitted.

### 10.1 A widget message with one image

A file the shopper sends from the widget is a message of its own, with
`content` `null`. The top-level `sender` of a shopper has no `type`; the
contact in `conversation.meta.sender` has `"type": "contact"`.

```json
{
  "event": "message_created",
  "id": 13,
  "message_type": "incoming",
  "private": false,
  "content": null,
  "content_type": "text",
  "content_attributes": { "in_reply_to": null },
  "created_at": "2026-11-07T17:30:22.743Z",
  "account": { "id": 1, "name": "E2E" },
  "inbox": { "id": 1, "name": "E2E Website" },
  "sender": { "id": 3, "name": "…", "email": null, "phone_number": null, "contact_type": "lead", "account": { "id": 1, "name": "E2E" } },
  "attachments": [
    { "id": 1, "message_id": 13, "file_type": "image", "extension": "png", "content_type": "image/png", "file_size": 162,
      "width": null, "height": null,
      "data_url": "http://rails:3000/rails/active_storage/blobs/redirect/…/box-front.png",
      "thumb_url": "http://rails:3000/rails/active_storage/representations/redirect/…/box-front.png" }
  ],
  "conversation": {
    "id": 3, "inbox_id": 1, "status": "pending", "priority": null, "labels": [], "channel": "Channel::WebWidget",
    "meta": { "sender": { "id": 3, "type": "contact", "…": "…" }, "assignee": { "id": 3, "name": "AI agent", "type": "agent_bot" }, "assignee_type": "AgentBot", "team": null },
    "messages": ["the last message only, as above"],
    "contact_inbox": { "source_id": "…", "pubsub_token": "…" }
  }
}
```

A new widget conversation also brings Chatwoot's own `template` messages ("Give
the team a way to reach you.", "Get notified by email"), each as
`message_created` and `message_updated`, with no sender: not the shopper's,
no turn.

### 10.2 After the agent hands over

`toggle_status open` on a pending conversation (`bot_handoff!`), in the order
the stand-in received them:

| Event | What changed |
| --- | --- |
| `conversation_opened` | `status` `open` |
| `conversation_status_changed` | `status` `open` |
| `conversation_updated` | `status` `pending` → `open`, `assignee_agent_bot_id` → `null`, `ai_assignee_type` → `null` |
| `message_updated` (each message) | `conversation.status` `open` |
| `conversation_updated` | `assignee_id` → a person: Chatwoot's auto-assignment |

The bot keeps getting the conversation's events after the handover: it is
still the inbox's bot.

### 10.3 A pending conversation after a `503`

The stand-in answered `503`; Chatwoot does not retry it and opens the
conversation (`lib/webhooks/trigger.rb:65-89`):

| Event | What changed |
| --- | --- |
| `conversation_opened` | `status` `open` |
| `conversation_status_changed` | `status` `open` |
| `conversation_updated` | `status` `pending` → `open` |

and an activity message in the conversation (Chatwoot's
`conversations.activity.agent_bot.error_moved_to_open`). Unlike a handover,
**the AI assignee stays**: the conversation is Open, assigned to the bot, and
Chatwoot's auto-assignment does not give it to a person.

## Governed Shopify actions (contract extension)

Staff rights are scoped per operation, independently from AI policy. Existing connection registration and bot-token authentication remain unchanged. A connected AI service can now use these endpoints under `/api/v1/accounts/:account_id/inclamo/ai/conversations/:display_id`:

- `GET /orders`: unambiguously matched customer, recent orders and current policies. The bot is limited to its connected account/inboxes. The helpdesk ignores widget-supplied remembered-customer attributes when matching AI targets.
- `POST /proposals`: `{ request_id, action_name, order_id | customer_id, params, address?, note? }`. Use a unique 8–64 character alphanumeric/hyphen request id and reuse it for delivery retries. Reusing it with different input is refused. Order-less operations omit target ids. Addresses are allowed only for `address`; notes only for note/new-order operations. Parameters follow the existing staff action contract. For item edits omit `expected`: the server calculates it.
- `GET /proposals/:id`: current proposal and underlying action outcome.
- `POST /proposals/:id/execute`: request autonomous execution. This never substitutes for staff approval when any required policy is `propose`.

All operations default to `propose`. Staff review, refresh, approve or reject proposals in the conversation. The exact request and server-calculated summary are bound to a review digest; proposals expire after 15 minutes. Addresses and notes in proposal storage are encrypted. A changed customer, order or connection requires refreshed review. A bot cannot supply a staff identity or grant itself permissions.

Autonomy requires explicit per-operation policy, current connected service/bot/inbox, a pending conversation without a human assignee and verified customer identity. A signed widget identifier must equal the matched Shopify customer GID or that customer's email read from Shopify; a signed contact email cannot authenticate another customer found by phone. Alternatively an administrator can explicitly verify the customer's identity from a proposal. That verification is bound to the channel, matched customer and contact identifiers; changes invalidate it. Merely approving one proposal does not establish ongoing identity trust.

For order operations, allowed fulfillment states and the maximum current order total are required. Refund amounts, calculated edited totals and calculated new-order totals must also fit their applicable limit. Amounts use the connected shop currency. Discount policies set maximum fixed amount and maximum percentage. These limits apply per operation, not cumulatively across a day. Cancellation with a refund requires both cancellation and refund authority; a discounted new order requires both new-order and discount authority. A policy set to `forbidden` also prevents human approval of an AI proposal; staff can still perform independently authorized manual actions.

`accepted` means Shopify accepted the operation; `pending`, `running` and `unknown` must never be described to the customer as completed. An unknown result keeps its original action identifier. The AI endpoint does not reissue its write; common read-only reconciliation can resolve it. An accepted action's private audit note names the AI initiator and the approving person, or labels autonomous execution. Returning an invoice link/code does not itself deliver a customer reply; the AI service must send the appropriate public reply only after checking the result.

Errors such as `approval_required`, `identity_unverified`, `human_takeover`, `amount_limit`, `state_limit`, `policy_forbidden`, `review_changed` and `expired` require a human review or changed verified conditions. `busy` means another proposal request holds the account execution lock; retry the same request id. Service failure/disconnection disables autonomy. Subscription enforcement remains the existing registration/delivery contract: the service must refuse delivery or disconnect when access is lost; the helpdesk cannot independently infer external billing status.

The acceptance simulator exercises these endpoints using the registered bot token inside the isolated test stack. Those results verify this integration contract and Shopify state, not real-model intent recognition or model quality.
