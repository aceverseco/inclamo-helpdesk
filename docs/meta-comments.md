# Comments on Facebook and Instagram

Access to the comments under the posts and Reels of the connected Facebook
Pages and of the Instagram accounts linked to them, and the choice of what
happens to them. The behavior is described in
[behavior/meta-comment-access/spec.md](behavior/meta-comment-access/spec.md).

**This version does not take comments in yet.** An administrator can already
give the helpdesk access; the button that starts comments appears when the
helpdesk can receive them. Nothing about private messages depends on this page.

## For administrators

### Where it is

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

**Set up** opens two steps. First, who sends the replies: a person checks first
(selected every time) or the AI sends by itself, and then only for the kinds you
tick, questions about a product or requests for a link. Second, a look at the
whole choice: complaints, criticism and insults go to your team, spam is
skipped. Nothing starts before **Start receiving comments**; closing the window
earlier changes nothing.

Only comments written after the start come in. The settings of Messenger and
Instagram Direct, and the AI agent that answers there, stay as they are.

A setup cannot be changed or switched off on the page yet. It ends when the inbox
of the Page is removed; a Page connected again is set up again.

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

Taking an account out of the variable, in the same way, is the way back. Within
an hour of that the helpdesk stops asking Facebook for the comments of its Pages. Private messages
stay subscribed, and the setups are kept with their start time.

### The Facebook app

The page uses the app Pages are connected with (`FB_APP_ID`, `FB_APP_SECRET`).

1. **Permissions.** Add `pages_read_user_content`, `pages_manage_engagement` and
   `instagram_manage_comments` to the app and request Advanced Access for them.
   The login of the comments page asks for these beside the seven of a new
   connection; no other login asks for them.
2. **Webhooks, object Page.** Turn on `feed`. A Page sends its comments only
   once they are set up for it; the helpdesk subscribes each Page itself.
3. **Webhooks, object Instagram. Leave `comments` off** until this helpdesk takes
   comments in. It is one switch for every account connected through the app, not
   for those set up here. Until then Chatwoot fails on such a notification, and
   private messages delivered in the same one are not processed.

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
stack takes comments in by `INCLAMO_META_COMMENT_RECEIVER=1`, honoured only with
`INCLAMO_E2E=1`: it stands for the part that is missing and must not be set
anywhere else. The Pages, tokens and logins are invented.
