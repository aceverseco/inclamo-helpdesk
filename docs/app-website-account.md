# Website account contract, version 2

How a hosted helpdesk tells the store app of an account that belongs to a
website and not to a Shopify store: that it is active, suspended or erased. The
app keeps a merchant for the account and answers how many users it may have. Since
[section 10](#10-the-articles-the-move-of-a-site-and-the-agent) it also says what the
account's AI agent answers from, and the app calls the helpdesk about the account.

It is one more address of the provisioning contract between the two, in the
direction of the store key's request: the helpdesk calls the app. What the
helpdesk promises is the behavior contract
[website-account-notice](behavior/website-account-notice/spec.md); the
operator's side is in
[app-provisioning-setup.md](app-provisioning-setup.md#what-the-store-app-is-told-of-website-accounts).

## 1. The address

```
PUT {INCLAMO_APP_URL}/accounts/{account_id}
```

- `INCLAMO_APP_URL` is the app's public address with `/helpdesk`, so the full
  path is `/helpdesk/accounts/42`. HTTPS only.
- `account_id` is the helpdesk's account id: a whole number from 1 to
  2147483647, without a sign or leading zeros.
- Only for website accounts: made by a sign-up, or by the operator's command. An
  account the app made itself (`PUT stores/{shop}`) is never sent here.
- Any other method is answered `405`. There is no `GET`: the same `PUT` is a
  harmless question.

The helpdesk follows no redirect.

## 2. Who is asking

The signature of the provisioning contract, unchanged:

| Header | Value |
| --- | --- |
| `Content-Type` | `application/json` |
| `X-Inclamo-Timestamp` | Unix time in seconds |
| `X-Inclamo-Request-Id` | A UUID, one for one intention; a retry keeps it |
| `X-Inclamo-Signature` | `sha256=` and the hex HMAC-SHA256 of the signed text under the installation's shared secret |

The signed text is `<timestamp>.<request id>.PUT.<path>.<raw body>`, the path as
the app sees it, with `/helpdesk`. The timestamp may differ from the app's clock
by 300 seconds at most, either way. The app accepts the installation's current
secret and, during a rotation, the previous one. The secret is the one the
installation already shares with the app (`INCLAMO_APP_PROVISIONING_SECRET`);
there is no new one.

Worked example, with the secret `test-secret-not-for-production-0123456789abcdef`:

```
PUT /helpdesk/accounts/42
X-Inclamo-Timestamp: 1800007260
X-Inclamo-Request-Id: c2a7f0b4-3d5e-4f61-8a92-7b1c0d9e6f53

{"contract":2,"helpdesk_url":"https://helpdesk.example.com","state":"active","created_at":"2027-01-15T10:00:00Z"}
```

has the signed text

```
1800007260.c2a7f0b4-3d5e-4f61-8a92-7b1c0d9e6f53.PUT./helpdesk/accounts/42.{"contract":2,"helpdesk_url":"https://helpdesk.example.com","state":"active","created_at":"2027-01-15T10:00:00Z"}
```

and signs to

```
X-Inclamo-Signature: sha256=aa6f76eba93a132e7934f915d2d6b05e8d7c5e283a8ce5f8843cd9fcb53d47b7
```

## 3. The request

At most 512 KiB of JSON; an app from before section 10 takes 16 KiB. The first four
fields are required:

```json
{
  "contract": 2,
  "helpdesk_url": "https://helpdesk.example.com",
  "state": "active",
  "created_at": "2027-01-15T10:00:00Z",
  "site_url": "https://example.com"
}
```

| Field | Rule |
| --- | --- |
| `contract` | `2` |
| `helpdesk_url` | The installation's public address. Its origin must be the origin of an installation whose secret signed the request |
| `state` | `active`, `suspended` or `erased`: what the account is in the helpdesk at the moment of sending |
| `created_at` | The account's creation time, ISO 8601 with a zone, the same in every request; compared to the second |
| `site_url` | Optional. The `https:` origin of the account's site; null removes it, absent leaves what is kept. An app that does not read it yet ignores it |

Those of section 10 come with them. Other fields are ignored and kept nowhere. The
helpdesk sends no name, e-mail or account name.

`site_url` is the origin of the account's oldest website inbox. The helpdesk
reads the inbox's address as people write it: `shop.example` and
`https://shop.example/catalog` are both `https://shop.example`, and a host in
another alphabet is sent in its `xn--` form. It is null when there is no such
inbox, when its address is empty or written with `http://`, and when that is
nobody's own website: the helpdesk's, which the inbox of an account without a
site carries, or one of a service on which many people have a page each, such as
`instagram.com`. An address that does not read, such as `our new shop`, is not
sent at all, so the app keeps the one it has; the helpdesk's operator is told of
it.

## 4. What the app does

The app holds an account in one of four ways: unknown, live, suspended, erased.

| The app holds | `active` | `suspended` | `erased` |
| --- | --- | --- | --- |
| Unknown | Makes the merchant: `201` `created` | `200` `none`, makes nothing | `200` `none` |
| Live | `200` `existed` | `200` `suspended` | `409` `account_active` |
| Suspended | `200` `restored` | `200` `suspended`, nothing changes | `200` `erased` |
| Erased | `409` `account_erased` | `409` `account_erased` | `200` `erased` |

## 5. The answers

All answers are JSON with `Cache-Control: no-store`.

`201`, and `200` for an account that has a merchant:

```json
{ "contract": 2, "account_id": 42, "outcome": "created", "state": "active", "plan": "free", "userLimit": 5 }
```

- `outcome`: `created`, `existed`, `restored` or `suspended`. `state`: the state
  the app now holds.
- `plan`: `free`. Today no other value is possible for a website account.
- `userLimit`: the key of `PUT stores/{shop}` in version 2, the same meaning. The
  helpdesk applies it to the account.
- `site_url`: `taken`, `none` or `refused` (not a public `https:` origin). A
  refused address does not stop the rest. An answer without it means an app that
  does not read the address yet.

`200` with nothing held:
`{ "contract": 2, "account_id": 42, "outcome": "none" }`, or `"erased"`. No state,
no plan, no limit.

The app's merchant id is not in the answer: both sides name the account by the
helpdesk's id.

## 6. Refusals

The body is `{ "error": "<code>", "message": "<English line for the operator>" }`.
The checks run in this order, and a refusal changes nothing.

| Status | `error` | When | The helpdesk |
| --- | --- | --- | --- |
| `404` | none, plain text | The helpdesk's screens are off on this instance of the app, or the app does not have this address yet | Alarm; later |
| `405` | `method_not_allowed` | Not `PUT` | A bug |
| `413` | `invalid_request` | The body is over 512 KiB, or 16 KiB in an app from before section 10 | A bug |
| `404` | `not_found` | The path's account id does not read | A bug |
| `401` | `unauthorized` | No known secret verifies, or the timestamp is out of the window; no detail | Alarm; no retry in place |
| `422` | `contract_unsupported`, `invalid_request` | Not version 2; a field is missing or does not read | Alarm; no retry in place |
| `403` | `installation_mismatch` | `helpdesk_url` is not the address of an installation whose secret signed | Alarm; no retry in place |
| `409` | `request_id_reused` | This very signed request was taken already | Send again with a new signature |
| `409` | `account_has_merchant` | Another merchant holds the account | Alarm; stop |
| `409` | `account_mismatch` | The recorded creation time is another | Alarm; stop |
| `409` | `account_active` | `erased` for an account the app holds live | Alarm; send `suspended`, after its 2xx `erased` |
| `409` | `account_erased` | `active` or `suspended` for an erased account, also one erased while the `active` was in progress | Alarm; stop. For an account that is gone from the helpdesk too it confirms the erasure: nothing more is sent |
| `403` | `website_accounts_off` | A new account, and the installation is not the default one, or this instance of the app sells no plan | Alarm; later |
| `429` | `rate_limited`, with `Retry-After` | A new account, and 120 were made within the last hour | Wait `Retry-After` |
| `503` | `unavailable`, with `Retry-After: 60` | A base of the app does not answer | Wait `Retry-After`, with `suspended` and `erased` 5 minutes at most |

"A bug" is told to the operator like every other refusal and tried again an hour
later. A success that is not an answer of this contract, for this account and the
state that was sent, is no confirmation.

## 7. Repeats and retries

- **One intention, one request id.** A retry keeps the id and takes a new
  timestamp and signature. The app answers it like a first request. Only an exact
  copy (same id, same timestamp) is refused.
- **Sign-up never waits for the app.** The row that marks a website account,
  written in the transaction that makes it, is the queue: a job of the helpdesk
  that runs every minute finds it and sends. The person works in the helpdesk
  whether or not the app has answered. An account deleted before the job has seen
  it is never told, and the app then holds nothing of it.
- **Timing.** The helpdesk waits 10 seconds for an answer. On no answer or a 5xx
  without `Retry-After` it tries up to 3 times, 1 and 3 seconds apart. Then it
  tries later, at least once a day, until a 2xx or a code marked "stop".
- **State at the moment of sending.** Each attempt reads the account's current
  state. One request at a time for one account. A state that changed after a
  refusal is sent at once and does not wait for the time of the next try. Only a
  time the app named itself is kept, by `suspended` and `erased` for 5 minutes at
  most.
- **`erased` goes after a confirmed `suspended`.** The account is gone from the
  helpdesk by then, so its id and `created_at` are kept with the queued request.
  If the app never heard of the suspension, it answers `account_active`, and the
  helpdesk sends `suspended` first.
- **A lost answer** needs no care: the repeat says `existed` and carries the same
  facts.
- **Another address** of the site is a request of its own, with the state the
  account has. While the app does not read addresses, it is sent again once a day.
- **After a restore from a backup** the helpdesk's operator has every account told
  again, with the state it has in the restored helpdesk. New accounts then get ids
  above those the app may hold: no id is used for a second account.

## 8. Limits

| What | Value |
| --- | --- |
| Body | 512 KiB; 16 KiB in an app from before section 10 |
| Clock difference | 300 s |
| New merchants | 120 an hour |
| Repeats, suspensions, restorations, erasures | Not limited: none of them may wait |
| The app's requests about one account (section 10, parts 2 and 3) | 30 an hour |

The number of sign-ups per person or address is the helpdesk's to limit; the app
sees no person.

## 9. Suspension and erasure

- `suspended`: the merchant is served nothing, from the answer on. Nothing is
  deleted, however long it lasts.
- `active` after it: the same merchant, the same plan. Nothing is made anew.
- `erased`: only after `suspended`. A website account can also be deleted while it
  is active, by an operator in Chatwoot's super admin console; the helpdesk then
  sends `suspended`, waits for its 2xx and sends `erased`. The app deletes its own
  rows before it answers; the rest is deleted within 30 days. What stays is a row
  with the account's id and dates. It cannot be undone, and the account id is
  never accepted again.
- The app never erases a website account by itself, and never asks the helpdesk
  to.

## 10. The articles, the move of a site and the agent

What the AI agent of such an account answers from, and how the app connects it:
still version 2, with two addresses more, which the app calls. What this section
does not name is as above: the headers, the signature, the order of the checks, the
codes, the waits. A character is a Unicode code point. What the helpdesk promises is
the behavior contract
[website-account-agent-connection](behavior/website-account-agent-connection/spec.md).

### Part 1. The account, helpdesk to app

```
PUT {app}/helpdesk/accounts/{account_id}
```

The body may be up to 512 KiB at this address. An app from before this part refuses more than 16 KiB with `413`, and the
account's state with it: so the app is released first and rolled back last. New fields, each optional and read only with
`active`; an absent one changes nothing:

| Field | Rule |
| --- | --- |
| `articles` | All the agent may answer from, in the order it gets them: the account's published articles as they are live, never an unpublished change. The helpdesk leaves whole articles out until they are 500 or less, with 40,000 characters or less of titles and contents together. `[]`: nothing to answer from |
| `move_site` | The moment (ISO 8601 with a zone, whole seconds, compared to the second) somebody asked to move the site of `site_url` into articles, while no answer to it has come; null when nobody asks. The moment is the wish's name: a later one takes the place of an earlier one, the same one again changes nothing |
| `language` | The account's language, `en` or `uk`; anything else is `en`. Used when the first settings are written |
| `connect_agent` | `true`: an administrator asks to connect again the agent he disconnected. Any other value is ignored |

```json
{ "contract": 2, "helpdesk_url": "https://helpdesk.example.com", "state": "active", "created_at": "2027-01-15T10:00:00Z",
  "site_url": "https://example.com", "language": "en", "move_site": null,
  "articles": [{ "id": 7, "title": "Delivery", "content": "We deliver on weekdays." }] }
```

- Another `site_url` by itself reads and moves nothing.
- For an account the app holds as active the four required fields alone are a question and change nothing; another one they
  would make or restore. The helpdesk asks when an administrator opens the page of the AI agent, or setup while no agent is
  connected, and only while the last state the app confirmed is `active` and no other request for the account is on its way.

The answer has the words for what came, and two parts more:

```json
{ "contract": 2, "account_id": 42, "outcome": "existed", "state": "active", "plan": "free", "userLimit": 5,
  "site_url": "taken", "articles": "taken", "move_site": "none",
  "agent": { "state": "answers", "until": null },
  "allowance": { "tickets": { "used": 12, "of": 50 }, "replies": { "used": 64, "of": 800 },
                 "voice_minutes": { "used": 7, "of": 30 }, "until": "2027-02-01T00:00:00Z" } }
```

- `articles`: `taken`, the app holds this set or one sent later; `refused`, it is not of the form above, and the rest of the
  request is done. `move_site`: `taken`, or `none` for null.
- No word for a field that was sent: this app does not read it, or does not serve this account yet. The helpdesk sends
  everything again a day later, or at its operator's command.
- `429` `rate_limited` with `Retry-After`, and nothing done, also for the 101st changed set of a live account within 24 hours.
- `agent.state` is the first of these that is true:

| State | Means |
| --- | --- |
| `off` | The AI is not served to this account, whatever articles it has |
| `paused` | The month's tickets or its AI replies are used, or the free AI of all accounts has reached its sum; `until` is the moment it goes on |
| `starting` | The app waits for the first articles, or the agent is being made or connected |
| `answers` | Nothing on the app's side keeps it from answering |

- That there is no article, that a person disconnected the agent or that it stands in no website chat the helpdesk knows by
  itself, and the app does not say it.
- `until` is null but with `paused`. Used voice minutes alone are seen in `allowance`. Voice has minutes of its own: a pause
  by `account` or `replies` does not stop it.
- `allowance.replies`, optional: the AI replies in the chat of this month, over all tickets together. One reply is one turn
  of the agent, however many messages it posted. Absent or not of this form: this app does not count them, does not serve the
  account or could not read them, and the page says nothing of them. A helpdesk that does not know the field ignores it.
- A failure to read `agent` or `allowance` leaves that part out and stops nothing else. An answer without both means an app
  that does not know them.
- `paused_by`, optional and only with `paused`, stands beside `until` and says whose limit the pause comes from, so that the
  page tells an administrator what goes on meanwhile. When several are true it is the first of `everyone`, `replies`,
  `account`. Absent, null or a value the helpdesk does not know: the page says that the free AI is used up until that day,
  and no more.

| `paused_by` | Means |
| --- | --- |
| `account` | The account's own tickets of the month are used: the agent goes on in the conversations it has begun, and new ones go to the team |
| `replies` | The account's own AI replies of the month are used: until `until` the agent answers in no conversation, the begun ones included, and the team answers them all |
| `everyone` | The one limit of all free accounts is reached: the agent answers nobody |

```json
"agent": { "state": "paused", "until": "2027-02-01T00:00:00Z", "paused_by": "account" }
```

### Part 2. The pages of the site, app to helpdesk

```
PUT {helpdesk}/inclamo/provisioning/accounts/{account_id}/site-pages
```

Signed like the addresses of a store. At most 512 KiB. Each reading of the site has a request id of its own.

```json
{ "contract": 2, "move_site": "2027-01-15T10:00:00Z", "site_url": "https://example.com", "outcome": "read",
  "pages": [{ "ref": "/delivery", "title": "Delivery", "content": "## When\n\nWe deliver on weekdays." }],
  "left_out": [{ "ref": "/terms", "title": "Terms", "reason": "too_long" }], "left_out_count": 1 }
```

```json
{ "contract": 2, "move_site": "2027-01-15T10:00:00Z", "site_url": "https://example.com", "outcome": "unreadable",
  "reason": "moved", "leads_to": "shop.example.com" }
```

| Field | Rule |
| --- | --- |
| `move_site` | The wish this answers, as it came in part 1 |
| `site_url` | The address that was read, an `https:` origin; null with `no_address` |
| `pages` | 1 to 50, the most useful first. `ref`: the page's path with its query, 1 to 1,000 characters, each once, its name on the host of `site_url` for good. `title`: 1 to 255 characters. `content`: Markdown without HTML, 1 to 20,000 characters |
| `left_out` | Up to 100 pages that are not among `pages`, with `too_long`, `too_many`, `no_text`, `no_answer`, `forbidden` or `not_found`; `title` where it is known. An entry that does not read is passed over and refuses nothing. `left_out_count`: all of them |
| `reason` | With `unreadable`: `moved` (to the host in `leads_to`), `refused` (the site turns our reader away), `forbidden` (its `robots.txt`), `not_found`, `no_text`, `too_long` (each page with text is longer than an article may be), `no_address`, and `no_answer` for everything else |

| Answer | Means | The app |
| --- | --- | --- |
| `200` `{ "contract": 2, "account_id": 42, "outcome": "taken" }` | The articles are made, or the failure is written down | Ends the wish |
| `200`, `"outcome": "existed"` | This wish was answered before; nothing is changed | Ends the wish |
| `409` `move_superseded` | This wish is not open: there is a later one, or none | Ends the wish |
| `404` `no_account` | Not a website account, a store's included | Ends the wish; alarm |
| `409` `account_suspended` | | Waits for its next try |
| `422` `invalid_request` | A field is not as above, `left_out` aside; nothing is taken | Ends the wish; alarm |

Which article is made, replaced or left alone is the helpdesk's rule. An article a person changed, unpublished or deleted is
never written by this request.

### Part 3. The agent of an account, app to helpdesk

```
PUT | GET | DELETE {helpdesk}/inclamo/provisioning/accounts/{account_id}/agent
```

The headers, the signature, the bodies, the answers, the errors and the time limits are those of
`…/stores/{shop_domain}/agent`, with these differences:

- only for a website account; any other, a store's included, is `404 no_account`;
- a new connection is attached to every website inbox of the account without another bot; none is no error, `inbox_ids` is
  empty then;
- while the account has no store, the bot of a new connection is named "Automated assistant" («Автоматичний помічник» where
  the account's language is Ukrainian): visitors read the name beside the agent's replies. A store's is "AI agent".

When the inbox the agent stands in is deleted and made anew, the helpdesk itself gives the new one to the agent, by the
change of inboxes of the AI connector, and the app does nothing for it.

### Signed examples

With the secret of the example above. The signed text is the same too,
`<timestamp>.<request id>.<METHOD>.<path>.<raw body>`, and each body is one line
without a break at its end.

Part 1, sent at 2027-01-15T10:02:00Z:

```
PUT /helpdesk/accounts/42
X-Inclamo-Timestamp: 1800007320
X-Inclamo-Request-Id: 5b0e7c1a-94d2-4f3b-8e67-1c2d3a4b5f60
X-Inclamo-Signature: sha256=49a1dc6d42329057b0ac31c154e6b5e07fcb4cf33e18988852e2521702095daa

{"contract":2,"helpdesk_url":"https://helpdesk.example.com","state":"active","created_at":"2027-01-15T10:00:00Z","site_url":"https://example.com","language":"en","move_site":null,"articles":[{"id":7,"title":"Delivery","content":"We deliver on weekdays."}]}
```

Part 2, sent at 2027-01-15T10:03:00Z:

```
PUT /inclamo/provisioning/accounts/42/site-pages
X-Inclamo-Timestamp: 1800007380
X-Inclamo-Request-Id: 0d9f2b6e-7a14-4c85-9b3f-6e5d4c3b2a10
X-Inclamo-Signature: sha256=a59a25591618dcc9110337f5cbd649f624b5c5f6e4edda48a3c8035ba02e8190

{"contract":2,"move_site":"2027-01-15T10:00:00Z","site_url":"https://example.com","outcome":"read","pages":[{"ref":"/delivery","title":"Delivery","content":"## When\n\nWe deliver on weekdays."}],"left_out":[{"ref":"/terms","title":"Terms","reason":"too_long"}],"left_out_count":1}
```

Part 3, sent at 2027-01-15T10:04:00Z:

```
PUT /inclamo/provisioning/accounts/42/agent
X-Inclamo-Timestamp: 1800007440
X-Inclamo-Request-Id: e41c8a3d-2f70-4b96-a5d8-90b7c6d5e4f3
X-Inclamo-Signature: sha256=4d59bc6c917ef9dcb2c61cd03f0f92c86045142e18c38eaec87133a161bcd42f

{"contract":2,"service_url":"https://agent.example.com/helpdesk","token":"one-time-pairing-token"}
```

`GET` and `DELETE` have no body: their signed text ends with the dot after the path.
