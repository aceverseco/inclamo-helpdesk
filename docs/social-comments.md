# Comments under Facebook, Instagram and TikTok posts

The helpdesk can receive the comments people write under a store's Facebook
and Instagram posts and ads and under its own TikTok videos, and the team can
answer them there: a public reply, one private message, hide, like and delete.
Each connected Page, Instagram or TikTok account gets an inbox for its comments,
and each commenter one conversation per post. The behavior is described in
[behavior/social-comments/spec.md](behavior/social-comments/spec.md), and that
of the AI agent there in
[behavior/social-comments/agent.md](behavior/social-comments/agent.md).

TikTok has fewer actions and needs an app of its own (§8). Sections 1, 3 and 4 are
about Facebook and Instagram; what the helpdesk keeps (§5) and the AI agent (§6)
are the same for all three.

This page is for the operator of an installation. It is off by default.

## 1. Facebook and Instagram: the access and the setup

Which accounts may use the comments of their Facebook Pages and Instagram
accounts, what the Meta app needs, the login with its permissions, and the wizard
that starts comments for one Page or Instagram account are in
[meta-comments.md](meta-comments.md). Everything here is about what comes after:
nothing is received for a Page or an Instagram account nobody has set up.

Comments use the Meta app the installation has for Messenger (`FB_APP_ID`,
`FB_APP_SECRET`) and stay off without its secret, because unsigned events could
not be told from Meta's then.

The like on Instagram needs a permission of its own, `instagram_manage_engagement`,
which the helpdesk does not ask for. It is not offered there, to the team or to the
AI agent; on Facebook it is.

## 2. Settings of the installation

In the instance's environment file (see [install.md](install.md) and
`deploy/env.template`):

| Variable | Value |
| --- | --- |
| `INCLAMO_META_COMMENT_ACCOUNTS` | the account ids that may set up and use the comments of Facebook and Instagram, separated by commas; `*` for every account. Empty: no account |
| `INCLAMO_COMMENTS_TIKTOK`, `INCLAMO_COMMENTS_TRIAL_ACCOUNTS` | the switch and the accounts of TikTok (§8) |

Create the containers anew after changing them. An Instagram account connected with
Instagram's own sign-in, not through a Page, has no comments here.

## 3. Pages and their inboxes of comments

When an administrator has set up the comments of a Page, the helpdesk makes an
inbox named "Comments · " and the Page's name, with the members of the Page's own
inbox, and another one for its Instagram account once that is set up. Who
joins or leaves the Page's inbox afterwards joins or leaves its inboxes of
comments too. The inboxes of comments, a TikTok account's included, are the
team's until an administrator turns the AI agent on for them (§6); the AI agent
page does not offer them, and an SLA policy for all inboxes leaves them out.

The comments of a Page or an Instagram account go to one account of the
installation: the first one that has set them up. When a second one sets the same
Page up, the comments stay with the first, the second is told so in its section,
and it receives those written from then on within five minutes after the first
removes the Page. Messages are Chatwoot's and are not affected.

The section lists each Page and Instagram account and says when its comments are
not received, why and since when. An administrator can turn the comments of one
off and on there, have it checked at once, and go to **Settings → Comments setup**,
where the Page is connected again:

| Shown | What to do |
| --- | --- |
| The Page's inbox was deleted | Connect the Page and set its comments up again; they go on in the same inbox |
| Comments of this Page are not set up yet | Set them up |
| Facebook no longer accepts the Page's sign-in | Connect the Page again in the setup |
| The Instagram account is no longer linked to the Page | Link it on Facebook |
| Another account of this helpdesk receives the comments of this Page | Remove the Page there, or answer its comments there |
| New comments do not arrive at once | Facebook refused to send the comments; private messages stay subscribed. The helpdesk asks again every hour and reads the comments meanwhile. A missing permission is given in the setup |
| Comments cannot be read | The reason is shown beside it. The helpdesk goes on trying every five minutes; a missing permission is given in the setup |

A new sign-in is noticed within five minutes. After a break for that reason,
comments written meanwhile open conversations too, unless they are read more
than a day late. After any other break, and after an account was turned off, only
comments written from then on do.

## 4. What is sent to Meta

The helpdesk calls Meta's Graph API with the Page's own token, which stays
where Chatwoot keeps it, and signs each call with the app's secret. It sends
what a team member does (the text of a reply or of a private message, the id of
the comment to hide, like or delete) and asks for the posts and comments of the
connected accounts. The Page's subscription is the setup's
([meta-comments.md](meta-comments.md)). Nothing is published that a person did not send, unless the
store lets its AI agent do it (§6).

A comment comes with Meta's event, and the posts of the last 30 days are read
beside that: every ten minutes on Facebook, every five on Instagram. That reading
finds what no event told: a missed comment, an edit or a deletion on Instagram, a
comment hidden in Meta's own apps. When two readings in a row fail, the section
says which account is not read, why and since when. Comments under a live video
are not shown. Comments under an Instagram post older than 30 days that the
helpdesk does not hold come only with Meta's events. The log says how each comment came and how long after it was
written: `facebook comment <id> received by webhook, 4 s after it was written`.

## 5. What the helpdesk keeps

For each post: its caption, link and preview address. The product or link a person
chose for it is the one of the page [Posts & Reels](posts-and-reels.md): chosen in
one place, it is in the other. Only its id is kept, and its name, picture and price
are asked from the store. A product is offered for messages under the post; a link
is shown to the team and goes into no message by itself. A TikTok post, which that
page does not list, gets its product in the Comments section. For each comment that opened a conversation: its text, its
author's name and id, when it was written and what was done with it. A comment
written before comments were turned on, or read more than a day late, is only
counted: neither its text nor its author is kept. A comment its author deleted
loses its text everywhere, the AI agent's notes about it included; one the store
deleted keeps it with a mark. A comment that readings no longer find is asked
for by its id before its text is erased. Instagram answers the same way for the comment of a person it restricted, so the
mark there says "Deleted by its author, or no longer shown by Instagram". When a
whole post is deleted on the platform, its comments stay in the helpdesk: Meta
answers a deleted post and a missing permission alike.

Deleting a contact or a conversation in the helpdesk deletes the text of their
comments. Somebody who commented first and wrote to the Page afterwards is two
contacts there: deleting the one who wrote to the Page, or a shopper's erasure,
deletes both. Deleting the direct conversation deletes the text of the private
message to a comment that was written into it. Of a deleted contact's comments only the platform's ids stay, so that a
comment that is still public does not open a conversation again. Deleting a
commenter's message in the helpdesk deletes the comment's text there, the AI
agent's draft and notes about it included, not on the platform. Deleting the account deletes everything. The section's own log
lines, the webhooks' included, hold no token, no comment's text and no
commenter's name. A comment shown under its post is a message, and Chatwoot logs
its live updates of messages with their text and the contact's name, as it does
for every channel: keep those logs as you keep the messages.

For each action the AI agent proposed: what it was, the category and language it
named, its text as proposed and as sent, what became of it, and who decided
about a draft and when. The texts go with the comment's. A refused proposal
keeps no text. A deleted conversation takes its drafts and the replies that wait
with it: nothing of them comes out under the person's next comment.

## 6. The AI agent

An account whose AI agent is connected (the **AI agent** page) can let it work on
comments too, with the switch "AI answers comments". It is off until an
administrator turns it on, and it gives the agent every inbox of comments of the
account, also one made later. The agent proposes an action for each new comment
and the helpdesk decides what becomes of it
([ai-connector.md](ai-connector.md) §5.6):

| Comment | At first |
| --- | --- |
| Spam, scam, abuse | Hidden by itself |
| Wants to buy | The product is sent privately by itself, the public line is a draft. On TikTok only the public line, with the price and where to buy |
| Praise | Liked by itself; on Instagram, where the like is not offered (§1), it goes to the team |
| Personal data | A private message, then the comment is hidden, by itself. On TikTok it is hidden and goes to the team |
| Product question, order question | Drafts. An order question on TikTok goes to the team |
| Complaint, threat, competitor, another language, other | The team's |

For a store that has set up a Page or an Instagram account two of these begin as
the wizard says, for all of the store's comments: "requests for a link" is the
person who wants to buy, "questions about a product" the product question. A kind
begins as a draft when any setup says that a person checks first, and by itself,
its public replies included, when all of them say that the AI sends it.

An administrator changes each: by itself, draft, or team only. The change counts
for a reply that waits for its moment too. A complaint is never hidden, whatever
else the agent calls it: of several categories named for one comment the
strictest holds. Public replies stay drafts everywhere until at least 95 % of a
category's last 50 decided drafts were sent without an edit; then automatic
replies are offered for it, and an administrator may turn them on. The wizard's
choice is the only other way to have them.

A comment under a TikTok video gets no private message, so the public reply says
where to buy: the basket on the video, or Shop in the profile. An administrator
chooses that on the account, under "Pages and accounts" in the Comments section;
until then the reply holds the price only.

Every public text that began as the agent's ends with "(AI assistant)" in the
comment's language, also after a person edited it, and holds no link, contact or
order number. It is checked as it will be read, without markdown. The check would
rather refuse a harmless text, such as one that names an account or misses the
space after a full stop ("stock.in oak"); a person may then type a reply of their
own. A reply a person types has no such mark.

What holds the agent back, the same for every account:

| Limit | Value |
| --- | --- |
| Public replies | 1 to a comment, 2 in a conversation, 20 an hour under a post, 60 an hour for a Page or Instagram account and 30 for a TikTok account, 20 seconds apart |
| The same public text | Once in 7 days |
| Private messages | 1 to a person a day |
| Comments given to the agent | 100 an hour and 500 a day for an account |
| Pause after a spam block of Meta, or when TikTok did not show 3 of the last 20 public AI replies (§8) | One day for that account |

A comment above a limit goes to the team, and the section says why. An
administrator can end a pause, or let the agent go on after a ceiling of comments.
During a pause the agent publishes no replies on that Page, Instagram or TikTok
account and drafts none; it still hides, likes and writes privately as its settings
say.
A reply that TikTok shows after all counts no more, but a pause it led to stays.

All of this stands in the Comments section. "AI agent in comments" has the switch,
what holds the agent back, the comments it took and what it does with each kind of
comment, with who changed it last; a member who is no administrator reads it.
"Waiting for your decision" lists the drafts of every post, each with its comment,
and the card beside a conversation has the drafts of that comment and what the
agent did by itself. A member of the inbox publishes a draft, changes it first or
rejects it, and confirms the product the agent suggests for a post.

Turning the switch off gives every comment the agent had to the team at once. Its
drafts stay, for the team to send or reject.

A comment without words, only a picture or a sticker, goes to the team: the agent
does not see what is in it. An automatic reply that waits for its moment does not
leave once a member changed the state or the assignee of its conversation, answered
there or wrote to the person privately, also when they resolved it again; deciding
about a draft of the agent stops nothing else.

How the agent does in one account, in counts:

```sh
bundle exec rails 'inclamo:comments:agent_report[42]'
```

It reads only, and prints no comment and no name: of the first 100 comments, how
many the agent acted on (a draft included) within five minutes of their arrival, and
of the first 50 it hid by itself, how many the team showed again. What the turns cost
is known to the AI service, not here.

## 7. Switching it off

How TikTok's comments are switched off is in §8. For Facebook and Instagram, take
the account, or the whole list, out of `INCLAMO_META_COMMENT_ACCOUNTS` and create
the containers anew. The section disappears for the platform, nothing is received,
read or answered, and within the hour the Page's subscription to `feed` is taken
back. Messenger and Instagram messages
keep running. The conversations stay, and nothing already published is taken
back. Comment events that still arrive are counted and dropped. An
administrator can also turn off one Page or Instagram account. An account that is
suspended, as after its store removed the app, receives and reads no comments either,
TikTok's included; once it is active again its comments start anew within five
minutes.

## 8. Comments under TikTok videos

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

`INCLAMO_COMMENTS_TRIAL_ACCOUNTS` says which accounts may use them: ids separated
by commas, or `*` for all; empty, no account.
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

A TikTok account belongs to one account of the installation: the first one its
owner authorizes the app in. It is free for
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
a comment no event told of was deleted. TikTok is then asked for that comment by its id
before the text is erased. A reading takes the first 600 comments. TikTok
sends three replies along with each; where there are more, the rest is asked for under
twenty comments at a time, others with each reading. A post with more than 500 comments
or more than twenty such threads is therefore never read as a whole. The replies under a
hidden comment are not listed by TikTok and stay as they were; none can be answered until
that comment is shown again.

TikTok hides many similar replies written in a short time without an error. A
reply that neither TikTok's events nor a reading show as public within 15 minutes is
marked as hidden, with a line in the conversation that says so. The mark goes when
TikTok shows the reply after all. Nothing is marked while TikTok's events go to
another address.

### What is sent to TikTok

What a team member does: the text of a reply, and which comment to hide, show,
like or delete. The helpdesk asks for the account's name, posts and comments,
renews and gives back the authorization, and registers its address for events.
Nothing is published that a person did not send, unless the store lets its AI
agent do it (§6). The tokens are sealed in the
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

## 9. Testing without the platforms

### Meta

The end-to-end tests (`e2e/tests/social-comments.spec.mjs`, one test per
scenario of the behavior document) run against a stand-in Meta,
`e2e/stand-in-meta/server.mjs`. It plays the Graph API calls the section makes
and the signed webhooks, as Meta's reference pages describe them. The stack
points the helpdesk at it with `INCLAMO_META_GRAPH_URL`, honoured only with
`INCLAMO_E2E=1`, makes an app secret for the run and lets no call reach
Facebook. Meta's sign-in window is never opened: `e2e/setup.rb` makes the
connected Page.

The stand-in's own tests are `node --test e2e/stand-in-meta/server.test.mjs
e2e/stand-in-meta/comments.test.mjs`.
What it cannot show is checked only with a Page and an Instagram account of
one's own: the sign-in with the permissions for comments, the codes of a refused
private message, and when Instagram's events arrive.

### TikTok

`e2e/stand-in-tiktok-business/server.mjs` plays the calls of TikTok API for
Business that the section makes, the sign-in and the signed events, as TikTok's
reference pages describe them. A helpdesk is pointed at it with
`INCLAMO_TIKTOK_BUSINESS_API_URL`, honoured only with `INCLAMO_E2E=1`. Its own
tests are `node --test e2e/stand-in-tiktok-business/server.test.mjs`. What TikTok
itself answers is known only from those pages. The scenarios are in
`e2e/tests/social-comments-tiktok.spec.mjs`: TikTok's sign-in page is never
opened, the browser's visit to it is answered with the helpdesk's callback.

### The AI agent

`e2e/tests/social-comments-agent.spec.mjs` runs the agent's scenarios against the
stand-in AI service, `e2e/stand-in-agent/server.mjs`, which makes the calls of
[ai-connector.md](ai-connector.md) §5.6 by fixed rules, or as a test tells it.
