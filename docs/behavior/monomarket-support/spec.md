# monomarket-support

Behavior contract for this source revision.

monomarket has no chat with buyers. What a shop answers there are the requests
of monomarket's support, each about an order or a question of its own. They come
into the helpdesk and are answered there, and the helpdesk says in time that a
request is closed or that the shop's key is about to end. What
[marketplace-connection](../marketplace-connection/spec.md),
[marketplace-inbound](../marketplace-inbound/spec.md) and
[marketplace-replies](../marketplace-replies/spec.md) say of every marketplace holds
here too, with the support in the buyer's place. How it is set up and used:
[marketplaces.md](../../marketplaces.md).

### Requirement: A shop is connected with a key and its last day

The form SHALL ask for the key and for the day it ends, both required, and SHALL refuse a day that is not after today or is more than 180 days ahead. It SHALL say, before anything is saved, that monomarket's support writes here and not the buyer, that the key can also approve returns and cancel orders, although the helpdesk does not do this, and that a new key stops the earlier one after seven days.

#### Scenario: An administrator connects a shop on monomarket

- **WHEN** an administrator reads the form and enters a key monomarket accepts and a day in 90 days
- **THEN** the form gave the three warnings, the page shows the shop as connected and the day the key ends, and the account has an inbox named after monomarket and the shop

#### Scenario: The last day is missing or impossible

- **WHEN** an administrator leaves the day empty, and then enters one in 200 days
- **THEN** nothing is saved either time, the form first asks for the day and then says that a key lives 180 days at most, and monomarket has received no request

### Requirement: The end of the key is announced in the helpdesk

From 14 days before the key ends, the helpdesk SHALL show the number of days left on the shop's row and beside every conversation of the shop, to agents too. The days SHALL be counted by the calendar of Ukraine. When monomarket refuses the key, both places SHALL say that messages do not come in and replies do not leave, and that a new key is needed. After a new key is saved, what support wrote meanwhile SHALL come in.

#### Scenario: An agent sees that the key ends soon

- **WHEN** a shop's key ends in five days, and an agent opens one of its conversations
- **THEN** the section beside it says that the key ends in five days and that an administrator should replace it, and a shop whose key ends in 30 days shows nothing of the kind

#### Scenario: The key has ended and is replaced

- **WHEN** monomarket refuses the key, support writes, and an administrator then enters a new key
- **THEN** the conversation said meanwhile that a new key is needed, and support's message comes in once after the new key is saved

### Requirement: One support request is one conversation

Every request that is open on monomarket and was written in since the shop was connected SHALL become one conversation with the contact "monomarket support", never the buyer. It SHALL begin with a line that says who is on the other side, SHALL show the request's title and, where monomarket names one, the order, and each message SHALL show its author's name where monomarket gives one. Messages SHALL stand once, in the order they were written, whatever the order of monomarket's answer; one whose time monomarket does not tell SHALL come in at its place among them, and SHALL NOT be taken for an old one. An open request of which monomarket does not tell whether it has a new message SHALL be read in its turn, the one read longest ago first, so that each is read also when monomarket answers slowly. Muting one conversation SHALL resolve it and SHALL NOT keep the other requests of the shop from the team. The helpdesk SHALL ask monomarket for no more in a minute than its documents allow for each kind of call.

#### Scenario: Support opens a request about an order

- **WHEN** support opens a request with a title and an order, and writes two messages, one with a picture
- **THEN** the inbox has one conversation from "monomarket support" with both messages and the picture, the first line says that the buyer is not here, and the section shows the title and the order's number

#### Scenario: Two requests about one order

- **WHEN** support opens two requests about the same order
- **THEN** there are two conversations with one contact, and a reply in one of them does not appear in the other request

#### Scenario: A request with a long history

- **WHEN** a request gets 130 messages between two readings, and monomarket gives them in an order it does not promise
- **THEN** the conversation has all 130 once, in the order of their time, the last of support among them

#### Scenario: More open requests than one page

- **WHEN** a shop has 120 open requests and support writes in the oldest of them
- **THEN** the message comes in at the next reading, and monomarket has received no more requests in any minute than it documents

#### Scenario: A colleague has answered in the cabinet

- **WHEN** support writes and a colleague answers in the cabinet before the helpdesk reads the request
- **THEN** the conversation has both messages in their order, the answer is shown as the shop's with the colleague's name, and the AI agent does not answer

### Requirement: A closed request takes no reply

When monomarket closes a request, the helpdesk SHALL file what was written before it, SHALL say in the conversation that it is closed, and SHALL NOT resolve the conversation. A reply to a closed request SHALL NOT leave and SHALL say that the request can be reopened only in monomarket's cabinet, within 14 days. After it is reopened there, messages and replies SHALL pass again in the same conversation.

#### Scenario: Support answers and closes between two readings

- **WHEN** support writes a message and closes the request before the helpdesk reads it again
- **THEN** the conversation has the message, and after it the line that monomarket closed the request

#### Scenario: A reply to a closed request

- **WHEN** a teammate replies in a conversation whose request is closed, and in one that support closed a moment ago
- **THEN** neither request gets a message, and both replies are marked failed with the words about the cabinet and the 14 days

#### Scenario: A request is reopened in the cabinet

- **WHEN** the shop reopens the request in the cabinet and support answers
- **THEN** the answer comes into the same conversation, and a teammate's reply reaches the request

### Requirement: A reply goes into the same request

A public reply SHALL reach the request of its conversation once. A text longer than 1,000 characters SHALL be divided. A reply with files SHALL need a text, and up to ten PNG, JPEG, WebP or PDF files of 5 MB each. The files SHALL leave with the first message of its text, so that nothing of the reply leaves when monomarket does not take them. No automatic text of the helpdesk, such as a greeting, an out-of-office text or the text at automatic resolution, SHALL be sent.

#### Scenario: The AI agent answers support

- **WHEN** support writes in an inbox that is ticked for the AI agent
- **THEN** the AI agent is told the channel `monomarket`, the platform's support as the other side and the order's number, and its reply stands in the request once

#### Scenario: A reply with two files

- **WHEN** a teammate sends a text with a PDF and a photo
- **THEN** the request has one message with the text and both files

#### Scenario: A file without a text

- **WHEN** a teammate sends a photo without a text, and then a text with a video
- **THEN** the request gets nothing, and the first message says that monomarket needs a text beside a file, the second names the file that does not pass

#### Scenario: A long reply

- **WHEN** a teammate sends a reply of 2,500 characters
- **THEN** the request has it in order in three messages, none longer than 1,000 characters, and the helpdesk shows one message

### Requirement: The key is used for support requests only

The helpdesk SHALL call only monomarket's methods for reading and answering support requests, and SHALL NOT read or change orders, returns or cancellations with the shop's key.

#### Scenario: What monomarket is asked for

- **WHEN** a shop is connected, read, answered and disconnected
- **THEN** every request monomarket has received is about support requests
