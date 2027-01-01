# rozetka-chat

Behavior contract for this source revision.

The private chats of a shop on Rozetka come into the helpdesk and are answered
there, within the rules Rozetka sets for what a seller may write. What
[marketplace-connection](../marketplace-connection/spec.md),
[marketplace-inbound](../marketplace-inbound/spec.md) and
[marketplace-replies](../marketplace-replies/spec.md) say of every marketplace holds
here too. How it is set up and used: [marketplaces.md](../../marketplaces.md).

### Requirement: The key belongs to a role

The connection form SHALL say where the key is made, that its role must be allowed to read and answer buyers, and that Rozetka switches off a key nobody has used for 24 hours. When the role is not allowed to read messages, the form SHALL ask for a key of another role. One Rozetka shop SHALL be read by one connection of the installation, also when a second key of the same shop is entered. Of two connections with keys of one shop the one whose key was entered later SHALL stop, and the other SHALL go on. A connection that was stopped so SHALL go on with the key of its own shop.

#### Scenario: A key of a role without messages

- **WHEN** an administrator enters a Rozetka key whose role may not read messages with buyers
- **THEN** the form says that the key works, that its role is not enough and that a key of another role is needed, and no inbox exists

#### Scenario: A second key of the same Rozetka shop

- **WHEN** an administrator connects a Rozetka shop that is already connected, with another key, and it is read for the first time with a chat the first connection has
- **THEN** the page says the shop is connected elsewhere on this installation, and the second inbox gets no conversation

#### Scenario: The key of another connected shop is entered by mistake

- **WHEN** an administrator enters for one connected Rozetka shop a key of another connected one, and enters the right key after the first shop has stopped
- **THEN** the page had said that the shop is already connected, the other shop went on all the time, and what buyers wrote to each shop meanwhile is filed once, in the inbox of that shop

#### Scenario: The key was not used for a day

- **WHEN** Rozetka has switched off the key of a connected shop because nobody used it for 24 hours, and the administrator enters a new one
- **THEN** the page had said that the key no longer works and why this happens, and what the buyer wrote meanwhile is filed once

### Requirement: Every kind of private chat comes in

The helpdesk SHALL read the chats about orders, about products and to the shop. Each chat SHALL be a conversation of its own, and the chats of one buyer SHALL belong to one contact. The section beside the conversation SHALL name the order's number, or the product with a link to its page, or neither when the chat has none.

#### Scenario: A question about an order

- **WHEN** a buyer writes in the chat of an order on Rozetka
- **THEN** within two minutes the shop's inbox has a conversation with the buyer's name and text, and the section names Rozetka and the order's number

#### Scenario: A question about a product

- **WHEN** a buyer asks privately about a product on Rozetka
- **THEN** the inbox has a conversation, and the section names the product and links to its page

#### Scenario: A question to the shop

- **WHEN** a buyer writes to the shop without an order or a product
- **THEN** the inbox has a conversation, and the section names Rozetka and no order or product

#### Scenario: One buyer in two chats

- **WHEN** a buyer writes in the chat of an order and in the chat of a product, and a teammate answers each
- **THEN** one contact has two conversations, and each answer is in the chat it was written for

### Requirement: Reading leaves the chat unread on Rozetka

The helpdesk SHALL NOT open a chat on Rozetka in order to read it, because opening marks it as read in the seller's cabinet.

#### Scenario: A filed message stays unread in the cabinet

- **WHEN** a buyer's message has been filed in the helpdesk and nobody has answered
- **THEN** the chat is still unread on Rozetka

### Requirement: A Rozetka conversation starts with the buyer

A chat in which only the shop or Rozetka has written SHALL open no conversation. When the buyer writes in it, the conversation SHALL begin with what was written before, shown as past.

#### Scenario: The shop wrote first

- **WHEN** the shop writes to a buyer in Rozetka's cabinet about a new order and the buyer has not answered
- **THEN** the inbox has no conversation for this chat

#### Scenario: The buyer answers what the shop wrote

- **WHEN** the shop wrote first in the chat of an order and the buyer answers
- **THEN** the conversation begins with the shop's message at its own time, followed by the buyer's

### Requirement: A refusal inside a successful answer is a refusal

The helpdesk SHALL decide by what Rozetka's answer says, not by its HTTP code. A reply SHALL count as sent only when the answer says that it was taken and not that it was blocked.

#### Scenario: Rozetka refuses a reply with a successful code

- **WHEN** Rozetka answers a teammate's reply with HTTP 200 and a body that says the data is not correct
- **THEN** the message is marked failed with Rozetka's reason, and the chat on Rozetka does not have it

#### Scenario: Rozetka blocks a reply at once

- **WHEN** Rozetka answers a teammate's reply with success and with the status of a text its automatic check has blocked
- **THEN** the message is marked failed and says that the automatic check did not let it through and that a new text is needed

### Requirement: Rozetka's bans hold before a reply leaves

A reply to Rozetka SHALL NOT contain a web address, a phone number, another contact, or the characters `=`, `+`, `<`, `>`. A person's reply that has one SHALL NOT leave, and the message SHALL show the fragment. The AI agent's reply SHALL leave without links and contacts and with words or a dash in place of the characters. An order's or a parcel's number SHALL NOT be taken for a phone number.

#### Scenario: A teammate writes a phone number

- **WHEN** a teammate's reply holds a Ukrainian mobile number written with spaces
- **THEN** nothing leaves for Rozetka, and the message says that Rozetka does not allow this number

#### Scenario: A teammate writes a forbidden character

- **WHEN** a teammate's reply holds the character `+` between two words
- **THEN** nothing leaves for Rozetka, and the message names the character

#### Scenario: The AI agent writes a link and a phone number

- **WHEN** the AI agent's reply holds a web address and a phone number in a longer text
- **THEN** the chat on Rozetka has the rest of the text without both

#### Scenario: A parcel number stays

- **WHEN** a teammate's reply holds a parcel number of 14 digits
- **THEN** the chat on Rozetka has the reply with the number unchanged

### Requirement: Files come in and do not go out

A file a buyer sends SHALL be stored with its message. A reply with a file SHALL NOT leave, neither its text nor its file, and the message SHALL say that files cannot be sent to Rozetka from the helpdesk.

#### Scenario: A buyer sends a picture on Rozetka

- **WHEN** a buyer sends a picture in a Rozetka chat
- **THEN** the picture opens from the conversation in the helpdesk

#### Scenario: A teammate attaches a file for Rozetka

- **WHEN** a teammate sends a text with a file in a Rozetka conversation
- **THEN** the chat on Rozetka has neither, and the message says to send the text without the file or to answer on Rozetka
