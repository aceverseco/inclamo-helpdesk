# marketplace-replies

Behavior contract for this source revision.

A reply of the team or of the AI agent goes from the helpdesk to the dialog of a
marketplace shop it answers, once and within the platform's rules, and says plainly
when it did not arrive. Each reason, and what to do then:
[marketplaces.md](../../marketplaces.md).

### Requirement: A reply reaches the dialog it answers

A public reply in a marketplace conversation SHALL be sent to the platform's dialog of that conversation: its text first, then its files. Private notes SHALL stay in the helpdesk. A reply that is read back from the platform SHALL NOT appear a second time and SHALL NOT count as an answer written outside the helpdesk. It SHALL NOT hide a message the buyer wrote before it.

#### Scenario: A teammate answers a buyer

- **WHEN** a teammate replies in a Prom conversation
- **THEN** the buyer's dialog on Prom has the text once, and the message is shown as sent

#### Scenario: A reply with a text and a picture

- **WHEN** a teammate sends a text with a picture
- **THEN** the dialog on Prom has the text and then the picture, and the helpdesk shows one message

#### Scenario: A private note

- **WHEN** a teammate writes a private note
- **THEN** nothing is sent to Prom

#### Scenario: Our own reply is read back

- **WHEN** the next readings return the reply the AI agent sent from the helpdesk
- **THEN** the conversation holds it once and stays with the AI agent

#### Scenario: A buyer writes just before our reply

- **WHEN** a buyer writes a second message, and a teammate's reply to the first one leaves before the helpdesk reads again
- **THEN** the second message comes in once with the time the buyer wrote it, and the reply is in the conversation once

### Requirement: The platform's rules are checked before anything leaves

The helpdesk SHALL check a whole reply against the platform's rules for length, files, links, contacts and characters before sending any part of it. A person's reply that breaks a rule SHALL NOT leave, and the message SHALL say which fragment is not allowed. A text longer than the platform takes SHALL be split between sentences where the platform allows several messages. The AI agent's reply SHALL be turned into plain text without what the platform does not allow; when nothing is left, it SHALL count as failed.

#### Scenario: A long reply

- **WHEN** a teammate sends a reply of 3,000 characters
- **THEN** the dialog on Prom has two messages of at most 2,000 characters, split between sentences

#### Scenario: A file the platform does not take

- **WHEN** a teammate sends a text with a file of a type Prom does not take
- **THEN** neither the text nor the file leaves, and the message says which files Prom takes

#### Scenario: The AI agent writes with markup

- **WHEN** the AI agent's reply has bold text, a list and a heading
- **THEN** the buyer gets the same words as plain text, without the marks

### Requirement: An uncertain send is settled by reading the dialog

When the platform does not say whether it took a message, the helpdesk SHALL look for the message in the dialog and SHALL NOT send it again before it has looked. It SHALL show the message as sent when it is there, and as failed when it is still absent after the last look. Where the platform only names a message of the shop that may be the reply and does not show it, the message SHALL say that this could not be checked, and Retry SHALL NOT send it while that lasts. The same SHALL hold for a reply whose sending was cut off by a stop of the helpdesk. Retry SHALL send only the parts that have not arrived.

#### Scenario: The platform took the reply and did not answer

- **WHEN** Prom takes a reply and the connection breaks before its answer
- **THEN** three minutes later the message is still shown as sent, and the dialog on Prom has it once

#### Scenario: The reply did not arrive

- **WHEN** the connection breaks, the reply is not in the dialog, and a teammate presses Retry once the message is marked failed
- **THEN** the dialog on Prom has the reply once

#### Scenario: The picture was refused after the text left

- **WHEN** Prom takes the text of a reply and refuses its picture, and a teammate presses Retry
- **THEN** only the picture is sent again, and the message had said that one of two parts was sent

### Requirement: The AI agent answers first and stops in time

In a marketplace inbox the administrator ticked for the AI agent, the AI agent SHALL answer first, on every platform alike; in any other the team answers. Before a reply of the AI agent leaves, the helpdesk SHALL read the dialog once more. When the shop has answered meanwhile, or the dialog cannot be read, the reply SHALL NOT be sent. The same SHALL hold where the platform does not tell the time of the question or of the answer, and also when the helpdesk has filed that answer while the reply waited: an answer that was not in the conversation when the reply was written SHALL count, unless the platform tells that it is older than the question. An answer the platform names and does not show yet SHALL keep the reply back as a dialog that cannot be read does. A reply of the AI agent that did not leave SHALL give the conversation to the team, also when the AI agent has resolved it meanwhile, unless the buyer or a person has written since.

#### Scenario: The AI agent answers in a ticked inbox

- **WHEN** a buyer writes to a shop whose inbox is ticked on the "AI agent" page
- **THEN** the AI agent's reply is in the dialog on Prom, and the conversation is still with the AI agent

#### Scenario: An inbox that is not ticked

- **WHEN** a buyer writes to a shop whose inbox is not ticked
- **THEN** the conversation is Open for the team and nothing is sent to Prom

#### Scenario: The shop answered first

- **WHEN** somebody answers the buyer in Prom's cabinet just before the AI agent's reply leaves
- **THEN** the AI agent's reply is not sent, the message says why, and the conversation is with the team

#### Scenario: The AI agent's reply is refused

- **WHEN** Prom refuses the AI agent's reply
- **THEN** the message is marked failed with the reason, and the conversation is with the team

### Requirement: Automatic texts leave only where the platform allows them

A greeting and an out-of-office text of the inbox, and the account's text at automatic resolution, SHALL be sent only on a platform whose rules allow them, and otherwise SHALL NOT be created. A satisfaction survey SHALL NOT be created in a marketplace conversation.

#### Scenario: A greeting on Prom

- **WHEN** the inbox has a greeting and a buyer writes for the first time
- **THEN** the greeting is in the dialog on Prom once, and later messages of the buyer bring no other

#### Scenario: A survey is switched on

- **WHEN** the inbox has the satisfaction survey on and a teammate resolves a conversation
- **THEN** nothing is sent to Prom, and the conversation holds no survey and no failed message

### Requirement: A reply that cannot leave says why

When the shop is not connected, the key may not write, the dialog is closed or the platform asks to wait, the helpdesk SHALL mark the reply failed with a reason that says what to do, and SHALL NOT send it later by itself. A reply that the helpdesk itself holds back, to ask no more of one shop than the platform allows in a minute, SHALL leave by itself within some minutes, or SHALL fail with that reason. A reply with a file that the helpdesk's own storage does not give SHALL fail within some seconds, and the platform SHALL get no request with that file. Where the file is gone or damaged, the reason SHALL name it as the cause.

#### Scenario: The shop is disconnected

- **WHEN** a teammate replies in a conversation of a disconnected shop
- **THEN** the message is marked failed and says that an administrator can connect the shop again

#### Scenario: The key may only read

- **WHEN** Prom refuses a reply because the key has no right to write
- **THEN** the message is marked failed and names the right to open in Prom's cabinet

### Requirement: A reply blocked after it was taken is shown as not delivered

Where a platform checks a reply after taking it, the helpdesk SHALL show the reply as sent while the check goes on, as delivered when it passed, and as failed with the platform's reason when it was blocked. Retry of a blocked reply SHALL send nothing and SHALL say to write a new text. A blocked reply of the AI agent SHALL give the conversation to the team. A reply blocked in a conversation that was resolved meanwhile SHALL open it again for the team. The AI agent, reading the conversation, SHALL be told which reply did not arrive.

#### Scenario: The platform lets a reply through

- **WHEN** a teammate's reply is taken by Rozetka and passes its check a little later
- **THEN** the message is shown as sent at first and as delivered after the check

#### Scenario: The platform blocks a reply it took

- **WHEN** Rozetka takes a teammate's reply and its moderator blocks it
- **THEN** the message is marked failed, says that a moderator blocked it and that a new text is needed, and the conversation does not show it a second time

#### Scenario: The AI agent's reply is blocked

- **WHEN** Rozetka takes a reply of the AI agent in a Pending conversation and its automatic check blocks it
- **THEN** the message is marked failed with the reason, and the conversation is Open for the team

#### Scenario: Retry of a blocked reply

- **WHEN** a teammate presses Retry on a blocked reply
- **THEN** Rozetka gets no request to send, and the message is failed again and says to write a new text

#### Scenario: A reply blocked after the conversation was resolved

- **WHEN** a teammate replies, resolves the conversation, and Rozetka blocks the reply afterwards
- **THEN** the conversation is Open again with the same assignee, and the message is marked failed

#### Scenario: The AI agent reads a conversation with a blocked reply

- **WHEN** a conversation with a blocked reply is given back to the AI agent and it reads the messages
- **THEN** the blocked reply is marked as one that did not arrive, and the others are not
