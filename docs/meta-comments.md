# Comments on Facebook and Instagram

Access to the comments under the posts and Reels of the connected Facebook
Pages and of the Instagram accounts linked to them, and the choice of what
happens to them. The behavior is described in
[behavior/meta-comment-access/spec.md](behavior/meta-comment-access/spec.md).

What happens afterwards, the conversations, what the team does and the AI agent
there, is in [social-comments.md](social-comments.md). Nothing about private
messages depends on this page.

## For administrators

### Where it is

**Settings → Comments setup**, for administrators of an account that has a Facebook
Page inbox. The line is there only when the operator of the installation has
opened comments to the account. Each Page has two lines of its own, Facebook and
Instagram: they are allowed and started separately. The comments themselves are
in the **Comments** section of the workspace.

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

**Set up** opens two steps. First, who sends the replies: a person checks first
(selected every time) or the AI sends by itself, and then only for the kinds you
tick, questions about a product or requests for a link. Second, a look at the
whole choice: complaints, criticism and insults go to your team, spam is
skipped. Nothing starts before **Start receiving comments**; closing the window
earlier changes nothing.

Only comments written after the start open conversations. The settings of
Messenger and Instagram Direct, and the AI agent that answers there, stay as they
are.

Who sends the replies matters once the AI agent answers comments, a switch of its
own that is off at first. The two kinds chosen here are where its modes for a
product question and for a person who wants to buy begin
([social-comments.md](social-comments.md) §6). A mode is the whole store's: with
several Pages and Instagram accounts set up, a kind goes by itself only when every
setup says so.

**What differs from the second step's words.** The AI agent hides a comment it
takes for spam, a scam or abuse by itself, while the step says that spam is
skipped and an insult goes to the team. An administrator who wants it as the step
says sets these three to "Team only" in the Comments section.

A setup cannot be changed or switched off on this page yet. In the Comments
section an administrator turns the comments of one account off and on, and changes
what the AI agent does with each kind. A setup ends when the inbox of the Page is
removed; a Page connected again is set up again, and its comments go on in the
same inbox.

### What the page says

| State | What it means | What to do |
| --- | --- | --- |
| Off | The access is there, comments are not started | **Set up**, when offered |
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

### Which accounts are offered comments

`INCLAMO_META_COMMENT_ACCOUNTS` in the instance's environment file (see
[install.md](install.md)): account ids separated by commas, or `*` for all.
Empty, the default, offers comments to nobody: the menu has no line for them and
the page, opened by its address, says so. After changing it, create the
containers anew; `restart` would keep the old value:

```sh
sudo docker compose -p inclamo-helpdesk --env-file /etc/inclamo-helpdesk/helpdesk.env \
  -f deploy/docker-compose.yaml up -d
```

Name only accounts whose administrators have a role in your Facebook app until
Meta has approved the permissions: Meta lets nobody else grant them, and what
its window shows to others is not known.

Taking an account out of the variable, in the same way, is the way back. Its
comments are no longer received, read or answered, and events that still arrive are
counted and dropped. Within an hour the helpdesk stops asking Facebook for the
comments of its Pages. Private messages stay subscribed, and the setups are kept.
Back in the list, the account receives the comments written from then on.

### The Facebook app

The page uses the app Pages are connected with (`FB_APP_ID`, `FB_APP_SECRET`).

1. **Permissions.** Add `pages_read_user_content`, `pages_manage_engagement` and
   `instagram_manage_comments` to the app and request Advanced Access for them.
   The login of the comments page asks for these beside the seven of a new
   connection; no other login asks for them.
2. **Webhooks, object Page.** Turn on `feed`. A Page sends its comments only
   once they are set up for it; the helpdesk subscribes each Page itself.
3. **Webhooks, object Instagram.** Turn on `comments` once the app has Advanced
   Access to `instagram_manage_comments`; before that Instagram sends none, and the
   helpdesk reads the comments every five minutes. It is one switch for every
   account connected through the app: the comments of an account that is not set up
   here are dropped, and private messages in the same notification are kept.

For Instagram Meta also requires that the app is Live and the account is public
([Instagram webhooks](https://developers.facebook.com/documentation/instagram-platform/webhooks)).

### One Page in several accounts

Meta keeps one subscription for an app and a Page. The helpdesk writes it as a
whole, with the fields of private messages always in it. Removing a Page from
one account no longer silences another that has it: before the app is taken off,
Meta is asked whether it lets any of the others have the Page. An inbox whose
access has ended, or that was made with the id of a Page and the access of
another, does not count, and the app is taken off. Whoever logs in for the Page
again gets the private messages back.

The comments of a Page go to one account only, the first that has set them up. A
second one can finish the wizard too; its Comments section then says that another
account has the comments. It receives those written from then on within five minutes
after the first has removed the Page.

### Not verified with Meta

The tests run against a stand-in, not against Meta. Check these with your own
app and Page before you rely on them:

- what Facebook's window shows to a person without a role in the app while a
  permission is not approved, and whether one permission can be declined alone
  when the app uses Facebook Login for Business (Meta describes that login as all
  or nothing);
- that Meta names the Page or the Instagram account in the permissions of a Page
  token, by which the helpdesk decides whether a permission is for this source;
- that Meta shows a Page's subscriptions to the access of that Page only, and
  names the Page of an access and its kind (`profile_id`, `type`), by which the
  helpdesk tells whose a Page is;
- whether writing a Page's subscription replaces its fields. The helpdesk assumes
  so and reads them again after every write;
- that Meta states the end of the 90 days for a Page's token too, not only for a
  person's;
- that comments are delivered once `feed` and `comments` are on.

## Testing without Meta

The end-to-end tests (`e2e/tests/meta-comment-access.spec.mjs`, one test per
scenario of the contract) run against `e2e/stand-in-meta/server.mjs`, which says
what a Page's token may do, lists the Pages of a login, and keeps and replaces a
Page's subscription. Facebook's login window is answered in the browser. The
second helpdesk process of the stack plays one that takes no comments in, by
`INCLAMO_META_COMMENT_RECEIVER=0`, honoured only with `INCLAMO_E2E=1`. The Pages, tokens and logins are invented.
