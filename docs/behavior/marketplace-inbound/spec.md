# marketplace-inbound

Behavior contract for this source revision.

The helpdesk brings the messages of a connected marketplace shop into its inbox
by reading the platform, so that the team and the AI agent see each of them once,
from the right author and in the right order. How often that is, and what to do
when something is wrong: [marketplaces.md](../../marketplaces.md).

### Requirement: Every message is filed once, in order

The helpdesk SHALL read each connected shop by itself and SHALL file every message of its dialogs once, in the platform's order, with the platform's time. One dialog SHALL be one conversation. When the buyer writes in a dialog resolved in the helpdesk, the same conversation SHALL be taken up again, as in any other inbox. A message written before a reply from the helpdesk SHALL come in also when it is read after that reply, and one the platform shows later than the message after it SHALL come in too. A page the team has open SHALL show the messages in that order without being loaded again. The team, the merchant's rules and the AI agent SHALL be told of every new message, also when the helpdesk was stopped while it filed them. Lines of the platform's system alone SHALL open no conversation.

#### Scenario: A buyer writes

- **WHEN** a buyer writes to the shop on Prom
- **THEN** within a minute the shop's inbox has a conversation with the buyer's name, the text with its line breaks and the time the buyer wrote

#### Scenario: Several messages between two readings

- **WHEN** a buyer writes three messages and another buyer writes one before the helpdesk reads again
- **THEN** each conversation holds its own messages, once each, in the order they were written

#### Scenario: The platform shows a message again

- **WHEN** the next readings return messages that are already filed
- **THEN** the conversation does not change

#### Scenario: A buyer writes after the conversation was resolved

- **WHEN** a teammate resolves a conversation of an inbox the team answers, and the buyer writes again
- **THEN** the same conversation is open again, and there is no second one

### Requirement: Dialogs from before the connection stay quiet

Messages written before the shop was connected SHALL open no conversation and SHALL start no greeting, out-of-office text, notification or turn of the AI agent. When a buyer writes in such a dialog later, its conversation SHALL begin with the dialog's recent messages, shown as past ones, and a reply among them SHALL NOT count as the first reply to the new message.

#### Scenario: A shop with old dialogs is connected

- **WHEN** a shop with dialogs from earlier days is connected and read
- **THEN** its inbox is empty

#### Scenario: A buyer writes again in an old dialog

- **WHEN** a buyer writes a new message in a dialog that has earlier messages of both sides
- **THEN** the conversation shows the earlier messages with their own times before the new one, and the AI agent, where it answers this inbox, gets one turn, for the new message

### Requirement: The author of a message is kept

The helpdesk SHALL show only the buyer's messages as incoming. In a dialog whose other side is the platform's operator or support, that side's messages SHALL be the incoming ones. A message of the shop written outside the helpdesk SHALL be shown as the shop's reply and SHALL give a Pending conversation to the team. In reports, that reply SHALL count from the buyer's message to the time it was written, never below zero, and a conversation with such a reply SHALL NOT count as resolved by the AI agent. An automatic message the platform names as such SHALL be shown without that effect. A message of a kind the helpdesk does not know SHALL be shown as a readable line and never as the buyer's words.

#### Scenario: The shop answers in the platform's cabinet

- **WHEN** the shop answers a buyer in Prom's cabinet while the AI agent has the conversation
- **THEN** the answer is shown as the shop's, marked as written on Prom, and the conversation is with the team

#### Scenario: The shop answered before the helpdesk read

- **WHEN** a buyer writes for the first time to an inbox the AI agent answers, and the shop answers in Prom's cabinet 20 seconds later, before the helpdesk reads
- **THEN** the conversation holds both with their own times, it is with the team, the AI agent posts nothing, and the inbox's report shows a first response of 20 seconds

#### Scenario: A message of an unknown kind

- **WHEN** the platform returns a message of a kind the helpdesk does not know
- **THEN** the conversation shows a line that a message can be seen on Prom, and the AI agent gets no turn for it

### Requirement: Files and subjects come along

The helpdesk SHALL store a file of a message with the message, within the installation's limit. When it cannot, the message SHALL be filed with a line in the file's place. The order or product a dialog is about SHALL be shown beside the conversation, with a link to it where the platform has an address for it, and the store's orders SHALL NOT be.

#### Scenario: A buyer sends a picture

- **WHEN** a buyer sends a picture with a text before it
- **THEN** both are in the conversation, and the picture opens from the helpdesk

#### Scenario: A file cannot be fetched

- **WHEN** the platform names a file that cannot be downloaded
- **THEN** the message is filed with a line that names the file and where to see it, and later messages come in

#### Scenario: A dialog about an order

- **WHEN** a buyer writes from an order on Prom
- **THEN** the section beside the conversation names Prom and the order's number, links to it, and shows no orders of a connected store

### Requirement: A buyer is a contact of their own

The helpdesk SHALL know a buyer by the platform's number for them. The phone the platform gives SHALL be shown with the contact as the platform's, and SHALL NOT join the buyer with another contact or keep a message out.

#### Scenario: Another contact has the buyer's phone

- **WHEN** a buyer writes whose phone on Prom is the phone of another contact of the account
- **THEN** the message comes in from a contact with the buyer's name that shows this phone, and the other contact has no new conversation and is unchanged

### Requirement: One trouble does not stop the rest

A message that cannot be filed SHALL be tried again and, after three attempts, passed over with a line in the conversation and a note on the settings page. A dialog the platform does not give SHALL be asked for again until it comes, with the trouble named on the settings page, and none of its messages SHALL be passed over for that. A dialog the platform says it no longer has SHALL be given up after three attempts, with one such line in its conversation and the note on the settings page. Other messages, dialogs and shops SHALL go on. After an outage the helpdesk SHALL file what was written meanwhile, and the account's automatic resolving SHALL count from the time it came in. When the platform asks to slow down, the helpdesk SHALL send it no request of that shop's reading before the time it named.

#### Scenario: One message cannot be read

- **WHEN** the platform returns one message the helpdesk cannot make sense of, followed by others
- **THEN** the others are filed, the conversation says one message was passed over, and the settings page names the problem

#### Scenario: One dialog cannot be read

- **WHEN** a buyer writes again in an old dialog, the platform fails each time that dialog's history is asked for, another buyer writes meanwhile, and the platform then gives the history
- **THEN** the other buyer's message comes in without delay, the settings page names the trouble while it lasts, and the first buyer's message is filed once afterwards

#### Scenario: The platform is down for a while

- **WHEN** the platform answers with errors for several readings, a buyer writes meanwhile, and the platform works again
- **THEN** the message is filed once, and the settings page stops naming a problem

#### Scenario: The platform asks to slow down

- **WHEN** the platform answers that there were too many requests and names a time
- **THEN** no reading of that shop reaches it before that time, and reading goes on afterwards

### Requirement: A refused key is shown and repaired

When the platform stops accepting a shop's key, the helpdesk SHALL stop asking, SHALL show it on the settings page, and SHALL give the shop's Pending conversations to the team. A new key SHALL continue from where reading stopped.

#### Scenario: The key stops working

- **WHEN** the platform refuses the key of a connected shop whose conversation the AI agent has
- **THEN** the settings page says the key no longer works and asks for a new one, and the conversation is with the team

#### Scenario: A new key continues where the old one stopped

- **WHEN** a buyer wrote while the key did not work, and the administrator enters a new key
- **THEN** the buyer's message is filed once in the conversation it belongs to

### Requirement: The AI agent is told where it is

The conversation the AI agent reads SHALL name the platform as its channel, say who is on the other side, and name the subject of the dialog.

#### Scenario: The AI agent reads a Prom conversation

- **WHEN** the AI agent reads a conversation of a Prom shop that is about an order
- **THEN** the answer names the channel `prom`, the buyer as the other side, and the order's number
