# Comments under Facebook, Instagram and TikTok posts

The helpdesk can receive the comments people write under a store's Facebook
and Instagram posts and ads, and the team can answer them there: a public
reply, one private message, hide, like and delete. Each connected Page or
Instagram account gets an inbox for its comments, and each commenter one
conversation per post. The behavior is described in
[behavior/social-comments/spec.md](behavior/social-comments/spec.md).

Comments under the store's own TikTok videos work the same way with fewer
actions, and need an app of their own at TikTok: see
[Comments under TikTok videos](#comments-under-tiktok-videos). The sections
before it are about Facebook and Instagram.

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

A Page or an Instagram account belongs to one account of the installation. When
a second one connects the same Page, the comments stay with the first.

The section lists each Page and Instagram account and says when its comments are
not received, why and since when. An administrator can turn the comments of one
off and on there, sign the Page in again, and have it checked at once:

| Shown | What to do |
| --- | --- |
| The Page's inbox was deleted | Connect the Page again; its comments go on in the same inbox |
| Facebook no longer accepts the Page's sign-in | Sign the Page in again |
| The Instagram account is no longer linked to the Page | Link it on Facebook and connect the Page again |
| Connected with Instagram's own sign-in | Connect the Page the account is linked to |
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
are not shown. The log says how each comment came and how long after it was
written: `facebook comment <id> received by webhook, 4 s after it was written`.

## 5. What the helpdesk keeps

For each post: its caption, link, preview address and the product a person
confirmed for it. For each comment that opened a conversation: its text, its
author's name and id, when it was written and what was done with it. A comment
written before comments were turned on, or read more than a day late, is only
counted: neither its text nor its author is kept. A comment its author deleted
loses its text everywhere; one the store deleted keeps it with a mark.
Deleting a contact or a conversation in the helpdesk deletes the text of their
comments, and deleting the account deletes everything. No log line holds a
token, a comment's text or a commenter's name.

## 6. Switching it off

Take the platform's variable out, or set it to `false`, and restart. The
section disappears for the platform, nothing is received, read or answered, and
the Page's subscription to `feed` is taken back. Messenger and Instagram
messages keep running. The conversations stay, and nothing already published is
taken back. Comment events that still arrive are counted and dropped. An
administrator can also turn off one Page or Instagram account.

## Comments under TikTok videos

The comments under a TikTok account's own videos and photo posts: a public reply
of at most 1,200 characters, hide and show again, like, and deletion of the
store's own replies. TikTok lets nobody delete a commenter's comment. Comments
under ads and TikTok's private message to a commenter are not part of this.

### The app at TikTok

TikTok gives these calls to an app at TikTok API for Business (the "Accounts
API"), which TikTok approves. It is not the app of
[TikTok Shop](tiktok-shop-channel.md). In TikTok's developer portal, for that app:

1. Ask for the permissions of the TikTok account holder: the account's basic
   information and its username, its video list, its comments and the management
   of its comments (`user.info.basic`, `user.info.username`, `video.list`,
   `comment.list`, `comment.list.manage`).
2. Set the redirect address of the TikTok account holder's authorization to
   `https://<the helpdesk's address>/inclamo/comments/tiktok/callback/`, with the
   slash at the end. TikTok keeps one active address per app and compares it
   letter for letter. The helpdesk's address is its `FRONTEND_URL`.
3. Nothing is set for the events: the helpdesk registers its own address,
   `https://<the helpdesk's address>/inclamo/comments/tiktok/webhook`, once an
   account is connected. TikTok keeps one address per app as well. When another
   installation's address is there, it is left alone: the section says so, and the
   comments come by the reading every ten minutes. Give each installation its own
   app. The helpdesk's own address is registered for every post: when somebody asked
   TikTok for the events of some posts only, it deletes that and registers it anew.

| Variable | Value |
| --- | --- |
| `INCLAMO_COMMENTS_TIKTOK` | `true` turns on the comments under the videos of connected TikTok accounts |
| `TIKTOK_BUSINESS_APP_ID` | the app's id |
| `TIKTOK_BUSINESS_APP_SECRET` | the app's secret; treat it as a secret |

`INCLAMO_COMMENTS_TRIAL_ACCOUNTS` says which accounts may use them here too.
Without the app's id and secret nothing of TikTok is offered, received or read.
The installation's encryption keys must be set, since the sign-in of an account is
kept sealed.

### Connecting an account

An administrator opens the Comments section, presses **Connect a TikTok account**
and signs in on TikTok's own page as the owner of the TikTok account, in the same
browser and within 30 minutes. The permissions for the videos and the comments
must be allowed, or nothing is connected. The account then gets an inbox of
comments with its name. Its members are the administrators; others are added in
the inbox's settings.

A TikTok account belongs to one account of the installation. It is free for
another one after its inbox of comments is deleted in the first.

The access to an account lasts a day and is renewed by itself every day, for a
year. The section says when it ended, why and since when:

| Shown | What to do |
| --- | --- |
| TikTok no longer accepts this account's sign-in | The owner took the access back in TikTok, or TikTok did: connect the account again |
| The sign-in of this TikTok account ran out | Connect the account again |
| This TikTok account was disconnected here | Connect it again to go on in the same inbox |
| TikTok sends news of comments to another installation, or did not agree to send them | The comments come by the reading every ten minutes. Give the installation an app of its own, or take the other address out of the app |

Comments written while only a new sign-in was missing open conversations
afterwards, unless they are read more than a day late.

### How comments come

TikTok's event says that a comment was written, deleted, hidden, made visible to
friends only or made public again, within about five minutes. It does not name the
author, so the helpdesk asks TikTok for the comment. Beside that, the posts of the
last 30 days are read every ten minutes. TikTok has no edits. A comment that only
the commenter's friends see is shown as hidden.

The helpdesk stays inside TikTok's limits: at most 40 calls a minute for one
account and endpoint, 600 a minute and 10 a second for the whole app and endpoint.
The reading leaves a fifth to events and to people. Where no call may be made now it
stops, lets other jobs run, and goes on from there later. When TikTok says that a
limit was passed all the same, that endpoint is left alone for five minutes. A
reading ends eight minutes after it began; an account with more posts than fit in it
is read from the most recently active one on, and the section says that TikTok takes
no more requests.

Not every reading of a post is a whole one, and only two whole ones in a row show that
a comment no event told of was deleted. A reading takes the first 600 comments. TikTok
sends three replies along with each; where there are more, the rest is asked for under
twenty comments at a time, others with each reading. A post with more than 500 comments
or more than twenty such threads is therefore never read as a whole. The replies under a
hidden comment are not listed by TikTok and stay as they were.

TikTok hides many similar replies written in a short time without an error. A
reply that neither TikTok's events nor a reading show as public within 15 minutes is
marked as hidden, with a line in the conversation that says so. The mark goes when
TikTok shows the reply after all. Nothing is marked while TikTok's events go to
another address.

### What is sent to TikTok

What a team member does: the text of a reply, and which comment to hide, show,
like or delete. The helpdesk asks for the account's name, posts and comments,
renews and gives back the authorization, and registers its address for events.
Nothing is published that a person did not send. The tokens are sealed in the
database, and no log line holds one, a comment's text or a commenter's name.

### Switching it off

An administrator disconnects one account in the section: its tokens are erased and
the access is given back to TikTok. The owner can also take it back in the TikTok
app.

For the whole installation, take `INCLAMO_COMMENTS_TIKTOK` out, or set it to
`false`, and restart. Nothing is received, read or answered any more, events that
still arrive are counted and dropped, and within the hour the helpdesk takes its
address for events back from TikTok. Leave the app's id and secret in place until
then. The access to the accounts is renewed no more, so it runs out within a day; it is
renewed once the platform is on again. The conversations stay, and nothing published is
taken back.
