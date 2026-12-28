# WhatsApp

A store connects its own WhatsApp number to the helpdesk and answers its
customers there. The number works through Meta's WhatsApp Cloud API, in the
store's own business account and with the store's own Meta app. The behavior is
described in
[behavior/whatsapp-cloud-support/spec.md](behavior/whatsapp-cloud-support/spec.md).

## For administrators

### What you need

- A business portfolio at Meta ([business.facebook.com](https://business.facebook.com)),
  and an account that is its administrator.
- A phone number that can receive an SMS or a call and is not used in the
  WhatsApp Business app. A number cannot be on a phone and here at once: what is
  written on the phone would not appear in the helpdesk.
- A payment method. Meta bills your business directly for WhatsApp messages;
  add the method in WhatsApp Manager. What is charged is on
  [Meta's pricing page](https://developers.facebook.com/documentation/business-messaging/whatsapp/pricing).

### Preparing the number at Meta

1. **The app.** At [developers.facebook.com](https://developers.facebook.com)
   create an app with the use case that connects with customers through WhatsApp,
   and choose your business portfolio.
2. **The number.** In the app, under API Setup of the WhatsApp use case, add the
   number and confirm it with the code Meta sends. Copy the **Phone Number ID**
   and the **WhatsApp Business Account ID** shown there.
3. **The token.** In Meta Business Settings, under Users → System users, create
   an admin system user, give it full control of the app and of the WhatsApp
   account, and generate a token for the app. Choose that it never expires, and
   the permissions `whatsapp_business_management` and
   `whatsapp_business_messaging`. The token API Setup offers ends within a day.
4. **The App secret.** In the same app, open App settings → Basic and copy the
   **App secret**. It must be the app the token was made for: Meta signs every
   message with it, and the helpdesk takes no message without that signature.
5. **The webhook field.** In the app's WhatsApp configuration, under webhook
   fields, turn on `messages`. When Meta asks there for a Callback URL and a
   Verify token first, connect the number and take both from its Configuration
   tab.
6. **Live.** Publish the app. Meta does not send every message of an app that is
   still in development.

### Connecting it

**Settings → Inboxes → Add Inbox → WhatsApp**, then the setup by hand. It repeats
the steps above, takes the number, the two IDs, the token and the App secret, and
checks them at Meta before anything is saved. After that the helpdesk tells Meta
where to send this number's messages; you need not enter the address yourself.

Then write to the number from another phone. The message should appear in the new
inbox within seconds. If it does not, see [below](#messages-do-not-arrive).

### The token and the App secret later

They are on the **Configuration** tab of the inbox. What is saved is never shown
again, to nobody: an empty field with **Saved** beside it is in order.

To replace the token, enter the new one together with the App secret of its app.
The helpdesk checks the two at Meta first; when Meta refuses them, the earlier
access stays and the number goes on working.

### 24 hours

WhatsApp allows an ordinary answer only within 24 hours of the customer's last
message. After that the editor is closed, for the team and for the AI agent
alike, and only an approved template can be sent: press the WhatsApp button under
the message field, choose a template and fill in its values. Once the customer
answers, you can write freely again.

### Templates

**Settings → Templates.** **Create template** takes a name, a language, a category
and the text. Write `{{1}}`, `{{2}}` and so on where a name, a number or a date
will stand, and give an example for each, never the data of a real customer.

Meta checks every template. Until it is approved it cannot be sent; **Refresh
templates** reads the present state. A rejected one says why. Only text templates
are created here; those with a picture or buttons are made in WhatsApp Manager
and appear after a refresh.

Deleting a template deletes it at Meta too, in that one language. Meta keeps the
name of an approved template blocked for 30 days.

### The AI agent

Your team answers WhatsApp. In an account the operator has opened for it
([below](#the-ai-agent-in-whatsapp)) an administrator can give a number to the AI
agent; elsewhere **Settings → AI agent** does not list the numbers.

The AI agent answers in WhatsApp only when an administrator chooses the number's
inbox. Open **Settings → AI agent**, tick the inbox under **Inboxes the agent
answers in** and press **Save**. If the agent is not connected yet, paste its
**Connection code** on the same page and press **Connect** instead.

- **It answers first.** This holds for conversations that begin after you chose
  the inbox; those already open stay with your team. The conversations it handles
  are under **Pending** in the conversation list.
- **Taking over.** Reply to the customer, assign the conversation to a person, or
  press **Take over** above the message field. The conversation moves to **Open**
  and the agent stops. A private note does not stop it.
- **After 24 hours it cannot answer either.** What it writes later than 24 hours
  after the customer's last message is not sent. The message is marked as failed
  and your team gets the conversation, under **Open**. The agent does not send
  templates; your team can.
- **Say that it is automated.** Tell your customers that an automated assistant
  answers them. If your agent does not say so in its first message, say it
  yourself: turn on **Enable channel greeting** on the **Settings** tab of the
  inbox and write it there.
- **What Meta charges.** An ordinary answer that is not a template is a "service
  message" to Meta, whether a person or the AI agent wrote it. On 24 December 2026
  [Meta's pricing page](https://developers.facebook.com/documentation/business-messaging/whatsapp/pricing)
  said: service messages are charged since 1 October 2026, for each message
  delivered. Every number has 1,000 of them free each month, and Meta charges from
  the 1,001st. The price depends on the country code of the customer's number.
  Without a payment method Meta does not deliver them once the free ones are used.
  The page also names the exceptions and has the prices.

### What the settings say

| Where | What it says | What to do |
| --- | --- | --- |
| Any tab | Incoming messages are refused until the App secret is entered | Enter it on the Configuration tab. Numbers connected before the helpdesk asked for it need this once |
| Any tab | WhatsApp no longer accepts the access | Enter a new token and the App secret |
| Configuration | The address for incoming messages could not be set at Meta | **Try again** |
| Account Health | This number can send messages, but with limits | Read the reason below it: often a review or a missing payment method |
| Account Health | This number cannot send messages | Do what stands under **What to do**. The link opens the account in WhatsApp Manager |
| Account Health | This number is used in the WhatsApp Business app | What is written on the phone does not appear here. Use another number |

The words of the reasons are Meta's. When Meta does not say whether the number
can send, the tab claims nothing.

### A message was not delivered

It is marked as failed; the reason is under the warning sign beside it. "No answer
from WhatsApp" means that nobody knows whether it arrived: ask the customer before
you send it again. The helpdesk does not repeat it by itself. When a message of
the AI agent fails, the conversation is given to the team.

### Messages do not arrive

1. Look at the Configuration tab: is the App secret **Saved**, and is there a
   notice?
2. In the Meta app, check that `messages` is on and the app is published.
3. If they are, enter the Callback URL and the Verify token of the Configuration
   tab in the app's WhatsApp configuration by hand.

Meta repeats what the helpdesk refused for some days, so messages of a number
whose App secret was missing may still come once it is entered.

## For operators

Numbers connected by hand need no setting of the installation.

### Meta's own window

Meta's window (Embedded Signup), where a store connects a number without copying
anything, needs a Meta app of the installation that Meta has approved for it. It
is offered only in the accounts named in `INCLAMO_WHATSAPP_EMBEDDED_SIGNUP_ACCOUNTS`
(see [install.md](install.md)): account ids separated by commas, or `*` for all.
Empty, the default, offers it to nobody. The app's id, its secret and the
configuration id are entered in the super admin's settings, under WhatsApp. After
changing the variable, create the containers anew; `restart` would keep the old
value:

```sh
sudo docker compose -p inclamo-helpdesk --env-file /etc/inclamo-helpdesk/helpdesk.env \
  -f deploy/docker-compose.yaml up -d
```

A number connected in that window keeps working when its account is taken out of
the variable. When its access ends, the administrator enters a token and an App
secret of the store's own app on the Configuration tab.

### Campaigns

A campaign over WhatsApp sends one template to every contact with a label. Such
campaigns are closed: **Campaigns** shows live chat and SMS only, and the server
refuses one over WhatsApp. Open them for the accounts named in
`INCLAMO_WHATSAPP_CAMPAIGN_ACCOUNTS`, in the same way as above: ids separated by
commas, or `*` for all. Meta wants the consent of everybody a store writes to
first; the helpdesk does not check it.

When an account is taken out, a campaign that is being sent is finished, and a
planned one is not sent. If the account is named again within three days after
the planned time, it is sent then: delete the ones that are no longer wanted
through the API first.

### The AI agent in WhatsApp

`INCLAMO_WHATSAPP_AI_ACCOUNTS`, written in the same way, names the accounts whose
administrators may give a WhatsApp number to a connected AI agent, whichever way
the number is connected. It is empty by default: people answer, **Settings → AI
agent** does not list the numbers, and the server refuses one. A number the agent
already answers when its account is taken out stays with the agent until an
administrator takes it back on that page.

### Upgrading: every message needs a signature

Before this version a number connected by hand took messages without a signature
when it had no App secret. Now each of them is refused with HTTP 401 until the
App secret is entered on the inbox's Configuration tab; the settings of the
number say so. Numbers whose token belongs to the installation's own Meta app
(`WHATSAPP_APP_SECRET`, `FB_APP_SECRET`) need nothing.

Tell the stores before you upgrade, and enter the secrets soon after: Meta repeats
refused events for a limited time only.

A client of the API no longer gets the token (`api_key` and the other secrets of
`provider_config`) with an inbox, only whether one is saved.

### Encryption

The token, the App secret and the two-step PIN are stored encrypted when the
installation has its three `ACTIVE_RECORD_ENCRYPTION_...` keys, as every instance
`deploy/install.sh` sets up does. The upgrade encrypts those saved before. Without
the keys they stay plain text. Keep the keys: a value that cannot be decrypted
counts as not set, and the store has to enter it again.

### Going back

The rollback of `deploy/upgrade.sh` returns to the database of the moment before
the upgrade; nothing has to be done for WhatsApp.

To run an older version on the present database, undo the encryption first, while
this version and the same keys are still in place:

```sh
bundle exec rails db:migrate:down VERSION=20261224200000
```

The older version cannot read encrypted values and would send them to Meta as the
token.

### In the log

A campaign leaves out a recipient whose template message lacks a value or whose
template is not approved; only the log names them. A file of a customer that could
not be loaded is not asked for again; the conversation asks the customer to send
it once more.

### Not verified with Meta

The tests run against a stand-in, not against Meta. Check these with your own app
and number before you rely on them:

- how Meta answers when the App secret does not fit the token. The helpdesk reads
  error 100 as "wrong secret" and everything else as "could not be checked";
- how Meta says that a number is used in the WhatsApp Business app, and whether a
  number may send (`is_on_biz_app`, `health_status`);
- the form of an order from the catalogue, and of messages of a type that is not
  supported;
- the reason codes of rejected templates.

## Testing without Meta

The end-to-end tests (`e2e/tests/whatsapp-cloud-support.spec.mjs`, one test per
scenario of the contract) run against `e2e/stand-in-meta/whatsapp.mjs`, which
knows numbers, business accounts, tokens and templates, asks the helpdesk's
webhook for its challenge, and can refuse a call or not answer it. The tests sign
the events themselves. The services of Chatwoot that have Meta's address fixed in
the code are pointed there only with `INCLAMO_E2E=1`, which must not be set
anywhere else. The numbers, tokens and customers are invented.
