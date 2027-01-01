# Comments on Facebook and Instagram

The comments under the posts and Reels of the connected Facebook Pages and of
the Instagram accounts linked to them: read, answered in public, hidden and
deleted in the helpdesk, by people and, where one is connected, with an AI agent.
The behavior is described in eight contracts:

- [access and setup](behavior/meta-comment-access/spec.md)
- [how comments come in](behavior/meta-comment-intake/spec.md)
- [the Comments page](behavior/meta-comment-workspace/spec.md)
- [replies and moderation](behavior/meta-comment-actions/spec.md)
- [what the AI agent is asked](behavior/meta-comment-agent/spec.md)
- [its drafts](behavior/meta-comment-drafts/spec.md)
- [replies it sends by itself](behavior/meta-comment-dispatch/spec.md)
- [who answers](behavior/meta-comment-handoff/spec.md)

Comments are kept apart from conversations. They make no contact and no
conversation, and the greeting, working hours, ratings, macros, automation rules
and SLA timers of an inbox do not see them. Private messages do not depend on
anything described here.

People answer the comments. An AI agent does so too only where the operator of
the installation has [switched it on](#where-the-ai-may-answer-comments) for the
account, by default nowhere, and where an agent that knows comments is connected
(**Settings → AI agent**). Until the operator has done so, your pages say nothing
of an AI, and what this guide says of it does not concern you. What this version
does not do yet is listed [below](#what-is-not-here-yet).

## For the team

### Where it is

**Comments** stands under **Posts & Reels** in the navigation, for agents and
administrators of an account that is offered comments and has a Facebook Page
inbox. An administrator sees the comments of every Page of the account and of the
Instagram accounts linked to them, an agent those whose inboxes they work in.

### What comes in

What was written after an administrator started comments for the Page or the
Instagram account. The helpdesk asks Meta every two minutes by itself, when the
page is opened, and when you press **Refresh**: for the 50 newest posts, and for
older ones that already have comments here, a product or a link, or are Reels of
a Page. The first comment under any other older post comes in only where the
operator has turned on Meta's webhooks (below).

One line of the list is one person under one post. The same person under two
posts has two lines, and two people of one name are never put together. Where
Meta does not say who wrote a comment, the line says **Name not shown**; it can
be answered like any other.

| Filter | What it holds |
| --- | --- |
| All | Everyone whose comments are still there |
| Needs reply | Somebody asked the store something and has no answer yet |
| Answered | Every question has an answer, from the helpdesk or from Facebook or Instagram itself |
| Hidden | At least one comment is hidden |
| Drafts | The AI agent has prepared a reply that waits for a person |
| Handed to team | It is the team's or a member's to answer, and has no answer yet |

The last two are there only where the AI may answer comments and an agent is
connected.

Comments that shoppers wrote to each other are marked **Between shoppers** and
do not wait for an answer. A comment that answers another one shows it above its
text, or says that it is not among these: it stands in another shopper's line, or
was written before the start.

If you are taken out of an inbox, its comments leave the list. The thread that
is open stays, with the text you were writing, until you leave it.

### Answering

Choose the comment with **Reply**; the latest one that waits is chosen already.
Above the text stands who speaks, that everyone will see it, and under which
comment. On Instagram the Instagram account speaks, by its own name; until its
first comment has come in, the helpdesk calls it by the name of its Page.
Instagram puts replies under the first comment of a discussion only: a
reply to somebody further down lands there too and begins with their name.

A public reply cannot hold a variable in curly brackets, an email address, a
phone number or the number of an order. Web links, @names, prices, sizes and
dates are fine. A refused text stays where it is, with the reason.

If a colleague has answered while you were writing, your reply is not sent: read
theirs, and send yours again if it is still needed. Instagram takes no reply
under a hidden first comment; show that one first.

When Meta does not answer in time, the reply may be out already. The page says
so and first asks you to refresh; a reply that is found is shown as sent. If the
comments could not be read at that moment, the page says that too, and the reply
goes on waiting. Before one more is sent, the helpdesk looks for the first one
by itself. When the helpdesk itself does not answer, the same text can be
sent again at once and is published once; another text waits for a refresh.

A reply answers everything that person had asked under the post, as far as it had
come in when the reply was sent. A question that came in later still waits.

### Drafts of the AI agent

A line marked **AI draft** has a reply the agent has prepared. Above it stands
what stands above every public reply: from which account, before whom, under
which comment. Change the words if you like and press **Publish**, or **Reject**
it, or press **Write my own**: your own reply ends the draft.

Every reply that began as the AI's ends with **(AI assistant)**, or
**(ШІ-асистент)** when it is in Ukrainian, also after you have changed it. The
words are added when it is published and cannot be taken off. Beside a published
draft stand your name and **AI draft**.

A draft ends by itself when something has changed: the shopper wrote more, the
comment was hidden, deleted or answered, the post got another product or link.
The agent is then asked anew. If you were changing the draft, your text stays
until you discard it. When Meta refuses a reply, the draft stays with the reason.

**Prepare a draft** asks the agent when there is no reply of it: for a comment it
left alone, or after you have rejected a draft. The result always waits for you.
Until the post has a product or link, the agent can name no price and give no
link, so the page offers to add one first.

### Replies the AI agent sends by itself

Where an administrator has chosen that, a reply marked **Reply waits** is
published without anybody pressing a button, as soon as it may. Usually that is
at once. Otherwise the thread says what it waits for: the limits of the
installation, Meta's own, or that Meta did not answer. It goes by itself later;
you need not do anything. To stop it, reject it, send your own reply or take the
comments over. What the AI has sent by itself is marked **AI agent**.

Just before it is sent, all of it is looked at once more. A reply whose price is
no longer true is not sent, and the agent is asked anew. One that Meta refuses
becomes a draft. When Meta does not say whether a reply is out, no second one is
sent: the next look at the comments shows it, or the comments go to your team.

### Who answers

Above the comments of a shopper stands who answers them: the AI agent, your team,
or one person.

- Answering, publishing a draft and rejecting one change nothing about that. The
  agent goes on with what the shopper writes next.
- **Take over** makes the comments yours. The agent's draft or its waiting reply
  is gone for good, and it is not asked about this shopper under this post any
  more.
- **Return to the AI** gives them back. When a question still waits, the agent is
  asked anew.

The team gets these comments from the agent, with the reason in the thread:

- complaints, criticism and insults, and those in which the shopper asks for a
  person or for your team, always;
- those the agent has no answer to, unless an administrator has chosen that they
  stay without a reply;
- what the agent calls urgent;
- those to which it has written a text that must not be public, or that names a
  price your store does not confirm, twice;
- those the agent did not answer in time, or could not be asked about.

They are under **Handed to team** until somebody has answered. A complaint, and
what the agent calls urgent, is marked **Urgent**. A shopper who only bargains is
no reason for the agent to call the team: it answers with the price of the store.

Spam gets no reply and calls nobody. Neither does a comment the agent has no answer
to, where an administrator has chosen that. Both stay the agent's and under **Needs
reply**, and the thread says why the AI left them, so that you can answer. The
agent does not come back to such a comment by itself, not even when the post has
got a product since: press **Prepare a draft**, or answer it yourself. When the
shopper writes something more, it is asked about all of it.

### Hiding and deleting

**Hide** and **Show** change one comment at Meta. **Delete** asks first, because
it cannot be undone; on Instagram the replies under the comment go with it, other
shoppers' too, although those stand in lines of their own here. When Meta
refuses, the comment stays and the reason stands beside it.

### The product or link of the post

A thread shows what the post is about: the product or link chosen in
[Posts & Reels](posts-and-reels.md), or **Add product or link** (**Add link** in
an account made for a website that has no store). It is one choice for the post,
seen in every thread under it. Saving it sends nothing. It is also what the AI
agent knows of the post: it may name the price, the stock and the page of that
product, or that link, and no other. A reply it was preparing with the earlier
choice is not sent; it is asked anew, and what it answers is a draft even where
its replies go by themselves.

## For administrators

### Where the settings are

**Settings → Comments**, for administrators of an account that has a Facebook
Page inbox. The line is there only when the operator of the installation has
opened comments to the account. Each Page has two lines of its own, Facebook and
Instagram: they are allowed and started separately.

### Giving access

Press **Give access** and log in to Facebook as someone who manages the Page.
Leave the Page selected and accept every permission: comments need three more
than private messages do. One login serves the Page and its Instagram account.

Private messages are safe while you try:

- if you decline the new permissions, everything works as before and comments
  stay unavailable where they were declined;
- if the login allows less than the helpdesk already has, does not include the
  Page or fails, it is not used and the earlier access stays.

### Starting comments

**Set up** asks for one confirmation: your team answers all comments, only those
written from now on come in, and private messages stay as they are. Nothing starts
before **Start receiving comments**.

Where the operator has switched the AI on for comments, there is something to
choose, and **Set up** opens two steps. First, who sends the replies: a person checks first
(selected every time) or the AI sends by itself, and then only for the kinds you
tick, questions about a product or requests for a link. In the same step, [what
happens when the AI has no answer](#when-the-ai-has-no-answer). Second, a look at
the whole choice: complaints, criticism, insults and requests for your team go to
your team, spam is skipped. Closing the window earlier changes nothing.

Both ways need a connected AI agent (**Settings → AI agent**). Which inboxes it
answers in does not matter for comments, and connecting it starts no comments.
Until an agent is connected your team answers everything; the choice is kept and
counts from then on. Comments started while the AI was off for them, with the one
confirmation, begin with drafts that a person checks, and your team gets what the AI
cannot answer. Those started with a choice go by that choice whenever the AI is on,
automatic sending too, also when it was off in between. The agent is asked about the
comments of the last day and those that come after; older ones stay where they are.

### When the AI has no answer

A question about a product, or a request for a link, that the post, its product
and its link do not answer is no work for the AI. Choose what happens to it:

| Choice | What happens |
| --- | --- |
| **Give it to the team** (selected every time) | The comment is under **Handed to team**, with the reason |
| **Leave it without a reply** | Nobody is called. The comment stays under **Needs reply**, and the thread says why the AI left it |

It is the one choice you can change later: in **Settings → Comments**, on the line
of the Page or Instagram account. It counts for what the AI decides from then on;
what is with your team already, or was left without a reply, stays as it is.

The team gets the comment whatever you choose here when it is urgent, when a member
has asked for the draft, when the AI has left one of the shopper's questions out,
and when it did not answer at all or wrote a text that must not be public, twice.
Sources that were set up before there was this choice give it to the team.

### What the AI sends without a check, and what it does not

Also where you have chosen **The AI sends by itself**, a person looks first when

- the kind of comment was not ticked;
- the reply speaks of a price, a stock or any number that the store does not
  confirm word for word, or of a discount, a code or a gift;
- the reply is not in English, Ukrainian or Russian;
- the reply leaves one of the shopper's questions out;
- somebody has chosen another product or link for the post since the question;
- a member has asked for the draft.

The agent sees the public text of the post, its product or link, and what this
shopper and the store said under it. It never sees who the shopper is, private
messages, notes or orders. A name typed as any other word in a comment may reach
it. The operator of the installation limits how much is sent by itself; your
replies and the drafts you publish are not limited by that.

Only comments written after the start come in. The settings of Messenger and
Instagram Direct, and the AI agent that answers there, stay as they are.

Nothing else of a setup can be changed on the page yet, and it cannot be switched
off there. It ends when the inbox of the Page is removed, and the comments taken in
go with it; a Page connected again is set up again.

### What the page says

| State | What it means | What to do |
| --- | --- | --- |
| Off | The access is there, comments are not started | **Set up** |
| On since … | New comments come in | Nothing |
| Off or On since …, with a note that replying is not allowed yet | Comments can come in; they cannot be answered or moderated | **Give access** |
| No access, Stopped | Facebook does not allow it, or no longer does. A setup keeps its choices and start time | **Give access** or **Connect again** |
| Did not start | It is set up, and Facebook does not send comments. The helpdesk tries again every hour | **Try again** |
| Not started yet | Meta has not confirmed yet | **Check again** a little later |
| Not checked | Meta did not say what is allowed; nothing was lost | **Check again** |

The page asks Meta when it is opened and remembers the answer for a minute.

Meta ends an app's access to Instagram's data 90 days after the person who
logged in last used the app. Only the Instagram line then says that Facebook no
longer accepts the access; **Connect again** brings it back.

## For operators

### Switching comments on, in this order

The order matters in step 5: a helpdesk of an earlier version fails on
Instagram's notices of comments, and with them on private messages that came in
the same delivery.

1. **Deploy this version.** It needs the id and the secret of the app Pages are
   connected with (`FB_APP_ID`, `FB_APP_SECRET`). Without the secret nobody could
   tell Meta's notices from forged ones: no comments are taken in and none can be
   set up.
2. **Permissions of the app.** Add `pages_read_user_content`,
   `pages_manage_engagement` and `instagram_manage_comments` and request Advanced
   Access for them. The login of the settings page asks for these beside the
   seven of a new connection; no other login asks for them.
3. **Name the accounts** in `INCLAMO_META_COMMENT_ACCOUNTS` (below). From here on
   an administrator can give access and start comments, and they come in: the
   helpdesk asks Meta by itself and needs no webhook for the posts named in
   [What one refresh reads](#what-one-refresh-reads).
4. **Webhooks, object Page: turn on `feed`.** Its address stays the one of
   Messenger. A Page sends its comments only once they are set up for it; the
   helpdesk subscribes each Page itself. Afterwards write a message to the Page
   and see that it comes in.
5. **Webhooks, object Instagram: turn on `comments`.** It is one switch for every
   account connected through the app, not for those set up here. Notices of
   accounts nobody set up are dropped without a trace. Afterwards write a message
   in Instagram Direct and see that it comes in. Leave `live_comments` off: the
   helpdesk does nothing with them.

Steps 4 and 5 make comments come sooner than the next two minutes. Without them
one thing is missing: the first comment under a post older than the 50 newest
that has no product or link never comes in, and nothing on the page says so. For
Instagram Meta sends notices of comments only to an app that is Live and has
Advanced Access to `instagram_manage_comments`, and only for public accounts
([Instagram webhooks](https://developers.facebook.com/documentation/instagram-platform/webhooks)).

**The way back** is the same in reverse: turn `comments` of the object Instagram
off before an earlier version is deployed.

### Which accounts are offered comments

`INCLAMO_META_COMMENT_ACCOUNTS` in the instance's environment file (see
[install.md](install.md)): account ids separated by commas, or `*` for all.
Empty, the default, offers comments to nobody: the menus have no line for them and
the pages, opened by their address, say so. An entry that is not an id names
nobody: two ids with a space or a semicolon between them open neither account.
After changing it, create the containers anew; `restart` would keep the old value:

```sh
sudo docker compose -p inclamo-helpdesk --env-file /etc/inclamo-helpdesk/helpdesk.env \
  -f deploy/docker-compose.yaml up -d
```

Name only accounts whose administrators have a role in your Facebook app until
Meta has approved the permissions: Meta lets nobody else grant them, and what
its window shows to others is not known.

Taking an account out of the variable, in the same way, is the way back for one
account. Nothing comes in for it from then on, and within an hour the helpdesk
stops asking Facebook for the comments of its Pages. Private messages stay
subscribed; the setups, their start time and the comments taken in are kept, and
once the account is named again, what was written meanwhile comes in as far as
Meta still lists it.

### Where the AI may answer comments

`INCLAMO_META_COMMENT_AI_ACCOUNTS` in the same file, written the same way: the
accounts whose comments a connected AI agent may answer. They have to be offered
comments as well. Empty, the default, is nobody: people answer all comments, also
in an account whose AI agent answers private messages. The AI service then gets no
comment of theirs, the pages of comments say nothing of an AI, and a choice about
it or a request for a draft is refused.

Who sends the replies is chosen only when the comments of a source are started.
Those started while the AI was off for the account go on, once it is named, with
drafts that a person checks, and the team gets what the AI cannot answer. The agent
is asked about the comments of the last day that still wait; older ones that came
while an agent was connected go to the team with the reason.

**After an upgrade from a version without this variable** the AI is off for every
account until you name it, also where it has answered comments before. The choices
made in that version are kept, and Settings → Comments does not show them while the
AI is off. Once you name the account they hold again: where an administrator chose
**The AI sends by itself**, it does so **from that moment on, without a draft
first**. To look at the choices before anything is sent, leave
[`INCLAMO_META_COMMENT_LIMITS`](#how-much-the-ai-may-send-by-itself) out while you
name the account: Settings → Comments shows them then, and no account's AI sends
anything by itself until the limits are set again.

Taking an account out counts from the moment the containers were created anew. What
the AI has prepared there is not published any more, nor is a reply that waits to go
by itself; within a minute it is gone. A reply that is at Meta already cannot be
called back. The choices of the setup are kept: once the account is named again,
they hold as before, automatic sending too.

### How much the AI may send by itself

`INCLAMO_META_COMMENT_LIMITS` in the same file holds five whole numbers above
zero, in one line without spaces:

```
INCLAMO_META_COMMENT_LIMITS=post_hour=…,account_hour=…,apart_seconds=…,turns_hour=…,turns_day=…
```

| Part | What it limits |
| --- | --- |
| `post_hour` | replies the AI sends by itself in an hour under one post |
| `account_hour` | the same in one account, under all its posts |
| `apart_seconds` | seconds between two of them in one account |
| `turns_hour` | questions to the AI service in an hour, for one account |
| `turns_day` | the same in a day |

They hold for every account alike; no store sees or changes them. Without the
variable, or while a part of it is missing or is not such a number, **nothing is
sent by itself**: the replies wait, and the thread says that the installation has
set no limits. They go once it has. Drafts, and what people publish, do not
depend on it and are not counted.

What a reply limit holds back keeps its place and goes later by itself. When the
limit of questions is reached, the comments that come are asked about as places
become free, the oldest first; what could not be asked about for a day goes to
the team. After a change create the containers anew, as above.

This version recommends no numbers: how much Meta takes from one Page before it
holds the app back was not measured. Start with small ones, and look at the
comments that wait.

### What one refresh reads

For each source, every two minutes: the 50 newest posts with their newest
comments, and up to ten more that have comments in the helpdesk, a product or a
link, or are Reels of a Page, the latest first. A first comment under any other
older post comes in only through a webhook. On Instagram five older discussions
are read as well, since Meta lists answers only under the newest comments; quiet
ones have their turn more rarely.

A comment that is missing from Meta's list is asked for by itself and removed
only when Meta says that it does not exist. When Meta shows no shopper's comment
at all, it may only be withholding them: nothing is removed, and the page says
that Facebook does not allow it.

When Meta refuses or does not answer, the Comments page says so above the list
and keeps what it has.

Three limits. More than about 75 new comments on Facebook, or 50 first comments
on Instagram, under one post between two refreshes are not all read. Under one
Instagram comment only the newest 75 answers are. And on Facebook an edit, a
hiding or a deletion of a comment beyond the newest 25 of its post is learned
only through a webhook.

### What is kept

- Of a comment: its text, its author's name and id at Meta, when and where it was
  written, its link, and whether it is hidden. Pictures and videos are not stored.
- Of a post somebody commented on: its caption, link, date and the address of
  its picture. Of an Instagram account: its username.
- Of an action: which comment, what was done, the text of a reply, who did it
  and when.
- Of the AI agent: which comments it was asked about and when, what kind it took
  them for, the text it prepared, also one that was rejected or not sent, and
  what became of it; and who answers each shopper. What is sent to it is not kept
  here; what it keeps itself is for its operator to say.
- Of Meta's notices: which comment they name, for seven days. Neither their text
  nor a reply being sent is written to the request log.

A comment deleted at Meta loses its text and link here. When it was the shopper's
last one under the post, their name goes too; only Meta's ids stay, so that the
comment does not come back.

Removing the inbox or the account deletes all of it.

### When a commenter asks for their data to be deleted

A request about one shopper of the store cannot find comments: Meta names a
commenter by an id of its own, and never by an email, a phone or a customer of
the store. Ask the person for the link to their comment, or for the link to the
post and the name they commented under. In the rails container:

```sh
bundle exec rails inclamo:erasure:commenter LINK='<link>' NAME='<name>'
bundle exec rails inclamo:erasure:commenter THREAD=<number> CONFIRM=yes
```

The first lists whom it may be about, namesakes too, and changes nothing. A link
to a comment needs no name; a name needs no link, for a link that Facebook has
shortened does not match. The second erases, in every account, what that person
wrote under the posts, their name and id, and the text of the store's replies to
them, also of those an AI agent has drafted and not sent. An empty mark of each
comment stays, so that it does not come in again. What the AI service was told of
these comments is erased there, not here.

The comments are still on Facebook or Instagram until the person or the store
deletes them there; **Delete** on the Comments page does both at once. After a
restore from a backup the command has to be run again.

### One Page in several accounts

Meta keeps one subscription for an app and a Page. The helpdesk writes it as a
whole, with the fields of private messages always in it. Removing a Page from
one account no longer silences another that has it: before the app is taken off,
Meta is asked whether it lets any of the others have the Page. An inbox whose
access has ended, or that was made with the id of a Page and the access of
another, does not count, and the app is taken off. Whoever logs in for the Page
again gets the private messages back.

Each account reads the comments with its own access. A reply sent from one is
seen in the others as the store's own.

### What is not here yet

- **Private messages.** Nothing answers a comment with a private message: the
  replies of the AI and of people are public.
- **The Inbox's queues.** Comments handed to the team are not in the queues
  **Urgent** and **Handed over by AI** of the Inbox: on the Comments page they
  are the filter **Handed to team**.
- **Notifications.** Nobody is told of a new draft or of comments handed over;
  look at the numbers beside the filters.
- **Changing a setup.** Who sends the replies is chosen once, when the comments
  of a source are started. Only what happens when the AI has no answer can be
  changed later.
- **Automatic replies in other languages** than English, Ukrainian and Russian:
  they are drafts.

### Checked with the real Meta on 24 December 2026

With one Page, the Instagram account linked to it and a person with a role in the
app, while the three permissions were not approved yet.

Access and setup, in this helpdesk:

- a login that grants the three permissions gives an access that names the Page
  or the Instagram account in each of them, and both sources can be set up;
- setting up Facebook adds `feed` to the seven fields of private messages, and
  taking it away leaves the seven: what is written replaces the whole list.
  Messenger went on in both directions meanwhile;
- a login that leaves the Page out, somebody else's Page, an unknown login and a
  Page's access used as a login are refused, and the earlier access stays;
- Meta shows a Page's subscriptions to the access of that Page only, and names
  the Page an access belongs to.

Calls about comments, made one by one in the shapes the helpdesk uses:

- the newest posts and media come with their comments in one call, on both
  networks; a post's comments and one comment can be read by themselves;
- a reply, hiding, showing again and deleting work on both. Each takes two to
  three and a half seconds;
- on Facebook a reply stands under the comment it answers. On Instagram only a
  first-level comment takes replies, and its replies are deleted with it;
- a deleted comment is answered with code 100 and subcode 33.

### Not verified with Meta

The whole path, from a shopper's comment to the reply sent from the Comments
page, has run only against a stand-in. Check these with your own app and Page
before you rely on them:

- that Meta delivers comments once `feed` and `comments` are on, and in which
  shape. Until it has been seen, count on the two minutes;
- what Meta says of a commenter who has no role in the app. Without a name and an
  id each of their comments is a line of its own, and an answer to the store is
  recognised only by where it stands;
- what Facebook's window shows to a person without a role in the app while a
  permission is not approved, and a login that has only some of the permissions:
  the window we saw has no switch for a single one;
- that Instagram Direct goes on after the setup: it was not written to that day;
- refusals and silence of Meta in the middle of a write;
- the calls that look for older answers and removed comments: one Instagram
  comment with its answers, `comments_count` of a media, and `comments.summary`
  of a post;
- that Instagram refuses a reply under a hidden comment, as its documentation
  says;
- whether deleting a comment on Facebook also deletes the replies under it;
- how often Meta lets many Pages be read before it limits the app;
- that Meta states the end of the 90 days for a Page's token too, not only for a
  person's.

## Testing without Meta

The end-to-end tests
(`e2e/tests/meta-comment-{access,intake,workspace,actions,agent,drafts,dispatch,handoff}.spec.mjs`,
one test per scenario of the contracts) run against `e2e/stand-in-meta/server.mjs`.
It says what a Page's token may do, lists the Pages of a login, keeps and replaces
a Page's subscription, and holds posts with comments in the shapes seen at Meta:
they are read, answered, hidden and deleted there. A test writes comments at it as
a shopper or as the store, makes it fail or not answer, and has it send signed
notices to the helpdesk. Facebook's login window is answered in the browser. The
Pages, people, tokens and logins are invented.

The AI agent is `e2e/stand-in-agent/server.mjs`: it takes the questions about
comments, checks that each is one of the [connector's contract](ai-connector.md)
and answers what a test tells it to. No model is asked, so the tests say what the
helpdesk does with an answer and nothing of how good the answers are.
