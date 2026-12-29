# Website account contract, version 2

How a hosted helpdesk tells the store app of an account that belongs to a
website and not to a Shopify store: that it is active, suspended or erased. The
app keeps a merchant for the account and answers how many users it may have.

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

At most 16 KiB of JSON. The first four fields are required:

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

Other fields are ignored and kept nowhere. The helpdesk sends no name, e-mail or
account name.

`site_url` is the origin of the account's oldest website inbox. The helpdesk
reads the inbox's address as people write it: `shop.example` and
`https://shop.example/catalog` are both `https://shop.example`, and a host in
another alphabet is sent in its `xn--` form. It is null when there is no such
inbox, when its address is empty, and when that is written with `http://`. An
address that does not read, such as `our new shop`, is not sent at all, so the
app keeps the one it has; the helpdesk's operator is told of it.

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
| `413` | `invalid_request` | The body is over 16 KiB | A bug |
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
| Body | 16 KiB |
| Clock difference | 300 s |
| New merchants | 120 an hour |
| Repeats, suspensions, restorations, erasures | Not limited: none of them may wait |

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
