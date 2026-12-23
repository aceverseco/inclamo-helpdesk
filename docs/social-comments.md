# Comments under Facebook and Instagram posts

The helpdesk can receive the comments people write under a store's Facebook
and Instagram posts and ads, and the team can answer them there: a public
reply, one private message, hide, like and delete. Each connected Page or
Instagram account gets an inbox for its comments, and each commenter one
conversation per post. The behavior is described in
[behavior/social-comments/spec.md](behavior/social-comments/spec.md).

This page is for the operator of an installation. It is off by default.

## 1. Meta's app

Comments use the Meta app the installation already has for Messenger
(`FB_APP_ID`, `FB_APP_SECRET`); comments stay off without its secret, because
unsigned events could not be told from Meta's then. In Meta's dashboard, for
that app:

1. **Webhooks, Page**: subscribe the app to the field `feed`, beside the fields
   of messages.
2. **Webhooks, Instagram**: subscribe the app to the field `comments` once the
   app has Advanced Access to `instagram_manage_comments`. Before that Instagram
   sends no such events, and the helpdesk reads the comments every five minutes.
3. **Permissions**, beside those of direct messages:

| Permission | For |
| --- | --- |
| `pages_read_user_content` | reading comments under the Page's posts, deleting them |
| `pages_manage_engagement` | the public reply and the like on Facebook |
| `instagram_manage_comments` | on Instagram: reading, the public reply, the private message, hiding, deleting |
| `instagram_manage_engagement` | the like on Instagram |

Until Meta grants them to the app, only people with a role on the app can give
these permissions. The trial list below keeps every other store's sign-in as it
was.

## 2. Settings of the installation

In the instance's environment file (see [install.md](install.md) and
`deploy/env.template`):

| Variable | Value |
| --- | --- |
| `INCLAMO_COMMENTS_FACEBOOK` | `true` turns on the comments of connected Facebook Pages |
| `INCLAMO_COMMENTS_INSTAGRAM` | `true` turns on the comments of the Instagram accounts linked to those Pages |
| `INCLAMO_COMMENTS_TRIAL_ACCOUNTS` | the account ids that see the section and are asked for the permissions, separated by commas; `*` for every account, once Meta granted them. Empty: no account |

Restart the helpdesk after changing them. An Instagram account connected with
Instagram's own sign-in, not through a Page, has no comments here.

## 3. Pages and their inboxes of comments

For each Page connected in an offered account the helpdesk makes an inbox named
"Comments · " and the Page's name, with the members of the Page's own inbox, and
one more for the Instagram account linked to the Page. A Page connected before comments were
turned on gets its inbox within five minutes, one connected later at once. Who
joins or leaves the Page's inbox afterwards joins or leaves its inboxes of
comments too. These inboxes are the team's: the AI agent does not answer in them
and is not offered them, and an SLA policy for all inboxes leaves them out.

The comments of a Page or an Instagram account go to one account of the
installation: the first one whose connected token Facebook confirms as the
Page's own. When a second one connects the same Page, the comments stay with the
first, the second is told so in its section, and it receives them within five
minutes after the first disconnects the Page. Messages are Chatwoot's and are not
affected.

The section lists each Page and Instagram account and says when its comments are
not received, why and since when. An administrator can turn the comments of one
off and on there, sign the Page in again, and have it checked at once:

| Shown | What to do |
| --- | --- |
| The Page's inbox was deleted | Connect the Page again; its comments go on in the same inbox |
| Facebook no longer accepts the Page's sign-in | Sign the Page in again |
| The Instagram account is no longer linked to the Page | Link it on Facebook and connect the Page again |
| Connected with Instagram's own sign-in | Connect the Page the account is linked to |
| Another account of this helpdesk receives the comments of this Page | Disconnect the Page there, or answer its comments there |
| Facebook has not confirmed the connected Page yet | Nothing: the helpdesk asks again every five minutes |
| New comments do not arrive at once | Facebook refused the subscription to `feed`; messages stay subscribed. Sign the Page in again and allow the permissions asked for |
| Comments cannot be read | The reason is shown beside it. The helpdesk goes on trying every five minutes; a missing permission needs a new sign-in |

A new sign-in is noticed within five minutes. After a break for that reason,
comments written meanwhile open conversations too, unless they are read more
than a day late. After any other break, and after an account was turned off, only
comments written from then on do.

## 4. What is sent to Meta

The helpdesk calls Meta's Graph API with the Page's own token, which stays
where Chatwoot keeps it, and signs each call with the app's secret. It sends
what a team member does (the text of a reply or of a private message, the id of
the comment to hide, like or delete) and asks for the posts and comments of the
connected accounts. It subscribes the Page to `feed` and keeps the fields the
Page already has. Nothing is published that a person did not send.

A comment comes with Meta's event, and the posts of the last 30 days are read
beside that: every ten minutes on Facebook, every five on Instagram. That reading
finds what no event told: a missed comment, an edit or a deletion on Instagram, a
comment hidden in Meta's own apps. When two readings in a row fail, the section
says which account is not read, why and since when. Comments under a live video
are not shown. Comments under an Instagram post older than 30 days that the
helpdesk does not hold come only with Meta's events. The log says how each comment came and how long after it was
written: `facebook comment <id> received by webhook, 4 s after it was written`.

## 5. What the helpdesk keeps

For each post: its caption, link, preview address and the product a person
confirmed for it. For each comment that opened a conversation: its text, its
author's name and id, when it was written and what was done with it. A comment
written before comments were turned on, or read more than a day late, is only
counted: neither its text nor its author is kept. A comment its author deleted
loses its text everywhere; one the store deleted keeps it with a mark. A comment
that readings no longer find is asked for by its id before its text is erased.
Instagram answers the same way for the comment of a person it restricted, so the
mark there says "Deleted by its author, or no longer shown by Instagram". When a
whole post is deleted on the platform, its comments stay in the helpdesk: Meta
answers a deleted post and a missing permission alike.

Deleting a contact or a conversation in the helpdesk deletes the text of their
comments. Of a deleted contact's comments only the platform's ids stay, so that a
comment that is still public does not open a conversation again. Deleting a
commenter's message in the helpdesk deletes the comment's text there, not on the
platform. Deleting the account deletes everything. The section's own log
lines, the webhooks' included, hold no token, no comment's text and no
commenter's name. A comment shown under its post is a message, and Chatwoot logs
its live updates of messages with their text and the contact's name, as it does
for every channel: keep those logs as you keep the messages.

## 6. Switching it off

Take the platform's variable out, or set it to `false`, and restart. The
section disappears for the platform, nothing is received, read or answered, and
the Page's subscription to `feed` is taken back. Messenger and Instagram
messages keep running. The conversations stay, and nothing already published is
taken back. Comment events that still arrive are counted and dropped. An
administrator can also turn off one Page or Instagram account.

## 7. Testing without Meta

The end-to-end tests (`e2e/tests/social-comments.spec.mjs`, one test per
scenario of the behavior document) run against a stand-in Meta,
`e2e/stand-in-meta/server.mjs`. It plays the Graph API calls the section makes
and the signed webhooks, as Meta's reference pages describe them. The stack
points the helpdesk at it with `INCLAMO_META_GRAPH_URL`, honoured only with
`INCLAMO_E2E=1`, makes an app secret for the run and lets no call reach
Facebook. Meta's sign-in window is never opened: `e2e/setup.rb` makes the
connected Page.

The stand-in's own tests are `node --test e2e/stand-in-meta/server.test.mjs`.
What it cannot show is checked only with a Page and an Instagram account of
one's own: the sign-in with the permissions for comments, the codes of a refused
private message, and when Instagram's events arrive.
