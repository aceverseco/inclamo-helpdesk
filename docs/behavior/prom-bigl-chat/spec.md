# prom-bigl-chat

Behavior contract for this source revision.

What a seller on Prom gets beyond the rules of every marketplace: the dialogs of Bigl
with the same key, and an honest picture of corrected messages, of the platform's own
notices and of dialogs that are not customers. How it is shown, and what to do when
something is wrong: [marketplaces.md](../../marketplaces.md).

### Requirement: Bigl dialogs come with the Prom key

For a connected Prom shop the helpdesk SHALL read the dialogs of Prom and of Bigl, each site by itself, into the shop's one inbox. A dialog SHALL keep the site it came from. Dialogs of the two sites SHALL be separate conversations even when the platform gives them the same name. The team and the AI agent SHALL be told which site a conversation is from.

#### Scenario: A buyer writes on Bigl

- **WHEN** a buyer writes to the shop on Bigl
- **THEN** within two minutes the shop's inbox has a conversation with the buyer's text, and the section beside it names Bigl

#### Scenario: The same buyer number on both sites

- **WHEN** Prom returns a dialog on Prom and a dialog on Bigl that have the same name
- **THEN** the inbox has two conversations, and each holds only the messages of its own site

#### Scenario: The AI agent reads a Bigl conversation

- **WHEN** the AI agent reads a conversation that came from Bigl
- **THEN** the answer names the channel `bigl`, and the buyer as the other side

### Requirement: A reply goes back to the site the buyer wrote from

The helpdesk SHALL name the dialog's site in every request about it: a text, a file, and the look for a reply whose fate is unknown.

#### Scenario: A teammate answers on Bigl

- **WHEN** a teammate sends a text with a picture in a Bigl conversation, and the shop has a Prom dialog of the same name
- **THEN** the Bigl dialog has the text and the picture once each, and the Prom dialog has neither

### Requirement: Trouble on Bigl stays on Bigl

When Bigl dialogs cannot be read, dialogs of Prom SHALL go on, and the settings page SHALL name Bigl as the site in trouble. When Bigl has never been readable for a shop, the page SHALL say that the platform gives no Bigl dialogs for it, and SHALL NOT call the shop or its key broken.

#### Scenario: Bigl stops answering

- **WHEN** readings of Bigl fail after they worked, and a buyer writes on each site meanwhile
- **THEN** the Prom message is filed within a minute, the page names Bigl as not answering, and the Bigl message is filed once after Bigl answers again

#### Scenario: A shop that does not sell on Bigl

- **WHEN** a shop is connected whose Bigl dialogs the platform refuses to give
- **THEN** the shop is connected, its Prom dialogs come in, and the page says there are no Bigl dialogs for this shop and that nothing needs to be done if it does not sell there

### Requirement: Dialogs with other shops are not customers

A dialog's name holds the number of the shop it was written to. Once the connected shop's own number is certain, the helpdesk SHALL file no dialog of another number. The number SHALL be taken as certain only when two different buyers have dialogs under it and no other number has as many. Until then no dialog SHALL be left out. When later dialogs show that another number is the shop's own, the helpdesk SHALL file what buyers have written under it since the connection.

#### Scenario: Our person writes to another shop

- **WHEN** the platform returns, among the dialogs of several buyers, one whose name holds another shop's number
- **THEN** the buyers' dialogs come in, the other one has no conversation, and the AI agent gets no turn for it

#### Scenario: Another shop's number was taken first

- **WHEN** the first dialogs of a new shop are two that its people started in one other shop, and three buyers write afterwards
- **THEN** the dialogs of all three buyers come in, each message once

#### Scenario: The first dialog of a new shop

- **WHEN** a shop without dialogs is connected and its first buyer writes
- **THEN** the conversation comes in

### Requirement: A corrected message shows its new text

When a message the helpdesk holds is corrected on the platform within a day after it was sent, the helpdesk SHALL replace its text in place and SHALL mark it as edited, with the time of the correction. A correction SHALL NOT add a message, SHALL NOT give the AI agent a turn, and SHALL NOT reopen the conversation.

#### Scenario: A buyer corrects a message

- **WHEN** a buyer changes the size in a message the helpdesk has already filed
- **THEN** the same message shows the new size, marked as edited on Prom with the time, the conversation has as many messages as before, and the AI agent posts nothing for it

#### Scenario: A correction hours later

- **WHEN** a buyer corrects a message sent three hours earlier, after other buyers have written
- **THEN** within fifteen minutes the conversation shows the new text

### Requirement: Service messages are the platform's

A message the platform marks as its own notice SHALL be shown as a line that names the platform and gives the notice's text when it has one. It SHALL NOT appear as the buyer's or the shop's words, SHALL NOT change who has the conversation, and SHALL NOT open a conversation by itself.

#### Scenario: A notice in a dialog the AI agent has

- **WHEN** Prom puts a service message into a dialog whose conversation is with the AI agent
- **THEN** the conversation shows it as Prom's line with its text, the AI agent gets no turn, and the conversation is still with the AI agent

#### Scenario: A dialog of notices only

- **WHEN** a dialog holds a service message and nobody has written in it
- **THEN** there is no conversation, and once the buyer writes, the conversation begins with that line before the buyer's message

### Requirement: A switched-off chat is named

When the platform answers that chat is disabled, the helpdesk SHALL mark the reply failed, SHALL say that chat is switched off in the shop's settings and where to switch it on, and Retry SHALL send it again.

#### Scenario: Chat is switched off in the shop

- **WHEN** a teammate replies while Prom answers that chat is disabled, and presses Retry after it is switched on
- **THEN** the message had failed with the reason and what to do, and the buyer's dialog has the reply once
