# whatsapp-cloud-support

Behavior contract for this source revision.

A store connects its own WhatsApp number, of Meta's WhatsApp Cloud API, and answers its customers from the helpdesk. The guide is [whatsapp.md](../../whatsapp.md).

The number, the business account and the Meta app are the store's own. The access is what the helpdesk holds of them: the access token, the secret of the Meta app that issued the token (the App secret), and the number's two-step PIN if the helpdesk set one. An event is what Meta sends to the helpdesk about a number: messages of customers and what became of the store's own. Numbers of Meta's Cloud API are meant everywhere, unless another provider is named.

### Requirement: An administrator can connect a merchant Cloud API number

Manual Cloud API setup SHALL be available before and after managed signup approval. It SHALL use the merchant's own business account, number, token and webhook setup, report connection health and explain merchant billing. Secrets SHALL stay out of chat, error responses and logs. Coexistence SHALL be unavailable. The setup SHALL ask for the App secret beside the token and SHALL prove at Meta that the two belong together, when the details are checked and again when the number is saved; when Meta does not answer, nothing SHALL be saved. A secret that is missing or wrong SHALL be said at its field. A number without a secret of its own SHALL be saved only when Meta confirms that its token was issued by a Meta app of the installation.

#### Scenario: Healthy connection

- **WHEN** an administrator completes manual setup and a new buyer writes
- **THEN** the number shows its status and the message reaches the intended Inbox once

#### Scenario: Delivery failure

- **WHEN** the provider returns error 131031 during a controlled send
- **THEN** the failure is visible without exposing credentials or recording successful delivery

#### Scenario: Wrong App secret

- **WHEN** an administrator checks the details of a number without the App secret, or with the secret of another Meta app
- **THEN** the problem is said at the field of the secret, no number is connected, also not by a direct call, and the setup goes on once the right secret is entered

### Requirement: WhatsApp support respects the buyer window

Ordinary responses SHALL be available within the allowed 24-hour window. Outside it the only eligible outbound path SHALL use an approved template. Staff SHALL be able to manage templates and take over AI support. Human Agent SHALL NOT extend WhatsApp. Inbound messages without phone numbers SHALL be retained without speculative order matching. The window SHALL be counted from the customer's latest message in the conversation, and a message refused for it SHALL be shown as failed with the reason, without asking Meta.

#### Scenario: Two-day-old message

- **WHEN** an operator or AI tries to send plain text after two days
- **THEN** the send is blocked and staff can select an approved template while an unapproved one stays unavailable

#### Scenario: Identifier without a phone number

- **WHEN** a verified inbound message lacks a phone number
- **THEN** the buyer can be helped in Inbox without assigning another shopper's order or revealing their data

### Requirement: Only Meta can write as a customer

An event of a WhatsApp number SHALL be taken only with Meta's signature, made with the number's App secret or with that of a Meta app of the installation. An unsigned or wrongly signed event SHALL be refused with HTTP 401, and nothing of it SHALL be saved. This SHALL hold for numbers connected before the App secret was asked for: until it is entered, the settings of such a number SHALL say that messages are refused and lead to the field. An event about several numbers SHALL be taken only for the number it is signed for.

#### Scenario: Message without a valid signature

- **WHEN** events come unsigned, signed with a wrong secret or that of another number, or changed after they were signed
- **THEN** each is refused with 401, no conversation or message appears, and the customer's next signed message is taken

#### Scenario: Number connected before the App secret was asked for

- **WHEN** a customer writes to a number for which no App secret is known, and an administrator then enters it
- **THEN** the message is refused, every tab of the number's settings says why and leads to the Configuration tab, and later messages are taken

#### Scenario: Meta app of the installation

- **WHEN** an administrator leaves the App secret empty for a token issued by the Meta app this installation is set up with
- **THEN** the number is connected, its settings show no warning, and events signed by that app are taken

### Requirement: What is saved of the access is never shown

The token, the App secret and the PIN SHALL be written and never read back: no answer to the dashboard or the API SHALL hold them, for administrators either, only whether a token and a secret are saved. In the database they SHALL be encrypted when the installation has its encryption keys. Meta's words SHALL be shown, stored and logged without anything that is or looks like a token or a secret. Saving a configuration without them SHALL keep what is saved. A new token SHALL be saved only when Meta confirms it for the number, together with an App secret that fits it; a refused one SHALL leave the saved access working. Only a number for which no App secret is known yet MAY get a new token without one. After a new access is saved the helpdesk SHALL give Meta the address for incoming messages again, and SHALL say so, with a way to try again, when Meta does not take it.

#### Scenario: Settings of a connected number

- **WHEN** an administrator opens the Configuration tab of a connected number, and a client of the API saves the configuration it was given
- **THEN** both fields are empty and marked as saved, no answer to an administrator or an agent holds the token or the App secret, and the number goes on receiving and sending

#### Scenario: New access is entered

- **WHEN** an administrator enters a token Meta does not know, then a token of another Meta app alone, then that token with the secret of its app
- **THEN** the first two are refused at their fields and the saved access goes on, the last is saved, a failure to set the address at Meta is said and can be tried again, and from then on only the new app's signature is taken and only the new token is used

### Requirement: A number of the WhatsApp Business app is not shared

A number that is used in the WhatsApp Business app and through the Cloud API at once SHALL NOT be connected, by the setup or by a direct call, and the refusal SHALL say to use another number. When a connected number is taken into that app later, it SHALL stay connected and its health SHALL say that messages written on the phone do not appear here. The helpdesk SHALL NOT ask Meta for those messages and SHALL ignore them when they come.

#### Scenario: Number used on a phone

- **WHEN** Meta says that the number being connected is used in the WhatsApp Business app
- **THEN** the setup says to use another number, nothing is connected, and nothing is changed at Meta

#### Scenario: Number moved to the phone later

- **WHEN** a connected number is taken into the WhatsApp Business app and the store writes to a customer on the phone
- **THEN** the message written on the phone is not taken in, the customer's next message is, and the health of the number names the limitation

### Requirement: Meta's own window is offered only where the operator says

Connecting a number in Meta's own window (Embedded Signup) SHALL be offered only in the accounts the operator names, none by default, and only to administrators; the server SHALL refuse it for everybody else. The setup by hand SHALL be available in every account, named or not, and SHALL need no Meta app of the installation.

#### Scenario: Account that is not named

- **WHEN** an administrator of an account the operator did not name chooses WhatsApp
- **THEN** the setup by hand opens, the page holds no Meta app of the installation, and a direct call for Meta's window is refused without asking Meta

#### Scenario: Account the operator named

- **WHEN** an administrator of a named account chooses WhatsApp
- **THEN** Meta's window is offered with the setup by hand beside it, and an agent is refused both

### Requirement: Campaigns over WhatsApp are closed unless the operator opens them

A campaign over WhatsApp sends one template to every contact with a label. It SHALL be available only in the accounts the operator names, none by default. In every other account the dashboard SHALL show no way to one, the address of its pages SHALL lead to the live chat campaigns, and the server SHALL refuse to make or change one, also by a direct call. A campaign made while the account was named SHALL NOT be sent when its time comes in an account that no longer is; it SHALL stay visible to the API and deletable, and one that is already being sent SHALL be finished. Live chat and SMS campaigns, templates and single template messages SHALL NOT depend on it.

#### Scenario: Account without campaigns over WhatsApp

- **WHEN** an administrator of an account the operator did not name looks for WhatsApp campaigns, opens their address and calls the API
- **THEN** the menu holds the live chat and SMS campaigns only, the address leads to the live chat campaigns, and the call is refused with the reason

#### Scenario: Account with campaigns over WhatsApp

- **WHEN** an administrator of a named account looks for WhatsApp campaigns
- **THEN** the menu leads to them, their page opens, and one can be planned and deleted

### Requirement: What a customer sends is not lost

Every message of an event SHALL be saved once, in Meta's order and with the customer who sent it, however many messages, customers or repeats the event holds. A file that cannot be loaded SHALL leave its message, with the caption and a sentence that asks the customer to send the file again. A message the helpdesk cannot show SHALL be saved as a sentence that says so; an order from the store's WhatsApp catalogue SHALL be written out with its products, quantities and note.

#### Scenario: Several messages in one event

- **WHEN** Meta sends one event with several messages of two customers, twice
- **THEN** each customer has one conversation with their own messages, in order and once

#### Scenario: Photo that cannot be loaded

- **WHEN** a customer sends two photos and Meta gives the file of the first only
- **THEN** the first is shown, and the second leaves its caption and a sentence that asks to send it again

#### Scenario: Message the helpdesk cannot show

- **WHEN** a customer sends an order from the catalogue and a message of an unknown type
- **THEN** the order is written out, and the other says that it cannot be shown here

### Requirement: A message that did not arrive says so

A message Meta refuses SHALL be shown as failed with Meta's reason. When no answer comes, the message SHALL be shown as failed with the advice to check whether it arrived, and SHALL NOT be sent again by itself. A failure Meta reports later SHALL fail the message, and a late report that it was sent SHALL NOT take that back.

#### Scenario: No answer from WhatsApp

- **WHEN** the connection to Meta breaks after a message was sent, and something else than Meta answers the next one
- **THEN** both are shown as failed with what is known, and neither is sent again by itself

#### Scenario: Failure reported later

- **WHEN** Meta takes a message, then reports that it could not be delivered, and then that it was sent
- **THEN** the message stays failed with Meta's reason

### Requirement: Templates are managed here

An administrator SHALL be able to create a text template, to delete one and to read the list at Meta again; everybody else SHALL be refused. What Meta is known to refuse SHALL be said at its field before Meta is asked, and a refusal of Meta's in its own words. A new template SHALL wait for Meta's approval; a rejected one SHALL say why. Deleting SHALL ask first, say that Meta blocks the name of an approved template for 30 days, and delete one language only. A list Meta does not give in full SHALL leave the earlier one. A template message SHALL be sent only when the template is approved in the number's list and every value it needs is given; otherwise the message SHALL be shown as failed with what is missing, without asking Meta. This SHALL hold for every sender: a person, the API, an automation or the satisfaction survey; a campaign SHALL leave out the recipient.

#### Scenario: New template

- **WHEN** an administrator creates a template with two variables and Meta approves it later
- **THEN** a mistake in the text is said at once, the template is shown as pending and cannot be sent, after a refresh it is approved and an agent sends it, and an agent can create none

#### Scenario: Rejected template

- **WHEN** Meta rejects a template and an administrator deletes it
- **THEN** the page says why it was rejected, asks before deleting, and the template is gone here and at Meta while the others stay

#### Scenario: Meta does not give the list

- **WHEN** an administrator refreshes the templates and Meta does not answer
- **THEN** the page says so and the list stays as it was

#### Scenario: Value that was left out

- **WHEN** a client of the API sends an approved template without one of its values
- **THEN** the message is shown as failed, the reason names the value, and Meta is not asked

### Requirement: The settings say whether a number can send

The Account Health tab of a number SHALL say whether it can send messages, as Meta says it of the number, its business account, the business and the app, with Meta's reason, its code and what to do, and SHALL lead to WhatsApp Manager when it cannot. When Meta does not say, nothing SHALL be claimed and the rest of the tab SHALL stay.

#### Scenario: Restricted business account

- **WHEN** Meta says that the number's business account cannot send because its payment method failed
- **THEN** the tab says that the number cannot send, names the account, the reason, the code and the remedy, and links to the account in WhatsApp Manager

### Requirement: An administrator can give a number to the AI agent

In an account the operator names in `INCLAMO_WHATSAPP_AI_ACCOUNTS` an administrator MAY give the inbox of a WhatsApp number to the AI agent in Settings > AI agent; by default no account is named, people answer, that page SHALL NOT list the numbers, and the server SHALL refuse one. A number the agent already answers SHALL stay listed there until an administrator takes it back. Without the administrator's choice the agent SHALL NOT answer there. The agent SHALL answer there before the team and, like the team, only within 24 hours of the customer's latest message. It SHALL be told that the channel of such a conversation is WhatsApp.

#### Scenario: Customer answered by the AI agent

- **WHEN** an administrator gives a number's inbox to the AI agent in Settings > AI agent and a customer then writes to the number
- **THEN** the agent is told that the channel is WhatsApp, its answer reaches the customer once, and the conversation is Pending with the agent

#### Scenario: Number of an account where people answer

- **WHEN** an administrator of an account the operator has not named opens Settings > AI agent, or sends the number's inbox to the server with a connection code
- **THEN** the page lists the other inboxes and not the number, and the server refuses it and connects nothing

### Requirement: The team learns when the AI agent did not get through

When WhatsApp does not deliver a message of the AI agent, for whatever reason, its conversation SHALL be handed to the team once: opened, with the agent told and the message shown as failed. Other conversations of the agent SHALL stay with it.

#### Scenario: Refused message of the AI agent

- **WHEN** Meta refuses the AI agent's answer to one customer after it took the answer to another
- **THEN** the first conversation is Open with the failed message and its reason, the agent is told once and stops, and the second stays with the agent
