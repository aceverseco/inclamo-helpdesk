# Shops on marketplaces

An administrator connects a shop on a marketplace to the helpdesk, and the shop's
dialogs come to an inbox of their own beside the other channels. This version
knows five platforms. On three of them buyers write to the seller, and on
monomarket its support does:

- Prom.ua (`prom`), where a shop is connected with a key made in its cabinet. The
  same key brings the shop's dialogs on Bigl, a site of the same owner;
- Rozetka (`rozetka`), where it is a key too, made for one of the shop's roles
  (section 14);
- OLX in Ukraine (`olx`), where there is no such key: the seller signs in at OLX
  and allows the access. It needs an application OLX approved for the operator of
  the installation (section 11);
- monomarket (`monomarket`), which has no chat with buyers: the requests of its
  support come in and are answered. A shop is connected with a key, and the
  operator enters the address of monomarket's API first (section 16).

On the fifth, Epicentr (`epicentr`), the buyer writes to nobody: the operators of
Epicentr's call centre do, in the comments of an order (section 15). A shop is
connected there with a key too, which Epicentr calls a token.

The behavior is described in
[behavior/marketplace-connection/spec.md](behavior/marketplace-connection/spec.md),
[behavior/marketplace-inbound/spec.md](behavior/marketplace-inbound/spec.md),
[behavior/marketplace-replies/spec.md](behavior/marketplace-replies/spec.md),
[behavior/prom-bigl-chat/spec.md](behavior/prom-bigl-chat/spec.md),
[behavior/rozetka-chat/spec.md](behavior/rozetka-chat/spec.md),
[behavior/rozetka-questions-and-reviews/spec.md](behavior/rozetka-questions-and-reviews/spec.md),
[behavior/olx-connection/spec.md](behavior/olx-connection/spec.md),
[behavior/olx-chat/spec.md](behavior/olx-chat/spec.md),
[behavior/epicentr-order-comments/spec.md](behavior/epicentr-order-comments/spec.md) and
[behavior/monomarket-support/spec.md](behavior/monomarket-support/spec.md).

On all of them messages come in and replies leave. What buyers ask and write in public
on Rozetka can be read and answered here too, on a page of its own (section 17).

Sections 1 to 3 are for the operator of the installation, sections 4 to 10 for
the administrator of an account. What is different on OLX is in section 11, for
the operator, and in section 12, for the administrator. What is different on
Rozetka is in section 14, on Epicentr in section 15 and on monomarket in section 16,
for both. The public questions and reviews of Rozetka are in section 17, also for both.

## 1. Offer a platform

`INCLAMO_MARKETPLACES` in the instance's environment file (see
[install.md](install.md) and `deploy/env.template`) names the platforms a shop
can be connected on, by their short names and separated by commas:

```
INCLAMO_MARKETPLACES=prom,olx
```

It is empty by default, and then no shop can be connected. There is no word for
"all": each platform is switched on knowingly. A name this version does not know
is ignored, and the log says so once; so is `olx` while the application of
section 11 is not entered, and `monomarket` without the address of section 16. After
changing the variable create the containers anew, as [install.md](install.md) shows;
`restart` would keep the old value.

**Offer `prom` only after you have tried it with a shop.** The channel is built
after Prom's documentation and tested against a stand-in for Prom (section 13), not
against a live shop, and that documentation leaves things open. So name `prom` on an
installation for trying first, or where nobody will connect a shop meanwhile. Connect
one shop whose owner knows of the trial, let somebody of yours write to it as a buyer,
and answer. Send a text, a picture, a PDF, and a text with a link and a phone number;
then switch the chat off in the Prom cabinet and send one more, which has to fail and
say that chat is switched off. Each reply has to be in the dialog on Prom once,
unchanged, and in the helpdesk once, also some minutes later. Do the same on Bigl if the
shop sells there, and look that each answer is on the site the buyer wrote from. Dialogs
of Bigl have to come in also after several buyers have written on Prom.ua: from then on
the helpdesk knows the shop's number, and leaves out dialogs with another one in their
name. Have the buyer correct a message, and look at what the helpdesk shows of the
messages Prom itself puts into a dialog. If something is not so, take `prom` off the
setting again and disconnect the shop. For `rozetka`, `epicentr` and `monomarket` the same
holds, each with a trial of its own (sections 14 to 16).

**The same holds for `olx`**, and there the trial begins with a question OLX's
documents leave open: whether they give the chats about adverts that were placed by
hand on the site, or only of those placed by a program. Connect the account of a seller
who knows of the trial, and have somebody write to it about an advert placed by hand.
If that chat does not come in, OLX is of no use here: take `olx` off again. Then answer
with a text, with a text and two pictures, and with a text that has a link and a phone
number, and compare the times of the messages with those in the OLX app. Look there
too whether the chat still shows as unread after the helpdesk has read it, and open a
picture you sent once more on the next day.

The setting is for the whole installation: every account on it is offered the
same platforms. **Settings, Marketplaces** is in the menu of administrators
while the setting names a platform, or while a shop is connected somewhere on
the installation.

Taking a platform off the setting only stops new connections. The shops already
connected stay connected, and their administrators can still give them a new key,
sign in again or disconnect them.

## 2. What the installation needs

- **Encryption.** Keys and accesses are stored encrypted, so the three
  `ACTIVE_RECORD_ENCRYPTION_*` keys must be set, as they are on every instance
  `deploy/install.sh` sets up. Without them a shop cannot be connected: the page
  says so and offers no button for it.
- **Outgoing HTTPS** to the platform: for Prom.ua `https://my.prom.ua`, under
  `/api/v1`, and the addresses Prom gives for the files of messages, which may be
  on other hosts; for Rozetka `https://api-seller.rozetka.com.ua`; for
  Epicentr `https://mp-api.epicentrm.com.ua` (section 15); for monomarket the
  address you entered (section 16); for OLX `https://www.olx.ua`. The helpdesk
  waits ten seconds at most for an answer, sixty when it sends a file, and twelve
  for all it asks when a seller comes back from OLX.
- **An address of yours** only for OLX, which sends the seller's browser back to
  the helpdesk (section 11), and fetches the pictures of your replies from it. No
  platform tells the helpdesk of a new message.
- **The worker (Sidekiq)**, with its schedule. The platforms do not call the
  helpdesk when somebody writes, so a job asks them. Without a running worker no
  message comes in and no reply leaves, and nothing on the page says so. How much
  that costs with many shops: [scaling.md](scaling.md).
- **The right time on the server.** What was written from two minutes before the
  connection on counts as new, by the helpdesk's clock. Where that clock is more
  than two minutes ahead, messages of the first minutes are taken for past ones
  and do not come in until the buyer writes again. Have the server set its clock
  by the network, as most systems do.

## 3. What the helpdesk keeps

For each shop: the platform, the name the administrator gave it, the key
(encrypted), a fingerprint of the key by which the same key is recognised, the
shop's number on the platform where that is known, the day the key ends if it
was entered, and the inbox. The key is in no page, no answer of the API and no
log. An installation that reports errors to Sentry (`SENTRY_DSN`) sends what was
typed in a form along with an error; the key is taken out of the report first.

For an OLX account the name and the number are OLX's own, and in place of the key
there is the access OLX gave: two tokens, encrypted, and when each of them ends.
OLX also tells the account's email and phone; neither is kept. The code a seller
comes back with is used once and not kept, and all three are out of the same
places as a key.

For each dialog: the platform's numbers of the dialog, the buyer and the
messages, the order, product or advert it is about, and how far it was read; for each
reply a fingerprint of its parts, by which they are known again on the platform, and what
the platform said of them. Texts, names and phones are only where the helpdesk has
them for every channel: in the conversation and the contact. Files of messages are
copied to the installation's attachment storage. Of public questions and reviews more
is kept here, and section 17 says what.

For an Epicentr shop the names of those who write for the shop, and their numbers there,
are kept with the connection as well: of the one your replies stand under, and of whoever an
administrator marked (section 15). They stay when a conversation or the contact is deleted
and when the shop is disconnected, and go with the inbox. Taking a mark back removes a
colleague's name, unless your replies stand under it.

Disconnecting a shop erases its key and the fingerprint. The rest stays with the
inbox, so that the shop can come back to it. Deleting the inbox, or the account,
deletes all of it. Deleting one conversation deletes it here only, and its
messages are not brought in again; when the buyer writes once more, a new
conversation begins with that message.

## 4. Make a key on Prom.ua

The owner of the company, or a user with the administrator's role there, makes
the key in the Prom cabinet: **Налаштування → Управління API-токенами**
(Settings, API tokens).

1. Create a token, or open one you have.
2. In its rights find the chat and choose **Чат: читання та запис** (Chat: read
   and write). A token made for orders often lacks this right. The helpdesk
   needs no other.
3. Choose how long it lives, from a day to a year, and note the last day.
4. Copy the token.

The token opens Bigl as well: there is no other one to make for it.

A token of its own for the helpdesk is best: it can then be changed or closed
without touching your other programs.

These steps follow Prom's own help pages; the cabinet may name things
differently by the time you read this.

## 5. Connect the shop

1. Open **Settings, Marketplaces** and press **Connect a shop**.
2. Enter the shop's name as your team should see it, the key, and the day the
   key ends. The day is optional, but Prom does not tell it to the helpdesk:
   without it nobody is warned here.
3. Press **Connect**. The helpdesk reads the shop's dialogs with the key, and
   only when Prom gave them does it make anything.

The shop is then listed as Connected, with a line that says who writes there:
on Prom.ua, the buyers. Another line has Prom.ua and Bigl, each with how it is read.
The account has a new inbox, "Prom.ua · *shop's name*",
with the account's administrators as its members. Add the rest of the team under
Settings, Inboxes. People answer there: an AI agent the account may have does not
get the new inbox by itself, and an administrator can tick it under Settings, AI
agent, as any other.

When the form refuses, nothing was made, and what you typed is still there:

| The form says | What to do |
| --- | --- |
| Prom.ua does not accept this key. It is wrong or out of date. | Copy the whole key again. If its last day has passed, extend it in the cabinet or make a new one. |
| The key works but may not read chats. | Open "Chat: read and write" for the key in the cabinet, then press Connect again. |
| Prom.ua does not answer. | Try again in a few minutes. If it goes on, ask the operator whether the installation reaches `my.prom.ua`. |
| This shop is already connected on this installation. | A shop is connected once on an installation, in one of its accounts. Disconnect it there first. The form does not say which account that is. |

Two things the check cannot see on Prom.ua:

- **Whether the key may write.** A key with the right to read only is accepted,
  and shows itself only when a reply is sent: the reply fails and names the right
  (section 10). Choose "read and write".
- **Whose key it is, while the shop has few dialogs.** Prom names the shop only
  inside its dialogs, and the helpdesk is sure of it once at least two buyers
  have written. Until then it recognises the same key, but not another key of a
  shop that is already connected, nor a key of a different shop entered as the
  new key of this one. Check the shop yourself in those cases. A second key of a
  connected shop is found later, by its dialogs (section 7).

## 6. What comes in

Once the shop is connected, the helpdesk asks the platform for new messages by
itself: Prom.ua every 30 seconds, so a message is usually in the inbox within a
minute, and Bigl, Rozetka and OLX every minute, so there it may take two. One dialog on
the platform is one conversation, and each message has the time it was written. What is
special on OLX is in section 12.

- **Dialogs of Bigl** come to the same inbox. The section beside the conversation names
  the site, and an answer goes back to that site. Prom does not say whether a buyer has
  one number on both sites, so somebody who writes on both has two conversations and two
  contacts.
- **Dialogs from before the connection** are not brought in. When a buyer writes
  in one again, its conversation begins with up to 20 of the dialog's messages of
  the last 30 days, shown as past ones: nobody is notified of them, and their
  files stay on the platform, with a line that names each.
- **Your own answers from the platform's cabinet** or its app come in too, marked
  "Written on Prom.ua" or "Written on OLX". If an AI agent had the conversation, it
  goes to the team. Reports count such an answer from the buyer's message to the time
  you wrote it.
- **A resolved conversation** is open again when the buyer writes, as in any other
  inbox.
- **Files** are copied within the installation's limit for attachments. When one
  cannot be copied, or does not come within half a minute, a line in its place
  says to see it on the platform. Messages with many files may come in over
  several readings, in their order.
- **A message of a kind the helpdesk does not know** is a line that says the same.
- **Notices of Prom itself** are lines that begin with the name of the site. They are
  nobody's words: they open no conversation and do not change who has it. A dialog in
  which only Prom wrote has no conversation; once the buyer writes, it begins with those
  lines.
- **A dialog your own people began in another shop** on Prom does not come in: whoever
  is there is not your customer. The name of a dialog has the number of the shop it was
  written to, and the helpdesk is sure which number is yours once at least two buyers
  have written to you, and more than to any other shop. Until then everything comes in,
  and so it does again while as many of your people have written to one other shop as
  buyers to you: a dialog too many is better than a buyer left out.
- **The order, product or advert** the dialog is about is named beside the
  conversation, in the place of the store's orders. An order is a link to its page in
  the Prom cabinet (Prom's documents do not name that address, so it may change); for a
  product Prom gives only a number. An advert of OLX has its title and is a link to
  it, or only its number where OLX does not show it any more.
- **The buyer** is a contact of its own. A phone the platform gives is shown with
  that contact as "Phone on the marketplace" and is not used to find or join
  other contacts.

The helpdesk does not tell the platform that a message was read here.

**A message that is corrected on Prom.ua or Bigl** within a day after it was sent gets its
new text here too, a quarter of an hour later at most, and says "Edited on Prom.ua" with
the time. It stays where it was, a resolved conversation stays resolved, and nobody is
notified: an answer that was given before may not fit any more. A correction after more
than a day is not seen here. In a shop with many hundreds of messages a day it may take
longer than that quarter of an hour. A reply sent from here and corrected in the cabinet
gets its new text too; one that left as several messages keeps its text, and only says
that it was edited: look at it on the platform.

## 7. When something is wrong

**Settings, Marketplaces** shows trouble in the shop's row. The page does not
refresh by itself: open it again to see the present state.

While the shop is **Connected**, the helpdesk goes on by itself:

| The row says | What it means | What to do |
| --- | --- | --- |
| Prom.ua has not answered since … | The platform is down, or the installation does not reach it. It is asked again after longer and longer waits, 15 minutes at most. What buyers write meanwhile comes in afterwards. | Nothing at first. If it goes on while the Prom cabinet works, ask the operator whether the installation reaches `my.prom.ua`. |
| Bigl has not answered since … | Prom gives no dialogs of Bigl, and did before; it may also refuse the key for Bigl alone. Those of Prom.ua go on. What buyers write on Bigl meanwhile comes in afterwards. | Answer urgent dialogs of Bigl in the Prom cabinet. |
| Prom gives no Bigl dialogs for this shop. | They have never come. It is no fault of the shop or its key, and it is tried again, after 15 minutes at the latest. | Nothing, if the shop does not sell on Bigl. If it begins to, its dialogs come in by themselves, from the connection of the shop on. |
| The key may no longer read chats. | The key is good, and the right to read chats was taken from it. It is tried again every 15 minutes. | Open "Чат: читання та запис" (Chat: read and write) for the key in the Prom cabinet. The key stays the same. |
| Since … one conversation on Prom.ua cannot be read. | The platform does not give one dialog, or one of its messages cannot be filed yet. It is tried again after 1, 5 and then every 15 minutes; no message is given up because the platform does not give the dialog, unless it says three times that it has no such dialog any more. | Read that dialog in the cabinet meanwhile. |
| OLX takes no requests from this server until … | OLX counts the requests of a server and shuts out one that asks too much, for half an hour. It concerns every OLX account of the installation, whoever caused it. No account is stopped, and what buyers write meanwhile comes in afterwards. | Answer urgent chats in the OLX app. A reply from here fails with the same time. If it comes again, tell the operator: [scaling.md](scaling.md) has the limits. |
| OLX does not accept the application of this installation. | It is not about your account, and signing in again does not help: OLX has switched off the application, or its secret was replaced. It is tried again every 15 minutes. | Tell the operator (section 11). It goes on by itself once the application is in order. |
| OLX does not let us read the chats of this account … | The account is known to OLX, and its chats are refused. It is tried again every 15 minutes. | Wait an hour. If it does not pass, press **Sign in again**. |
| Some messages may not have come in. | On OLX, one part of a long list of chats has not come for several rounds; the other chats are read as always. For any platform, something may have gone wrong in the helpdesk itself. It is tried again either way, and what is missing comes in afterwards. | Look through the chats on the platform. If it goes on, ask the operator to look into the worker's log. |
| One message could not be read, so it was left out. | A message made no sense, or could not be filed three times, or its dialog was gone from the platform before it was read. The conversation has a line in its place, and the messages after it are there. | Open the conversation with the link, and see the message in the cabinet. The notice goes when the conversation is resolved, and after seven days in any case. |

When the platform asks the helpdesk to slow down, the shop is left alone for as
long as the platform says, and the page shows nothing: the messages come later.

A shop that is **Stopped** is not asked for anything until somebody acts. The
conversations an AI agent had in its inbox are with the team:

| The row says | What to do |
| --- | --- |
| Prom.ua no longer accepts the key. | Its last day has passed, or it was deleted in the cabinet. Make a key (section 4), press **New key** and enter it. Reading goes on where it stopped: what buyers wrote meanwhile comes in. |
| OLX no longer lets us in: the access ran out or was taken back. | The application was removed in the settings of the OLX account, its password was changed, or nothing was asked with the access for thirty days. Press **Sign in again** (section 12). Reading goes on where it stopped. |
| This shop is already connected on this installation. | Two keys turned out to be of one shop: they open the same dialogs, which on Prom shows only once at least three buyers have written. The shop whose key was entered later was stopped. If that was a key of another shop, entered here by mistake, press **New key** and enter the right one: reading goes on where it stood before the mistake. Otherwise disconnect it, and use the inbox of the first. |

## 8. When the key ends

If the day was entered, the page warns from 14 days before it, and so does the section
beside every conversation of the shop, where the whole team reads it. Once the platform
has refused the key, that section says that a new one is needed, also when no day was
entered. An administrator then either:

- extends the token in the Prom cabinet, presses **New key or date** and enters
  only the new day. The key stays as it is; or
- makes a new token, presses **New key or date** and enters it with its day. A new
  key has a day of its own: without one the shop has none.

A new key is checked like the first one. When it is refused, or belongs to
another shop, the earlier key stays in use. The inbox, its conversations, its
members and its settings stay in any case.

## 9. Stop and come back

**Disconnect** erases the key in the helpdesk, and nothing more is asked of the
platform. The inbox and its conversations stay, and the team can read them; those
an AI agent had go to the team. The token itself still exists on Prom.ua: close it
in the cabinet if nothing else uses it.

**Connect again** asks for a key and brings the shop back to the same inbox. The
earlier key will do if it is still valid. What buyers wrote in between is past by
then: it comes in without a notification, and only when the buyer writes in that
dialog again. Look through the shop's dialogs in the cabinet after a longer break.

Deleting the inbox under Settings, Inboxes deletes its conversations and ends
the connection. The shop can then be connected anew, with a new inbox. The
helpdesk deletes an inbox in the background, so this may take a moment.

## 10. Answer a buyer

Only the buyer writes first. A dialog begins on the marketplace, so the inbox is not
offered when somebody starts a new conversation from a contact.

Answer in the conversation, as in any other inbox. The reply goes to the same dialog
on the platform: its text first, then each file as a message of its own. On OLX the
files go in one message with the text. Private notes stay in the helpdesk. The answers
you still give in the platform's cabinet come in as section 6 says. All that is said here
of Prom.ua holds for Bigl; a reason why a reply failed names the site.

**What Prom.ua takes.** Messages of up to 2,000 characters, and files in JPG, PNG or
PDF of up to 10 MB each. A longer text leaves as several messages, split between
sentences. Bold and italic made in the reply box arrive as the words alone, and every
other sign as it was typed. Links and phone numbers are sent, because Prom's
documentation does not forbid them; if Prom refuses one, its reason is shown.

**What OLX takes.** Messages of up to 4,000 characters, and with each reply up to nine
pictures in JPG or PNG of up to 10 MB each. OLX takes no message without a text, so
write a few words to a picture: a picture alone does not leave. The pictures go with the
last part of a longer text. OLX's documents name none of these numbers; they are what
other integrations found. OLX may change a phone number or a link in a message: look at
the chat there when you send the first one.

**The whole reply is checked before any of it leaves.** With a file the platform does
not take the text stays here too. The helpdesk does not change what a person wrote: it
does not send the reply, and says why.

**When the platform does not say whether it took a reply**, the helpdesk does not send
it again. It looks for the reply in the dialog after 15, 45 and 120 seconds. Meanwhile
the message looks sent, as every message does while it is on its way; if it is not
there after the last look, it is marked failed. A platform may show a text or a picture
otherwise than it was sent. So where the dialog holds a message of the shop from that
moment that the helpdesk does not know, it says that it could not check, and Retry does
not send the reply either.

**Some platforms check a reply after they took it**, as Rozetka does. The message says
sent while the check goes on, delivered when it passed, and failed when the reply was
blocked, with the platform's reason. The buyer has nothing of a blocked reply; of one that
left as several messages he has those that passed. Retry does not send it again, because the
same words would be blocked again: write a new text. A conversation that was resolved
meanwhile is open again, with the same assignee, and one the AI agent had is the team's.
Where the platform has not decided within a day, the message stays sent.

**When the helpdesk itself was stopped** before a reply began to leave, the reply
leaves once it runs again. Where the reply was lost with the stop, it is marked failed
some five minutes later. Press Retry.

**Texts nobody types**: the greeting and the out-of-office text of the inbox and the
account's text for conversations resolved by themselves go to buyers on Prom.ua and on
OLX, where nothing forbids them. A satisfaction survey is never sent on a marketplace,
also when it is on for the inbox.

**An AI agent**, where it answers the inbox, keeps to the same rules. Its text is made
plain, and loses what the platform does not allow. Before its reply leaves, the dialog
is read once more: when the shop has answered on the platform meanwhile, the reply is
not sent, and neither is it when the platform names an answer it does not show yet. A
reply of the AI agent that did not arrive gives the conversation to the team,
also when the AI agent has resolved it meanwhile and nobody has written since. What a
person has closed stays closed, unless the platform blocked the reply after taking it.

### Why a reply failed

A reply that did not arrive is marked "Failed to send". Hold the pointer over the mark to
read the reason. **Retry** beside it sends only what has not arrived, and after an
answer that was lost it looks into the dialog first. Nothing is sent later by itself: a
person decides, because the dialog may have gone on. The reasons are in the language of
the account. Where a part of the reply has arrived, the reason says how many parts did,
in place of "was not sent" or "Nothing was sent".

| The reason | What to do |
| --- | --- |
| The shop is not connected, so the reply was not sent. | An administrator connects it again, or enters a new key (sections 7 and 9). Then press Retry. |
| The key may not send messages. Open "…" in the cabinet. Or: … does not let this shop send messages. | Open "Chat: read and write" for the key in the Prom cabinet (section 4), then press Retry. The key stays the same. Where the reason names no right, look in the cabinet at what the key, and the shop, may do. |
| … takes only … up to … MB, or: does not take the file "…", or: the file "…" is too large. Nothing was sent. | Write the reply anew with the file in one of the types named, or a smaller one. The type is told by what is in the file: a new ending of its name changes nothing. |
| Files in one reply … at most. | OLX takes nine. Send the rest in another reply, with a few words. |
| A file of this reply could not be read. | Attach the file again in a new reply. If it happens again, tell the operator: the installation's storage does not give the file. |
| … cannot show a message of this kind. | A form, a card or a set of buttons, which a program or an automation sent. Write it as text. |
| Nothing is left to send. | The text had only signs or addresses that do not go to the platform. It is said of texts of an AI agent or an automation. Write to the buyer yourself. |
| … refused the reply: … Or: … refused the reply and did not say why. | The words after the colon are the platform's. Put right what they name, then press Retry. Where the platform did not say why, look at the dialog in the cabinet. |
| Chat is switched off in this shop's settings on Prom, so the reply was not sent. | Switch the chat on in the settings of the shop in the Prom cabinet, then press Retry. |
| … asks us to slow down, so the reply was not sent. | Press Retry after a minute, or after the time that is named. If it comes often, tell the operator: [scaling.md](scaling.md) has the limits. |
| The helpdesk has used up the requests … takes in a minute, so the reply was not sent. | Press Retry after a minute. The platform has nothing against the reply: the helpdesk asks less than the platform allows. If it comes often, tell the operator: [scaling.md](scaling.md) has the limits. |
| OLX takes no requests from this server until … The reply was not sent. | OLX has shut out the server the helpdesk runs on (section 7). Press Retry after the time that is named, or answer in the OLX app. The time is by the clock of the inbox's business hours, or of the account where those have none; where neither is set it is followed by "UTC". |
| … takes a file only together with a text. | OLX does. Add a few words to the file, in a new reply. |
| … does not accept this helpdesk's application. | It is not about your shop: tell the operator (section 11). |
| … does not answer, so the reply was not sent. | Nothing has left. Press Retry in a few minutes. |
| The reply is not in the dialog. You can send it again. | The reply was lost on the way: the connection broke, or the helpdesk was stopped. Press Retry. |
| We could not check whether … took the reply. | The connection broke. Afterwards the dialog could not be read, or it holds a message of that moment that may be this reply, shown otherwise than it was sent or only named by the platform and not shown yet. Look at the dialog in the cabinet. If the reply is there, there is nothing to do. If it is not, press Retry: it looks first, and sends only what is certainly not there. Where it gives the same reason again, write the reply anew. Where another reason stands before it, such as "The shop is not connected.", that kept us from looking: put it right first. If the shop is read before that and the reply is found, the message turns to sent by itself. |
| … of … parts were sent. Sending again sends the rest. | It stands after one of the other reasons, which is that of the part that failed. Put that right and press Retry; the buyer does not get the first parts twice. |
| … of … parts were sent. Send the rest as a new reply. | The part that failed cannot leave as it is, for the reason before it: a file that could not be read, for one. Send what is missing in a new reply; Retry would fail in the same way. |
| A part of this reply was sent before, and the rest no longer fits it. | The rules of the platform changed between two attempts. See in the cabinet what arrived, and write the rest as a new reply. |
| This dialog is not found on … | The conversation was not begun by a buyer on the platform, or the platform no longer has the dialog. Look in the cabinet. |
| The shop has already answered on …, so the AI agent's reply was not sent. | Nothing: the answer from the cabinet is in the conversation, and the conversation is yours. |
| We could not read the dialog on …, so the AI agent's reply was not sent. | The conversation is yours. The platform did not answer, or it names an answer of the shop that it does not show yet. Read the dialog in the cabinet if its last messages are missing here, and answer. |
| Replies do not leave for … from here yet. | This version only connects shops of that marketplace. Answer in its cabinet. |
| The reply could not be sent to … | Something went wrong in the helpdesk itself. Press Retry in a minute; if it fails again, ask the operator to look into the worker's log. |
| … does not take this reply as it is, so it was not sent. | A rule of the platform this version has no words for. Make the reply simpler: a short text without files. |

Other marketplaces have rules Prom.ua and OLX do not have, and reasons for them. Those
of Rozetka are in section 14, those of Epicentr in section 15, those of monomarket in
section 16, and the others are here for the platforms of later versions:

| The reason | What to do |
| --- | --- |
| … does not allow "…". | The platform allows no links, no contacts, or not this sign. Rozetka allows none of them. Change the fragment that is named, in a new reply. |
| … takes only one message of up to … characters. | Make the text shorter. |
| … takes no files here, or: takes only text here. | Send the text alone. Epicentr takes only text. |
| This order is not found on … | On Epicentr: the order is no longer there. Look in the cabinet. |
| Files cannot be sent to … from the helpdesk yet. | That is Rozetka in this version. Send the text without the file, or answer on the platform. |
| The dialog is closed on … | Nobody can write in it any more. The buyer has to begin another. |
| … takes no automatic texts. | Nothing, or write to the buyer yourself. |
| … blocked this reply. Write a new text. | The platform took the reply and its check, or a moderator, did not let it through; where the platform says which, the reason does too. Retry does not help: write it in other words. |

## 11. OLX: the application of your installation

A seller does not give the helpdesk a key of OLX. He signs in on OLX's own page
and allows an *application* to act for his account. OLX approves an application
for a company, and one application serves every seller of the installation.
Without one, OLX is not offered.

**Every installation needs an application of its own.** This repository holds
none, and nobody may lend you theirs. In the
[terms of the developer portal](https://developer.olx.ua/doc/regulations.uk.pdf),
section 2, point 5a, the developer guarantees that «він не передаватиме Ключ API
OLX третім особам» (he will not pass the OLX API key to third parties) and answers
for what anybody does with a key he passed on. So do not enter an application you
were given, and do not put yours on a server that is not yours.

**The approval is OLX's decision, and it may be a refusal**: the terms leave OLX
that right (section 2, point 8). OLX also asks not to register end sellers "as if
they were Partners"; a partner is the company that builds the integration. If you
run the helpdesk for your own shop only, ask OLX before you count on it.

### File the application

1. Sign in at [developer.olx.ua](https://developer.olx.ua) with an OLX account of
   your company and fill in the partner's details: the company with its tax ID and
   website, what the application is for, its owner, contacts and a phone number.
2. Add the application: its name, its website, a description and the redirect URI.
   The redirect URI is the address OLX sends the seller back to:

   ```
   https://<address of your helpdesk>/inclamo/olx/callback
   ```

   It begins with the same address as `FRONTEND_URL` in the environment file,
   letter for letter. OLX takes only HTTPS addresses that are open to the public,
   not `localhost`. Several are separated by a space.
3. In the description say what the helpdesk does: it reads the chats about the
   seller's adverts, shows them to the seller's team, and sends the team's answers
   to the same chats. It writes to nobody first and changes no adverts.
4. Wait for the letter. Until then the portal shows "waiting for acceptance", then
   "active" or "declined". OLX names no term.

### Enter it

When the application is active, open **Your apps** and press **Generate new
secret**. OLX shows the secret once. Put the id and the secret into the
environment file, name `olx` in the list, and create the containers anew:

```
INCLAMO_MARKETPLACES=prom,olx
OLX_UA_CLIENT_ID=<client id>
OLX_UA_CLIENT_SECRET=<client secret>
```

Both are needed: with one of them OLX stays off the page, and the log says that its
application is not set. Keep the secret in that file only. Whoever has it can act
as your application.

This version knows OLX in Ukraine. In every other country OLX is a site of its
own, with its own accounts and its own applications; the page does not offer those
countries, and the API refuses them.

### When the secret is replaced

**Generate new secret** ends the old secret at once. From that moment until the
new one is in the environment file and the containers are created anew:

- nobody can connect an OLX account. The page says that OLX does not let this
  helpdesk read chats and that the operator has to settle it. It says the same when
  OLX approved the application without the chats, or for less than the helpdesk asks
  for. When OLX has switched it off, the seller may be stopped on OLX's own page
  already;
- the helpdesk cannot renew the accesses it has, which OLX gives for minutes only.
  It does not take that for a refusal by the sellers: their accounts stay
  connected, and with the new secret it goes on by itself.

So have the environment file open before you press the button. Do the same at once
when the secret may have been seen by somebody else.

OLX does not say whether the accesses sellers gave earlier outlive a new secret. If
one does not, its administrator signs in again (section 12).

### One limit for the whole server

OLX counts the requests of a server's address, not those of an account, and shuts an
address out for half an hour when it asks too much. The helpdesk stays well below that
for all connected accounts together. It cannot see other programs behind the same
address that ask OLX: they use up the same limit, so let them have an address of their
own. When OLX shuts the address out all the same, the page of every account says until
when, and the log of the worker has a line "olx shut this address out" with OLX's
`Request ID`. Give OLX that number if the block does not end. How many accounts fit:
[scaling.md](scaling.md).

### The pictures of replies

OLX does not take a file. It takes an address and fetches the file itself, so the
helpdesk gives it one under `/rails/active_storage/` of your installation, which has to
be open to the internet. The address needs no sign-in, because OLX has none here. It
holds a signature, leads to that one file and ends after 24 hours. It is made when the
reply leaves, and what the helpdesk logs of sending does not hold it. Two things to look
after:

- a proxy or a CDN that keeps answers may go on giving a picture after the 24 hours,
  because Chatwoot marks these answers as fit to be kept. Have it keep nothing under
  `/rails/active_storage/`;
- an access log, of a proxy or of the helpdesk's web process, holds the whole address
  once OLX has fetched the picture. Whoever reads the log within the 24 hours can open
  it.

## 12. OLX: connect an account

1. Open **Settings, Marketplaces** and press **Connect an OLX account**. The page
   says what OLX will ask for. OLX has no permission for the chats alone, so it
   asks for the whole account; the helpdesk uses the chats, the buyers' names and
   the titles of the adverts.
2. Press **Go to OLX**, sign in there with the account that posts the adverts, and
   allow the access. The password is entered on OLX's page only.
3. OLX brings you back. The helpdesk reads the account and its chats, and only when
   both could be read does it make anything.

The new inbox is called "OLX · *name of the OLX account*". All that sections 5 and 9
say about members, the AI agent, disconnecting and deleting holds for it too, and
only the buyer writes first there as well. There is no key and no last day to enter:
the helpdesk renews the access by itself whenever it needs it. Only an access that is
not renewed for thirty days ends, as when the installation stood still for so long, and
the seller has to sign in again. An account that was connected with an earlier version,
which did not read the chats, is read from now on by itself: what buyers wrote since it
was connected and nobody opened in the OLX app comes in.

Come back within thirty minutes and in the same browser. When nothing was
connected, the page says why, and you can start again there:

| The page says | What to do |
| --- | --- |
| OLX gave no access. Nothing was connected. | The access was not allowed at OLX. Start again and allow it. |
| The sign-in took too long or was opened in another browser. | Start again and finish in the browser you started in. It says the same when you have signed out of the helpdesk there meanwhile or somebody else has signed in, and when an address of an earlier sign-in is opened again. |
| OLX did not confirm the sign-in. | Start again. The code OLX sends you back with works once and for ten minutes. |
| OLX does not let this helpdesk read chats. | It is not about your account: the operator has to look at the application (section 11). |
| This OLX account is already connected elsewhere on this installation. | An account is connected once on an installation. Disconnect it there first. The page does not say which account of the helpdesk that is. |
| You signed in to another OLX account. | You pressed **Sign in again** beside one account and were signed in at OLX with another. Sign out at OLX and try again. |
| OLX does not answer. | Try again in a few minutes. |

**Sign in again** beside an account gives the helpdesk a new access to it, and
brings a disconnected one back to the same inbox. Connecting such an account as if
it were new does the same: OLX tells whose account it is.

**Disconnect** erases the access in the helpdesk. OLX has no call to end it on its
side, so remove the application in the settings of the OLX account as well.

### Chats on OLX

Sections 6, 7 and 10 hold for OLX too, and this is special there:

- **One chat is one buyer and one advert.** A buyer who asks about two adverts is one
  contact with two conversations. Each names its advert, and a reply goes to the chat of
  its conversation.
- **A chat stays unread in the OLX app** until somebody opens it there. The helpdesk
  does not mark it.
- **When the account is connected**, every unread chat is looked into once, to tell old
  messages from new ones. That goes as fast as OLX answers, for up to half a minute at
  a time. With many hundreds of them it takes some minutes until the last one had its
  turn.
- **Your own purchases do not come in.** A chat your account began about an advert of
  somebody else is left out: answer it in the OLX app. The helpdesk tells it by two
  things together: the first message is yours, and OLX does not show the advert to you
  as your own. So a chat with a buyer is left out as well when OLX has kept only the
  later part of it, that part begins with your message, and the advert is deleted.
- **What the row of section 7 calls a conversation that cannot be read** is on OLX also a
  chat of which OLX counts more messages than it shows. What it shows is here, and the
  rest comes in once OLX shows it; until then the AI agent does not answer in that chat.
  Where OLX says for about an hour that it has no more, the message was probably deleted
  there: the row then goes by itself.
- **OLX says nothing of a message that was deleted there.** It stays here.

## 13. Testing without a marketplace

The end-to-end tests (`e2e/tests/marketplace-connection.spec.mjs`,
`e2e/tests/marketplace-inbound.spec.mjs`, `e2e/tests/marketplace-replies.spec.mjs`,
`e2e/tests/prom-bigl-chat.spec.mjs`, `e2e/tests/olx-connection.spec.mjs`,
`e2e/tests/olx-chat.spec.mjs`, `e2e/tests/rozetka-chat.spec.mjs`,
`e2e/tests/epicentr-order-comments.spec.mjs`, `e2e/tests/monomarket-support.spec.mjs`
and `e2e/tests/rozetka-questions-and-reviews.spec.mjs`, one test per
scenario of the behavior contracts) run on a stack without a store
(`e2e/marketplaces`), against a stand-in for the marketplaces
(`e2e/stand-in-marketplaces`) that answers and refuses as the platforms'
documentation says. There a shop is read every few seconds, what is tried again
after minutes elsewhere is tried again after two seconds, and after OLX shut the
address out it is left alone for forty seconds, not for half an hour. No live shop, key
or application is used, and the browser never opens OLX. They need Docker, and an
image of the helpdesk:

```sh
scripts/assemble.sh build/chatwoot
docker build -f build/chatwoot/docker/Dockerfile -t inclamo-helpdesk:marketplaces build/chatwoot
export HELPDESK_IMAGE=inclamo-helpdesk:marketplaces
sh e2e/marketplaces/prepare.sh
sh e2e/marketplaces/run.sh
```

## 14. Rozetka

A shop on Rozetka is connected like one on Prom.ua (section 5), and sections 6 to 10
hold for it, but for what is said here. The inbox is called "Rozetka · *shop's name*".

### Offer it

Add `rozetka` to `INCLAMO_MARKETPLACES`. No application is needed.

**Offer it only after you have tried it with a shop.** The channel is built after the
pages of [Rozetka's seller API](https://api-seller.rozetka.com.ua/apidoc) and tested
against a stand-in, not against a live shop, and those pages leave much open: the time
zone of its times, whether messages have numbers, what exactly its check blocks. Connect
one shop as section 1 says, and let somebody write to it about an order, about a product
and to the shop. Look at these:

- the time of each message is the time it was written. Where it is hours off, the worker's
  log says so after a reply (`the time in rozetka's answer is … minutes from ours`);
- the chats are still unread in the Rozetka cabinet after their messages came in;
- a reply is in the chat once and in the helpdesk once, also some minutes later;
- a reply with a parcel number arrives, and one with an emoji or a dash.

### Make a key

In the seller's cabinet: **Налаштування → Безпека API → Генерувати API-токен**
(Settings, API security, Generate API token). The cabinet may name things differently by
the time you read this.

- **A key is made for one of the shop's roles**, and may do what that role may. It has to
  read messages with buyers and answer them: the owner, "Administrator", or the role for
  processing orders. There is no right to open for a key afterwards. When the form, or the
  row of a connected shop, says that the role may not read messages with buyers, make a key
  with another role and enter that one.
- **A key nobody uses for 24 hours is switched off by Rozetka.** So enter it the day you
  make it. While the shop is connected the helpdesk uses it every minute, also when
  nobody writes. While Rozetka does not give the chats, it makes one small call every six
  hours. A key can end all the same when the helpdesk itself, or its account, stands still
  for a day.
- When the key has ended, the row says "Rozetka no longer accepts the key". Make a new one,
  press **New key** and enter it: what buyers wrote meanwhile comes in. Rozetka tells no
  last day of a key, so the form asks for none and nobody is warned ahead.

Rozetka does not say whose key it is; only the chats tell. When a reading brings a chat that
another connection has, both keys are of one shop. The connection whose key was entered later
then stops, as "This shop is already connected on this installation", and files nothing more.
A shop without a chat is not recognised until its first one.

- **You connected one shop twice.** Disconnect the connection that stopped, and use the inbox
  of the other. To go on in the stopped one instead, disconnect both and connect that one
  again: it begins with what is written from then on.
- **You entered the key of another shop by mistake.** Press **New key** in the row that
  stopped and enter the shop's own key. The other shop is not touched. Reading goes on where
  it stood before the mistake, so what buyers wrote meanwhile comes in. A chat of the other
  shop that had come into this inbox before the stop stays there: resolve it, and answer in the
  other shop's inbox, where it comes in as well. The other shop's public questions and reviews
  (section 17) go from this shop's, but for one that was answered from here, has an erased
  text or had come in before the last key was entered, as when the wrong one was entered
  twice. This shop's own stay, with their answers and with what was erased in them.
- **Two shops got each other's keys.** Enter the right key at both. If one of them stops all
  the same, it got its key while the other still had one of its shop: enter it there once more.

A key of a shop that is not connected here is not noticed: its chats come into this inbox.
After you have entered a new key, look at the names of the buyers who write.

### What comes in

- **Three kinds of chats**: about an order, about a product, and to the shop about neither.
  Each is a conversation of its own, and the chats of one buyer belong to one contact. The
  order's number, or the product with a link to its page, is named beside the conversation.
  Rozetka gives no address of an order. It sends the buyer's phone along with an order: the
  helpdesk does not ask for it, and the contact has none.
- **Reviews and public questions** are no chats. They have a page of their own where the
  installation reads them (section 17). Requests to return an order do not come in.
- **A conversation begins when the buyer writes.** Every order has a chat from its first
  minute, and Rozetka writes in it by itself. So a chat in which only the shop or Rozetka
  has written is not in the inbox. When the buyer answers in it, the conversation begins
  with what was written before, at its own time. If somebody of the shop has written there
  since the shop was connected, the conversation is the team's from the start: an AI agent
  of the inbox leaves it alone.
- **The chat stays unread in the Rozetka cabinet**, whoever reads it here. Rozetka marks a
  chat as read when it is opened there.
- Files a buyer sends come in as on Prom.ua.

### Answer

Rozetka's rules forbid advertising and contacts in a chat, and its check blocks some signs.
The helpdesk looks at each reply before it leaves:

- **Links, email addresses and phone numbers** are not allowed, nor are the signs `=`, `+`,
  `<` and `>`, an arrow such as `->` among them. A reply of the team that has one stays here,
  and names the fragment. Numbers of orders and parcels are not taken for phone numbers.
- **An AI agent's text** loses links and contacts, and has words or a dash in place of the
  signs: "+" becomes "плюс", "<" becomes "менше", ">" becomes "більше".
- **Signatures and saved replies** often hold a phone number or the address of a site. In a
  Rozetka inbox they keep every reply back, so give people who answer there a signature
  without them.
- **The greeting, the out-of-office text and the text of an automation** leave without the
  forbidden parts, because nobody is there to write them anew. "Call us at …" would leave as
  "Call us at": write texts for this inbox that need no phone number and no address.
- **Files cannot be sent** from the helpdesk yet, because Rozetka does not describe how. A
  reply with a file stays here with its text. Send the text alone, or answer on Rozetka.
- A text longer than 4,000 characters leaves as several messages.

**Rozetka checks a reply after it took it.** Until its verdict is known the message reads as
sent. When the check lets it through, the message is marked delivered; when it blocks it, the
message is marked failed and says whether the automatic check or a moderator did so. The buyer
does not get a blocked reply, and Retry does not send it again: write it in other words. The
helpdesk looks for the verdict for a day, less and less often.

When a reply fails with "The role of the key may not send messages", the role may read and not
answer. Make a key with another role and enter it with **New key**.

## 15. Epicentr

Epicentr has no chat with the buyer. When a buyer needs something, an operator of
Epicentr's call centre writes to the shop in the comments of the order, and passes on to the
buyer what is needed of the answer. Those comments come into the helpdesk, and replies go
back into them. **The buyer does not see the replies**, and the page, the form and each
conversation say so. A shop is connected as on Prom.ua (section 5), and sections 6 to 10
hold, but for what is said here. The inbox is called "Epicentr · *shop's name*", or
"Епіцентр · *shop's name*" in an account whose language is Ukrainian.

### Offer it

Add `epicentr` to `INCLAMO_MARKETPLACES`. No application is needed.

Epicentr's documents name two addresses of the same API. The helpdesk uses
`https://mp-api.epicentrm.com.ua`. If that one does not take a good token, set the other in
the environment file and create the containers anew:

```
INCLAMO_MARKETPLACE_EPICENTR_URL=https://merchant-api.epicentrm.com.ua
```

It has to be an `https` address: with anything else nothing is asked of Epicentr. The shops'
tokens are sent there, so name only an address of Epicentr's.

**Offer it only after you have tried it with a shop.** The channel is built after
[Epicentr's documents](https://merchant-api.epicentrm.com.ua/swagger) and tested against a
stand-in, not against a live shop, and they leave much open. Connect one shop with an order
an operator will write about, and look at these:

- the operator's comments are here once, under his name and at the time they were written, and
  they are the same ones the cabinet shows;
- a reply is among the order's comments once and in the helpdesk once, also some minutes later;
- the name your reply stands under there, and the name of a comment a colleague writes in the
  cabinet. If they are the same, all who write for the shop are known at once; if not, see "Who
  writes here" below;
- whether an order you have not confirmed yet takes a comment.

### Make a token

In the seller's cabinet: **Налаштування → Налаштування компанії → API** (Settings, Company
settings, API). Switch tokens on in **Додаткові налаштування** (Additional settings) first.
Only the company's administrator can make one. The cabinet may name things differently by the
time you read this.

A token does not end by itself, so the form asks for no last day. A new token leaves the
earlier ones working: when you replace one, delete it in the cabinet. A second token of a
company that is connected already is refused. Where the company had no order yet, nothing told
whose token it was: then that connection stops when the first order gets a comment.

When you replace a token, take the new one from the same company. The form refuses one of
another company, but it cannot tell that of a company without a single order: comments on that
company's later orders would come in here in place of yours.

Epicentr says of no token what it may not do. When the form says that the token may not read,
look in the cabinet at what the company and the token may do.

### What comes in

- **One order is one conversation**, with the order's number beside it and in its first line.
  An order nobody has commented on makes none, also when the buyer left a note on it.
- **All conversations are with one contact**, "Epicentr operator". Many operators write to a shop:
  the name of each stands over his comment.
- **Nothing of the buyer is kept.** Epicentr sends his name, phone, email and address along
  with every order; the helpdesk leaves them out. What an operator writes in a comment comes in
  as he wrote it, so a buyer's phone may be in it. The buyer is no contact here, so when he
  asks for his data to be erased, a search for his name finds nothing: search for the number of
  each of his orders, and delete those conversations. The search looks at the last 90 days; an
  earlier conversation is in the list of the inbox, with the number in its first line.
- **Only orders of the last 60 days** are looked at. A comment on an order made earlier does not
  come in: look in the cabinet.
- **How long it takes.** Epicentr tells nobody of a new comment, only how many an order has. So
  every five minutes the helpdesk looks at the 100 newest orders and at one more hundred of the
  others, in turn. A comment on one of the newest is here within some six minutes. On an older
  order it takes up to five minutes for each hundred orders of the last 60 days beyond the first,
  and some five more: with 500 orders, up to 25 minutes. Right after a shop is connected the
  helpdesk goes through all these orders once and reads the comments of each that has any, up to
  48 orders a minute for all shops of the installation. When Epicentr does not answer for a
  hundred of them then, new comments wait too, up to an hour and a half for each such hundred, and
  may be late once more while it goes through the orders it finds afterwards; those on the missing
  orders come in once Epicentr answers for them.
- **A comment that is counted and not shown yet.** Epicentr gives the number of an order's
  comments and the comments themselves in two answers. When it counts more than it shows, the
  helpdesk reads the order once more with the next look, some five minutes later, and until then
  the shop's row may say that one conversation cannot be read (section 7). What is not shown then
  either comes in with the next comment on the order.
- **A comment that was deleted** at Epicentr stays here. Where one was deleted and another
  written within the same five minutes, the new one comes in with the next comment on the order.
- **An order that is gone** at Epicentr while the helpdesk still wanted to read its comments is
  tried three times. Meanwhile the shop's row says that one conversation cannot be read
  (section 7); then the conversation says that one message could not be read. The other orders
  are not affected.
- **Muting one conversation only resolves it**: the contact is all of Epicentr's operators, and
  blocking it would hide every other order. A block of the contact ends with the next comment
  of an operator.

### Who writes here

Epicentr does not say whether a comment is the operator's or somebody's of the shop. The
helpdesk takes everybody for the operator, but for two kinds of authors:

- the one **your replies from the helpdesk stand under** at Epicentr. It is known after the first
  reply. What is written in the cabinet under the same name then comes in as the shop's, marked
  "Written on Epicentr", and gives the conversation to the team when an AI agent had it;
- everybody an **administrator marks as the shop's**. "Who writes here", beside the
  conversation, names each who has written on the order and says whose he is. When it calls a
  colleague of yours the operator, press the button that says he is from your shop.

A mark holds for the whole shop and for comments that come in after it; those already here stay
as they are. The same place takes it back. Agents of the team see it and cannot change it. Until a
colleague is marked, an AI agent answers his comments like the operator's.

### Answer

- **A reply becomes a comment of the order**, as plain text. One longer than 2,000 characters
  leaves as several comments. Links and phone numbers are sent. Epicentr names no longest
  comment; that number is ours.
- **When the connection breaks before Epicentr answers**, the helpdesk looks for the reply among
  the comments (section 10), by its words and by the name your replies stand under. Before the
  first reply that name is not known. Then a comment with the same words, written within half a
  minute of the reply, is taken for it, also when the operator wrote it.
- **Files are not sent**: the comments of an order take only text. A reply with a file stays here
  with its text, and says so.
- **No automatic text goes out**: no greeting, no out-of-office text and no text at automatic
  resolution. They are written for buyers, and an employee of Epicentr reads here. They do not
  stand in the conversation either.
- When Epicentr refuses a reply, its own words are shown. An order you have not confirmed yet may
  be the cause: confirm it in the cabinet and press Retry.

## 16. monomarket

monomarket gives buyers no chat with a shop. A buyer writes to monomarket's support, and
the support opens a request ("звернення") to the shop in the seller's cabinet. These
requests come into the helpdesk and are answered there. **Who writes is an employee of
monomarket, not the buyer**, and the buyer does not see the replies. A shop is connected
as in section 5, and sections 6 to 10 hold, but for what is said here. The inbox is called
"monomarket · *shop's name*".

### Offer it

Add `monomarket` to `INCLAMO_MARKETPLACES`, and enter the address of its API:

```
INCLAMO_MARKETPLACES=prom,monomarket
INCLAMO_MARKETPLACE_MONOMARKET_URL=https://<address monomarket gave you>
```

monomarket's documents name no address, so there is no default: ask its support for the
one of the Seller API. Enter it with `https`, without the `/v1` that its paths begin with.
The keys of all shops are sent there, so enter none you did not get from monomarket.
Without a proper address monomarket is not offered, and the log says why.

**Offer it only after you have tried it with a shop.** The channel is built after
monomarket's description of its Seller API and tested against a stand-in, not against a
live shop. Connect one shop that has a request of the support open, and look at these:

- the messages come in the order they were written, with the names of their authors;
- a picture the support sent opens here;
- a reply is in the request once and in the helpdesk once, also some minutes later;
- a request the support closes says so here, and one you reopen in the cabinet goes on.

### Make a key and enter it

The seller makes the key in monomarket's cabinet, for 30, 90 or 180 days.

- **Its last day has to be entered**, because monomarket tells it to nobody but you: the
  cabinet shows it beside the key as "Активний до". The day is one of the next 180, by the
  calendar of Ukraine. From 14 days before it the page and every conversation of the shop
  say how many days are left (section 8).
- **A shop has two keys at most, and a new one stops the earlier one after seven days.** If
  another system of yours uses the earlier key, give it the new one within these days. Here,
  press **New key or date** and enter the new key with its own day.
- **The key can do more than the helpdesk does with it.** monomarket has no rights to choose
  for a key: the same one can approve returns and cancel orders. The helpdesk asks only
  for the requests of the support and answers them. Keep the key as you keep a password.
- When monomarket no longer accepts the key, the row and every conversation of the shop say
  that messages do not come in and replies do not leave. What the support wrote meanwhile
  comes in after a new key is entered.
- **A shop connected twice with two keys is not noticed**, because monomarket does not say
  whose key it is. Its requests would then come into both inboxes: disconnect one of them.

### What comes in

- The shop is read every two minutes. A request in which somebody has written since the
  shop was connected becomes a conversation; older ones do as section 6 says of old dialogs.
  So **answer in the cabinet the requests that are open when you connect the shop**: each of
  them comes in here only when somebody writes in it again.
- The contact is called "monomarket support", the same one for all requests of the shop. The
  conversation begins with a line that says who writes, and each message has its author's name.
- The title of the request and the number of the order or product are named beside the
  conversation. Two requests about one order are two conversations.
- What a colleague answers in the cabinet comes in as the shop's, with his name and "Written
  on monomarket".
- A message whose time monomarket does not tell stands where monomarket has it, with the
  time it was read here. An AI agent stops for such an answer of a colleague too.
- monomarket need not say in its list what was written last in a request. Such requests are
  read in turn, some thirty in one reading, the one read longest ago first: with more of them
  open, or when monomarket answers slowly, a message comes later. Requests that do say it, and
  have something new, are read before them.
- **Muting one conversation only resolves it**: the contact is the whole support, and
  blocking it would hide every other request. A block of the contact ends with the next
  message of the support.
- **When the support closes a request**, the conversation says so and stays as it is: resolve
  it yourself. A request that was opened and closed between two readings comes in within
  some ten minutes, also after the helpdesk was stopped for longer.

### Answer

- A text longer than 1,000 characters leaves as several messages.
- Files are PNG, JPG, WEBP or PDF, up to ten in one reply and up to 5 MB each. They go in one
  message with the text, the first one of a longer text, and monomarket takes none without a
  text. When it refuses a file, nothing of the reply has left.
- **A closed request takes no reply.** It can be reopened only in the monomarket cabinet, within
  14 days and with a message. After that messages and replies pass again in the same
  conversation, and a reply that failed can be sent with Retry.
- When many replies leave at once, some wait up to a few minutes: monomarket takes thirty in
  a minute from a shop. They leave by themselves and in their order.
- No text that nobody types is sent: no greeting, no out-of-office text, none for
  conversations resolved by themselves.

| The reason | What to do |
| --- | --- |
| This request is closed. It can be reopened only in the monomarket cabinet, within 14 days. | Reopen it there if it is not settled, then press Retry. |
| monomarket needs a text beside a file. Nothing was sent. | Add a few words to the file, in a new reply. |

### What is not covered

- **A new request to the support** cannot be opened here, and neither can a closed one be
  reopened: both are done in the cabinet.
- **Orders, returns and cancellations** of monomarket stay in its cabinet.
- **When a buyer asks you to erase his data**, look here too. The support may write his name or
  phone in a request, and the contact is the support, so nothing leads from the buyer to that
  conversation. Search the conversations for the number of his order and for his phone, and
  delete those you find.

## 17. Public questions and reviews on Rozetka

Under a product on Rozetka buyers ask questions and write reviews, and they review the
shop itself. Everybody reads them, and the shop's answers too. The helpdesk can show all
three on the page **Questions and reviews**, where the team answers them. They are not
messages: none of them makes a conversation, a contact, a notification, a timer or an
event for an automation, and an AI agent is told nothing of them.

### Switch it on

`INCLAMO_MARKETPLACE_PUBLIC` in the instance's environment file names the platforms whose
public texts are read. This version knows `rozetka` there:

```
INCLAMO_MARKETPLACE_PUBLIC=rozetka
```

It is empty by default, and then nothing of this is read, shown or answered. It is for the
whole installation and does not depend on `INCLAMO_MARKETPLACES`: shops that are connected
already get their questions and reviews within a quarter of an hour after the setting
appears. Create the containers anew after changing it, the page's and the worker's. When you
empty it again, the page goes and nothing more is read; what was read stays in the database,
and comes back with the setting. The chats go on as before either way.

**Switch it on only after you have tried it with a shop whose owner agrees.** It is built
after the pages of Rozetka's seller API and tested against a stand-in. An answer stays
public for good, so agree on its words with the shop first. Let somebody write a question
and a review as a buyer, and look at these:

- which of the shop's roles may read and answer each of the three kinds;
- a question the helpdesk has shown is still new in the Rozetka cabinet;
- how long Rozetka's check takes, and what a blocked answer looks like in the cabinet and
  here;
- a long answer arrives whole, and one with the shop's name in it is let through or not.

Each shop then costs a few requests more: [scaling.md](scaling.md) has the numbers.

### What comes in

- **The last 30 days** come in when a shop is connected. Of a shop that was connected before
  the setting appeared it is what was written from 30 days before its connection on, and no
  more than the last 90 days. After that the lists are read every 15 minutes, so a new
  question is here within a quarter of an hour. An entry older than 90 days stays as it was
  when it was last read.
- **Each question or review is one entry** with everything written under it: what buyers
  answered each other, and what the shop answered in the Rozetka cabinet. The page shows the
  product with a link, the buyer's name and the time; of a review also the mark, the
  advantages and shortcomings, and how many pictures it has. The pictures are only on
  Rozetka.
- **An entry waits for an answer** while a buyer has the last word in it and everybody can
  read that word. The page opens with those that wait, the longest waiting first. An answer
  given in the cabinet ends the waiting too.
- **Who sees it**: the members of the shop's inbox its entries, and administrators all.
- **The key needs a role that works with products and reviews.** A role that only answers
  buyers in chats may lack it. Then the chats go on, and the page names the shop and says
  which key to make. Enter it with **New key** (section 14).
- **When some do not come in**, the page says so above the list, names the shop, and says which of
  them are missing when it is not all: Rozetka has not given all of them since a time, the shop's
  key is no longer accepted, or the shop is connected already (section 14). The first passes by
  itself: they are asked for again every 15 minutes, and what buyers wrote meanwhile comes in
  afterwards. "Some … may not have come in" means that something failed in the helpdesk: if it
  stays, ask the operator to look into the worker's log. The shop's row in **Settings,
  Marketplaces** tells only of the chats, so of these it has only why a shop was stopped.

### Answer in public

Before an answer leaves, the page says under what everybody will see it, and asks once more:
it cannot be changed or removed from the helpdesk.

- **What may not be in it.** Rozetka does not allow advertising, contacts, links, people's
  names or the shop's name. The helpdesk refuses an answer with a web address, an email
  address, a phone number, the number of an order or a variable, and says which it found. It
  does not look for the rest. The number of a standard, a product's code after the word "Код"
  and a short number after "№" may stand in it. An answer has 2,000 characters at most, a
  limit of ours: Rozetka names none.
- **If anything has changed there meanwhile**, the answer waits: somebody has written, here or
  in the cabinet, the question has other words, or an earlier answer has been let through after
  all. The page shows it as it is now, and you press the button again if your answer is still
  needed.
- **You may look at another entry while an answer is being published.** It goes on. When you
  come back, the answer stands there and the field is empty, or your text is still in it with
  the reason.
- **Rozetka checks an answer first.** It reads "In review" until then, and after that
  "Published" or "Blocked by Rozetka". The helpdesk looks after one minute, then less and
  less often for three days, and with every reading of the list.
- **After a blocked answer** the entry waits again. Under a question or a review of a product
  write another. A review of the shop takes one answer only: change it in the Rozetka cabinet.
- **When Rozetka does not say whether it took an answer**, the page says so and takes no other
  for this entry. The helpdesk looks for the answer in Rozetka's list. If it is not there after
  a little more than an hour, it reads "Did not arrive", and you can answer again.
- **What cannot be answered** says why: a review of the shop without a text, one that has its
  answer, and a text Rozetka has not published.

### What is kept, and how to erase it

Of each entry the helpdesk keeps the product's name and address, the name a buyer signed with,
the texts, the marks and the times, and which member of the team wrote an answer. Rozetka sends
the buyer's email or phone and the number of the order along with them: these are not kept, shown
or logged. Disconnecting the shop leaves the entries readable without a field for an answer;
deleting its inbox deletes them.

These authors are not contacts, so deleting a contact does not reach what they wrote here, and
neither does a store's request to erase a shopper. When somebody asks for it, ask for the name
they wrote under and the shop. In the rails container:

```sh
bundle exec rails inclamo:erasure:marketplace_author
bundle exec rails inclamo:erasure:marketplace_author CONNECTION=<number> NAME='<name>'
bundle exec rails inclamo:erasure:marketplace_author CONNECTION=<number> NAME='<name>' CONFIRM=yes
```

The first lists the shops with their numbers. The second lists what was written under that name
and changes nothing. The third erases the name and the texts in all of those entries. If several
people have that name, add `ENTRY=<number>` from the list to erase in one entry only. The shop's
answers in an entry are erased too, unless something of another buyer is left there. The
same holds for an answer from the cabinet that was given before and is read later. An empty
mark of each text stays, also when the shop gets another key, so that it does not come in
again. The texts are still on Rozetka until they are deleted there. After a restore from a
backup the command has to be run again.
