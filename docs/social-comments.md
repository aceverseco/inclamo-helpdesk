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

## 3. What is sent to Meta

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

## 4. What the helpdesk keeps

For each post: its caption, link, preview address and the product a person
confirmed for it. For each comment that opened a conversation: its text, its
author's name and id, when it was written and what was done with it. A comment
written before comments were turned on, or read more than a day late, is only
counted: neither its text nor its author is kept. A comment its author deleted
loses its text everywhere; one the store deleted keeps it with a mark.
Deleting a contact or a conversation in the helpdesk deletes the text of their
comments, and deleting the account deletes everything. No log line holds a
token, a comment's text or a commenter's name.

## 5. Switching it off

Take the platform's variable out, or set it to `false`, and restart. The
section disappears for the platform, nothing is received, read or answered, and
the Page's subscription to `feed` is taken back. Messenger and Instagram
messages keep running. The conversations stay, and nothing already published is
taken back. Comment events that still arrive are counted and dropped. An
administrator can also turn off one Page or Instagram account.
