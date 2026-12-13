# AI connector: filing a finished call

Part of the AI connector contract ([ai-connector.md](ai-connector.md), §5.3).

After a call of the AI phone agent ends, the AI service files it in the
helpdesk with **one request**. The helpdesk puts it in the account's **Phone**
inbox as a conversation on the caller's contact, the caller's turns as
incoming messages and the agent's as outgoing ones, the record as a private
note, and shows a call card in the conversation sidebar.

## Request

```
POST /api/v1/accounts/{account_id}/inclamo/calls
api_access_token: <the access token of the connection's agent bot>
Content-Type: application/json
```

Only the agent bot of the account's AI agent connection may file a call. Any
other token, a user's included, is refused. The token is also taken as
`Authorization: Bearer <token>`.

```json
{
  "call_id": "c-17",
  "entry": "inbound",
  "line": "+15550100100",
  "caller": { "phone": "+15550100001", "email": "anna@example.com", "name": "Anna" },
  "ended_at": "2026-11-07T14:03:12Z",
  "duration": 192,
  "outcome": "request",
  "needs_team": true,
  "priority": "urgent",
  "labels": ["inclamo_call", "inclamo_inbound", "inclamo_handover", "inclamo_escalation"],
  "recording_url": "https://example.com/calls/c-17",
  "turns": [
    { "role": "agent", "text": "Hello, you have reached the shop's assistant.", "at": "2026-11-07T14:00:01Z" },
    { "role": "caller", "text": "Hi, a part is missing from my order.", "at": "2026-11-07T14:00:06Z" }
  ],
  "record": "Request for the team · Inbound call · +1 555 010 0001 · 3 min 12 s · Inclamo AI agent\n\nSummary: …"
}
```

| Field | Rule |
| --- | --- |
| `call_id` | required; up to 100 characters of letters, digits, `_ : . -`; the call's key in the account |
| `entry` | `inbound` (to the shop's line), `outbound` (the agent called), `web` (storefront call button) |
| `line` | the shop's line in E.164, or absent (a web call has none) |
| `caller.phone` | E.164, or absent when the call came without a number |
| `caller.email` | the email of the store's customer with that number, when the AI service knows it; used to find the contact, and kept on a new contact when no contact has it |
| `caller.name` | optional, up to 255 characters; used for a new contact only |
| `ended_at` | required; ISO 8601 with its zone (`Z` or an offset) |
| `duration` | whole seconds as a number, up to 1,000,000, optional |
| `outcome` | required; a word of the AI service, up to 50 lowercase letters, digits or `_` (`resolved`, `callback`, `parts_request`, `request`, `transfer_not_answered`, `failed`, `transferred`, `no_conversation`); a word the helpdesk does not know is shown as it is |
| `needs_team` | required, `true` or `false`; it does not set the conversation's status. **Every filed call is stored resolved**, also a call with a request for the team: the team finds those by their labels (`inclamo_handover`, `inclamo_escalation`, `inclamo_callback` and the like) and by `priority` |
| `priority` | `low`, `medium`, `high`, `urgent`, or absent; send `urgent` for an urgent request |
| `labels` | at most 20, each `inclamo_` plus lowercase letters, digits or `_`; a label the account does not list yet is added to its list |
| `recording_url` | https only, up to 1,500 characters, optional; the helpdesk keeps the link and never fetches it |
| `turns` | at most 500, in the call's order, or absent; `role` is `caller` or `agent`; `text` not empty, up to 10,000 characters; `at` optional, ISO 8601 with its zone; a time later than the filing is stored as the time of the filing. The messages carry the turns' times when every turn has one; otherwise they are put one second apart, the last at `ended_at`. The order of the request is always kept |
| `record` | required; up to 8,000 characters; written as a private note of the AI agent after the turns |

## Which contact the call goes to

First match wins:

1. the one contact whose phone number is `caller.phone`;
2. the one contact whose email is `caller.email`;
3. otherwise a new contact with the number, the email and the name, or
   "Unknown caller" ("Website visitor" for a `web` call).

Two or more contacts at step 1 or 2: none is chosen; a new contact gets the call
and the label `inclamo_match_ambiguous`. No number and no email: a new contact
without them and the label `inclamo_no_caller_id`. A contact that existed is
never changed by a call.

One contact of an account holds a number or an email. A new contact therefore
carries the caller's number and email only when no contact has them: the new
contact of an ambiguous match is made without the shared number, which the
call's card still shows. A new contact gets the identifier
`inclamo:customer:<call_id>`.

## Answer

New call, `201`; a call filed before, `200` (nothing is changed, even when the
content differs: the first filing wins):

```json
{ "conversation_id": 412, "contact_id": 9031, "found": false, "matched_by": "phone", "labels_added": [] }
```

`matched_by` is `phone`, `email`, `created`, `anonymous` or `ambiguous`.

Refusals carry the code as `code` and, like the other calls of the connector,
as `error`, with a `message` for a person. They never echo the call's content,
and the helpdesk's log never holds the turns, the record, the caller, the line or the recording link:

| Status | `code` | Meaning | What the AI service does |
| --- | --- | --- | --- |
| 401 | — | not the connection's agent bot: no token, a user's token, another bot's, or the token of a bot removed by a disconnection | stop; the connection needs attention |
| 409 | `not_connected` | the token is an agent bot's, but the AI agent is not connected in this account or its Phone inbox is gone | retry on its schedule |
| 422 | `invalid_call` | a field breaks its rule, or there are more than 20 labels | do not retry the same body |
| 422 | `invalid_label` | a label without the `inclamo_` prefix or of another form | do not retry the same body |
| 422 | `too_large` | more than 500 turns, a turn over 10,000 characters, or the record over 8,000 | file again in the short form (no turns, short record) |

Disconnecting the AI agent removes its bot and the bot's token at once
([ai-connector.md](ai-connector.md) §1.3), so a call filed after a disconnection
is answered `401`, not `409`: the next connection has a new bot and a new token.

## What the helpdesk never does with a call

- Send a message, email or webhook to the caller. The Phone inbox has no
  webhook URL and no agent bot.
- Wake the agent bot: no agent bot event for the messages of a filed call.
- Notify a teammate per turn, or assign the call: it is filed resolved, so
  Chatwoot's automatic assignment leaves it alone. A teammate who replies to
  the caller or reopens the conversation takes it from there.
- Store a payment card number: digit runs of 13 to 19, with nothing or up to
  three spaces, dashes, dots, commas or slashes between the digits, that pass
  the Luhn check are stored as
  `[card number removed]`, in a turn, the record and the caller's name.
- Change an existing contact.

The merchant's own webhooks and automation rules see the call's conversation
and its record note, not each turn.

## What the team sees

The conversation in the Phone inbox, on the caller's contact next to their
chats, resolved; the turns as a chat; the record as the last private note;
labels and priority as sent; and a "Call" section in the conversation sidebar
with the entry, the line, the caller's number, the duration, the end time, the
outcome in words, how the contact was found, and the recording link.

The same fields are the conversation's custom attributes `inclamo_call_entry`,
`inclamo_call_line`, `inclamo_call_caller`, `inclamo_call_duration` (seconds),
`inclamo_call_ended_at`, `inclamo_call_outcome`, `inclamo_call_matched_by` and
`inclamo_call_recording`. They are defined in the account when the AI agent is
connected (with the first call, for an account connected earlier), so
conversation filters and automation rules can use them.

## Slack

Off by default. When it is on for an account, each call filed for the first
time (answered `201`, not `200`) posts **one message** in the channel of the
account's Slack integration, so the team sees calls in the channel where
Chatwoot already posts the website's chats. Chatwoot's own integration posts
nothing for a call: the turns are records, and the record is a note.

It is on for an account when both hold:

1. The environment of the helpdesk's web and worker processes has
   `INCLAMO_CALL_SLACK_ACCOUNTS` with the account's id: ids separated by
   commas, for example `INCLAMO_CALL_SLACK_ACCOUNTS=1,7`. Empty or unset, it
   is off for every account.
2. The account's Slack integration (**Settings → Integrations → Slack**) is
   connected and a channel is chosen. The integration needs Chatwoot's Slack
   app on the installation (`SLACK_CLIENT_ID`, `SLACK_CLIENT_SECRET`). The
   message goes with the integration's own token, as Chatwoot's messages do.

The message, in English:

```
*Call to the shop's number* · Phone · 3 min 12 s · Request for the team
Name: Anna

Request for the team · Inbound call · [number removed] · 3 min 12 s · Inclamo AI agent

Summary: …

Open the conversation
```

- the first line: how the call came in, the inbox, the duration and the
  outcome in words (a word the helpdesk does not know is shown as it is);
- the caller's name, when the call gave one and the contact is new (not
  "Unknown caller" or "Website visitor"). A call found on a contact by its
  number or email shows no name: the contact keeps the name it had, which the
  call did not give;
- the record, cut at 3,000 characters;
- a link to the conversation in the helpdesk (`FRONTEND_URL`); without
  `FRONTEND_URL`, the conversation's number.

Never in the message: the caller's number, the shop's line, an email address,
the turns, the recording link or any other link the call carries. In the
record and the name, every link (`https://…`, `www.…` or a host with a path,
such as a link to the call's transcript and recording at the end of a record)
reads `[link removed]`, every email address `[email removed]`, and every run of
seven or more digits (with or without `+`, and with spaces of any width,
dashes of any length, dots, slashes or brackets between them) `[number
removed]`, unless it is a date of this century or the last, with or without
the hour, and does not end with the last seven digits of the caller's number
or the shop's line. A bare domain, such as a site's name, stays. A long order
or tracking number is removed too; the conversation keeps it.

### The call's thread

The message is the call's Slack thread, as the first message of a website
chat is the chat's: one thread per conversation. From then on Chatwoot's
integration treats the call as it treats a chat:

- the conversation's later messages are posted in the thread: a status
  change, an assignment, a label, a note of the team (`private: …`) and a
  reply of the team. Neither the turns nor the record are ever posted there:
  the turns are written without events, and the record's note carries a Slack
  mark when the call is filed, so Chatwoot leaves it alone;
- a reply in the thread is added to the call's conversation, by the teammate
  whose email matches the Slack user, or under the Slack user's name. A reply
  that starts with `note:` or `private:` becomes a private note. Any other
  reply is a reply of the team in the Phone inbox, which has no channel: it
  reaches nobody, unless the account has the feature
  `email_continuity_on_api_channel` (off by default), with which Chatwoot
  emails it to a caller whose contact has an email;
- with the integration's **Slack thread behaviour** set to **Alerts only**, a
  reply in the thread stays in Slack, as it does for chats.

The Phone inbox is not one the AI agent answers in, so a reply in the thread
never hands anything to the AI agent or from it.

When the conversation already has a thread (Chatwoot posted a message of the
call first, such as the assignment of an automation rule), the call's message
goes into that thread and the thread stays.

While the helpdesk posts the call's message, it holds Chatwoot's lock on the
conversation's Slack messages for up to 20 seconds, longer than it waits for
Slack (5 seconds to connect, 10 for the answer), so a message Chatwoot posts
for the call then waits and goes into the call's thread. Chatwoot holds that
lock for at most one second while it posts a message of its own, and the
helpdesk tries the call's message again three seconds after finding the lock
held. So if Slack answers Chatwoot more slowly than that at the moment the
call's message is posted, the conversation can still get a second top-level
message: the conversation then keeps Chatwoot's thread, and a reply under the
call's message stays in Slack. One thread per conversation holds as far as
Chatwoot's lock allows.

### When Slack does not take the message

A message Slack does not take (the channel is archived, the app is not in it,
the token was revoked, Slack did not connect within 5 seconds or answer within
10, or Slack failed in a way that may have posted it) is not tried again: the call is filed either way, and the worker's log reads
`call conversation <id>: not posted to Slack: <error class>`, without any part
of the call. Chatwoot turns the integration off on such an error the next time
it posts a chat. The one exception is Slack's rate limit (HTTP 429, or the
error `ratelimited`), which says nothing was posted: the message is tried
again after the wait Slack names (at most 5 minutes, 30 seconds when it names
none), up to five more times, and the log reads `not posted to Slack yet`.

## Testing against this contract

`e2e/tests/call-conversations.spec.mjs` files the invented calls of
`e2e/fixtures/calls/` with the stand-in agent's token and reads the dashboard.
