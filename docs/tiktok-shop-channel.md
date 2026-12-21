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
   Order Information, Fulfillment Basic and Product Basic. Without one of them
   the matching part of the channel fails for every shop (the conversations,
   the orders, the tracking or the products).
2. **Redirect URL**: `https://<your helpdesk domain>/inclamo/tiktok-shop/callback`.
   TikTok sends the seller's browser there after the seller authorized the app.
3. **Webhook URL**: `https://<your helpdesk domain>/inclamo/tiktok-shop/webhooks`,
   with the events `NEW_MESSAGE`, `NEW_CONVERSATION`, `SELLER_DEAUTHORIZATION`
   and `UPCOMING_AUTHORIZATION_EXPIRATION`. TikTok signs each notification
   with the app's secret; the helpdesk refuses a notification without a valid
   signature.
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

Without the key and the secret, or with another region than these two, the
channel is hidden: the dashboard does not offer it, and the periodic jobs do
nothing. Restart the helpdesk after changing them.

Encryption must be configured on the installation (it is on every instance
`deploy/install.sh` sets up): a shop's tokens are stored encrypted, and a shop
cannot be connected without it.

## 3. What the helpdesk keeps

For each connected shop: TikTok's shop id and name, the shop cipher TikTok's
calls need, the access and refresh tokens (encrypted), the scopes the seller
granted, and an API inbox named after the shop. A shop is connected to at most
one account of the installation at a time.

The helpdesk renews a shop's access token before it runs out, every hour. It
also asks TikTok every ten minutes for messages its webhook may have missed,
and reads the shops' products once a day.

When the seller cancels the authorization in TikTok (once TikTok confirms
that the shop's token no longer reaches the shop), when an administrator
presses Disconnect, or when the shop's inbox is deleted, the shop's tokens are
erased and its inbox stops receiving and sending. When TikTok warns that the
authorization runs out soon, the connection keeps working and its last error
says `authorization_expiring` until the seller authorizes the app again. Conversations the AI agent
holds there are handed to the team. The conversations themselves stay, unless
the inbox was deleted.

## 4. What a buyer sees

Replies leave as plain text: markdown, links, bare domain names and email
addresses are removed, and a reply longer than 2,000 characters is sent as
several messages split at sentence boundaries, as TikTok Shop's messaging rules
ask. The AI agent's replies carry TikTok's robot sender role, a person's the
customer service role. Products and orders are sent as TikTok's own product and
order cards, never as links.

Images (JPG, PNG, GIF or WebP, at most 10 MB) are uploaded to TikTok and sent
after the reply's text. A reply TikTok refuses, one with another kind of
attachment, one with nothing left once its links are taken out, or one TikTok
says the conversation cannot receive now is marked failed with the reason, and
Retry sends only the messages of it that had not left.

## 5. What arrives in the inbox

A buyer's TikTok conversation with the shop becomes one conversation of the
shop's inbox with the buyer's first message, or with the first reply of a
person of the shop; where the AI agent serves the inbox it starts Pending, as
other conversations do. The buyer's contact holds TikTok's nickname, avatar
and buyer id, never an email address or a phone number.

- The buyer's messages arrive once, however often TikTok delivers them.
  Pictures arrive as attachments; product, order, delivery and return cards
  arrive as a line naming the TikTok product or order; videos are not copied,
  a line says they can be watched in Seller Center.
- A reply a person writes in TikTok Shop Seller Center is shown as the shop's
  reply, and the conversation goes to the team.
- The shop's automatic replies and TikTok's chatbot are shown as the shop's
  replies, and TikTok's system lines as activity, without a hand-over.
- Messages TikTok marks as not for display (a rating request, for instance)
  are not shown, and the helpdesk's own replies are never shown twice.
