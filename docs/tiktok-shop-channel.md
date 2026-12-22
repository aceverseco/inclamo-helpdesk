# TikTok Shop buyer chat

The helpdesk can receive and answer the messages TikTok Shop buyers send to a
shop, beside the store's other conversations: the team and the AI agent answer
them in the dashboard, and the replies reach the buyer in TikTok. The buyer's
TikTok Shop orders and the shop's live products are read from TikTok Shop.
The behavior is described in
[behavior/tiktok-shop-channel/spec.md](behavior/tiktok-shop-channel/spec.md);
what the AI agent receives for these conversations, in
[ai-connector.md](ai-connector.md) §5.5.

This page is for the operator of an installation. A merchant connects a shop
from the dashboard (Settings, TikTok Shop) once the operator has set it up.

## 1. One TikTok Shop app for the installation

The installation talks to TikTok Shop as one app the operator registers in
TikTok Shop Partner Center. Every account of the installation connects its
shops through that app; a seller authorizes it on TikTok's own page, and no
step asks a seller to copy a code.

In Partner Center, for the app:

1. **API scopes**: Shop Authorized Information, Customer Service
   (`seller.customer_service`, a scope TikTok reviews before granting it),
   Order Information, Fulfillment Basic, Return & Refund Basic
   (`seller.return_refund.basic`) and Product Basic. Without one of them the
   matching part of the channel fails for every shop (the conversations, the
   orders, the tracking, the orders' cancellation, return and refund requests,
   or the products).
2. **Redirect URL**: `https://<your helpdesk domain>/inclamo/tiktok-shop/callback`.
   TikTok sends the seller's browser there after the seller authorized the app.
3. **Webhook URL**: `https://<your helpdesk domain>/inclamo/tiktok-shop/webhooks`,
   with the events `NEW_MESSAGE`, `NEW_CONVERSATION`, `SELLER_DEAUTHORIZATION`
   and `UPCOMING_AUTHORIZATION_EXPIRATION`. TikTok signs each notification
   with the app's secret; the helpdesk refuses a notification without a valid
   signature. It refuses none for its age: TikTok repeats a notification that
   was not accepted for more than half a day and does not say whether the
   repeat carries a new time, and an old one sent again does no harm, as a
   message is taken once, a cancelled authorization counts only once TikTok
   confirms it, a warning only sets the shop's last error, and a new
   conversation only has its messages read again.
4. Note the app's **App key**, **App secret** and **Service ID**, and whether
   the app is registered for the US market or for the rest of the world.

## 2. Settings of the installation

In the instance's environment file (see [install.md](install.md) and
`deploy/env.template`):

| Variable | Value |
| --- | --- |
| `TIKTOK_SHOP_APP_KEY` | the app's key |
| `TIKTOK_SHOP_APP_SECRET` | the app's secret; treat it as a secret |
| `TIKTOK_SHOP_SERVICE_ID` | the app's service id, for the authorization page |
| `TIKTOK_SHOP_AUTH_REGION` | `row` (the default) or `us` |

The channel needs the key, the secret and the service id, all three. While one
of them is missing, or with another region than these two, it is hidden: the
dashboard's menu does not offer it, its settings page, opened by its address,
says TikTok Shop is not set up, and the periodic jobs do nothing. Restart the
helpdesk after changing them.

Encryption must be configured on the installation (it is on every instance
`deploy/install.sh` sets up): a shop's tokens are stored encrypted, and a shop
cannot be connected without it.

## 3. Connecting a shop

An administrator opens Settings, TikTok Shop, and presses **Connect a TikTok
Shop**. TikTok Shop's authorization page opens in the same tab; the seller
signs in with the shop's seller account and authorizes the app. TikTok then
sends the browser back to the callback, which:

1. checks the `state` of the authorization address: signed for the account
   and the administrator, usable once, for 30 minutes, and only in the
   browser that pressed Connect (an HttpOnly cookie). An address forwarded
   to another browser connects nothing;
2. exchanges TikTok's authorization code once and reads the shops the seller
   authorized;
3. makes one API inbox per shop, named "TikTok Shop · <shop name>", with the
   account's administrators as its members. A shop this account connected
   before gets its earlier inbox back, while that inbox exists;
4. gives each new inbox to the account's AI agent, as a new storefront chat
   inbox is given. Without a connected AI agent, or when the AI service does
   not take the inbox, the team answers there, and the settings page says so
   beside the shop;
5. returns to the settings page, which says what happened.

A shop already connected to another account of the installation is refused:
nothing is made for it, and the page says the shop is connected elsewhere.
An authorization started from TikTok's App Store, without the helpdesk's
state, connects nothing: the callback asks to start from the settings page.

The settings page lists the account's shops with their status, the inbox and
who answers there, and, in the last 30 days of TikTok's authorization, when
it ends (connecting the shop again renews it). **Disconnect** stops a shop;
**Connect again** brings a stopped shop back.

The SLA policies (see [sla-timers.md](sla-timers.md)) count only a person's
reply as a first response, so a policy on a shop's inbox would mark every
conversation the AI agent answered alone as missed. The helpdesk therefore
does not add one by itself; an account that wants a 24-hour target for the
conversations its team takes over can add a policy for the inbox.

## 4. What the helpdesk keeps

For each connected shop: TikTok's shop id and name, the shop cipher TikTok's
calls need, the access and refresh tokens (encrypted), the scopes the seller
granted, and an API inbox named after the shop. A shop is connected to at most
one account of the installation at a time.

The helpdesk renews a shop's access token before it runs out: every hour it
renews the tokens that have less than two days left. It also asks TikTok every
ten minutes for messages its webhook may have missed (below), and reads the
shops' live products once a day: title, SKUs, barcode, price and stock as TikTok
has them, so the team and the AI agent find a product by title or SKU. A shop
whose products were never read is read at its first product search. The buyers'
orders are not kept: the conversation's section and the AI agent read them from
TikTok each time, with each order's cancellation, return and refund requests
from TikTok's Return and Refund API (Search Cancellations and Search Returns,
one call each for all the orders shown). When TikTok does not answer for those
requests the orders are still shown; the section says the requests could not be
read, the AI agent receives `after_sales: null`, and the helpdesk logs the
failure without the buyer's data.

The messages the webhook missed are looked for within these bounds:

- in the shop's conversations with a message of the last 24 hours, at most 100
  of them (five pages of TikTok's list). A conversation is read when its latest
  message is not the one it was last read up to;
- in such a conversation, back to the message it was last read up to or 24
  hours, at most 50 messages. A missed message is found under newer ones that
  arrived;
- with at most 30 calls to TikTok a run for a shop, so at most 4,320 of the
  10,000 the Customer Service API allows a day, and 144 on a day nobody writes.
  The conversations a run has no calls left for are read by the next runs;
  those whose latest message the helpdesk does not have go first.

A message beyond these bounds is not read back; the log says when a run met
one of the two limits of pages.

When the seller cancels the authorization in TikTok (once TikTok confirms
that the shop's token no longer reaches the shop, even after renewing it),
when TikTok refuses to renew the token or the authorization runs out, when an
administrator presses Disconnect, or when the shop's inbox is deleted, the
shop's tokens are erased and its inbox stops receiving and sending.
Conversations the AI agent holds there are handed to the team. The
conversations themselves stay, unless the inbox was deleted. If TikTok does
not answer a renewal, or refuses it with a code it does not document while the
access token still works, the shop stays connected and the next hour tries
again. When TikTok warns that the authorization runs out soon, the connection
keeps working and its last error says `authorization_expiring` until the
seller authorizes the app again.

Chatwoot's public inbox API (`/public/api/v1/inboxes/...`) serves nothing of a
shop's inbox: it names a contact by its source id, which for a TikTok buyer is
TikTok's buyer id, so it answers 404 there as for an unknown inbox.

## 5. What a buyer sees

Replies leave as plain text: markdown, links, bare domain names, IP
addresses, email addresses, contact links (`tel:`, `whatsapp:` and the like),
account names (`@name`) and phone numbers are removed, and a reply longer than
2,000 characters is sent as several messages split at sentence boundaries, as
TikTok Shop's messaging rules ask. The dashboard shows a reply as it was
written, so when a person's reply reached the buyer without a link or a contact
detail, a private note under it tells the team what kind of thing was removed,
once per reply and without repeating it.

A phone number is known by how it is written: with a plus or 00, with a leading
0, or in the groups of a Ukrainian, British, German, French, Spanish, Polish or
North American number. Prices, order and tracking numbers, dates and sizes
stay. A run of digits without a leading 0 (`612345678`) stays too, since it may
be an order number.

The AI agent's replies carry TikTok's robot sender role, a person's the
customer service role, and a message no one wrote (an automation's, a greeting)
the system role. Products and orders are sent as TikTok's own product and order
cards, never as links, and only as cards the helpdesk checked for the
conversation (from the conversation's section or the AI agent's cards
endpoint): a card set through Chatwoot's own message API is marked failed and
not sent.

Right before a person's or the AI agent's reply leaves, the helpdesk marks the
buyer's messages as read in TikTok (Mark Buyer Messages as Read): once for a
reply, also for one sent as several messages, and not again until the buyer
writes; Retry of a failed reply marks them again. A message no one wrote does
not mark them. The call has a short time limit (two seconds to connect, two for
the answer), and the reply leaves whatever comes of it: a refusal, a used up
quota or no answer is only noted in the log, by the error's class and TikTok's
code. What such a failure left unread is marked with the reply to the buyer's
next message.

Images (JPG, PNG, GIF or WebP, at most 10 MB) are uploaded to TikTok and sent
after the reply's text. A reply TikTok refuses, one with another kind of
attachment, one with nothing left once its links are taken out, or one TikTok
says the conversation cannot receive now is marked failed with the reason, and
Retry sends only the messages of it that had not left.

A message TikTok did not confirm in time may have reached the buyer. Its echo
on the webhook tells, and Retry does not send it again then. Without the echo,
Retry first looks for the message among the conversation's messages in TikTok,
back to the time it was sent and at most the newest 100: found, it counts as
sent; absent, and at least a minute old, it is sent again. When TikTok does not
answer, or the message is too recent or too far back to tell, Retry sends
nothing and the reply's error says that the outcome is not known. A text is
recognised by its words, a card by its product or order, and an image by the
address TikTok gave it when it was uploaded.

## 6. What arrives in the inbox

A buyer's TikTok conversation with the shop becomes one conversation of the
shop's inbox with the buyer's first message, or with the first reply of a
person of the shop; where the AI agent serves the inbox it starts Pending, as
other conversations do. The buyer's contact holds TikTok's nickname, avatar
and buyer id, never an email address or a phone number.

- The buyer's messages arrive once, however often TikTok delivers them. One
  that cannot be taken when it arrives (TikTok's daily quota is used up, or the
  shop's token is refused until the next renewal) is tried again every hour
  for a day.
  Pictures arrive as attachments; product, order, delivery and return cards
  arrive as a line naming the TikTok product or order; videos are not copied,
  a line says they can be watched in Seller Center.
- The conversation in the helpdesk stays tied to the TikTok conversation it was
  made for. A conversation made by hand, or pointed at another TikTok
  conversation through Chatwoot's own API, reads and sends nothing.
- A reply a person writes in TikTok Shop Seller Center is shown as the shop's
  reply, and the conversation goes to the team.
- The shop's automatic replies and TikTok's chatbot are shown as the shop's
  replies, and TikTok's system lines as activity, without a hand-over.
- Messages TikTok marks as not for display (a rating request, for instance)
  are not shown, and the helpdesk's own replies are never shown twice.

## 7. Testing without TikTok

The end-to-end tests (`e2e/tests/tiktok-shop-channel.spec.mjs`, one test per
scenario of `docs/behavior/tiktok-shop-channel/spec.md`) run against a
stand-in TikTok Shop, `e2e/stand-in-tiktok/server.mjs`. It plays the
authorization server, the signed open API calls the channel makes and the
signed webhook, as TikTok Shop's reference pages describe them, and echoes
every message the helpdesk sends, before or after answering the send. The
stack points the helpdesk at it with `INCLAMO_TIKTOK_SHOP_API_URL` and
`INCLAMO_TIKTOK_SHOP_AUTH_URL`, honoured only with `INCLAMO_E2E=1`, and makes
an app secret for the run. TikTok's authorization page is never opened: the
test answers the browser's visit to it with the helpdesk's callback. The AI
agent is the stand-in agent, whose rules for a TikTok Shop conversation are
described at its `tiktokTurn`.

The stand-in's own tests (`node --test e2e/stand-in-tiktok/server.test.mjs`)
check it against the signature examples of TikTok's pages. Where the pages are
silent the stand-in follows the helpdesk's reading: the numbers of the
deauthorization notification (6) and of the refusal codes for a signature or a
token. Those, and the real seller's authorization, are checked only against
TikTok Shop itself.
