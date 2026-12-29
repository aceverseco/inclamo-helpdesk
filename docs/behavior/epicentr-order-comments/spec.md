# epicentr-order-comments

Behavior contract for this source revision.

Epicentr has no chat with the buyer. The operators of its call centre write to a
shop in the comments of an order: those come into the helpdesk, and the shop's
answers go back, so that the team knows it is talking to the operator. What
[marketplace-connection](../marketplace-connection/spec.md),
[marketplace-inbound](../marketplace-inbound/spec.md) and
[marketplace-replies](../marketplace-replies/spec.md) say of every marketplace holds
here too. How it is set up and used: [marketplaces.md](../../marketplaces.md).

### Requirement: The other side is named

Before a shop on Epicentr is connected, and in every conversation of it, the helpdesk SHALL say that an operator of Epicentr's call centre writes there and that the buyer does not see the replies. The contact SHALL be the operator, never the buyer. Each comment SHALL show the name Epicentr gives its author. The buyer's name, phone, email and address, which Epicentr sends with an order, SHALL NOT be kept or shown.

#### Scenario: An administrator connects a shop on Epicentr

- **WHEN** an administrator chooses Epicentr, reads the form and enters a token Epicentr accepts
- **THEN** the form said that an operator writes there and the buyer does not see the replies, the page shows the shop as connected with the same words, and the account has an inbox named after Epicentr and the shop

#### Scenario: An operator writes about an order

- **WHEN** an operator writes the first comment on an order
- **THEN** the inbox has a conversation with the contact "Epicentr operator", it begins with a line that says who is on the other side, the comment shows the operator's name, the section beside it shows the order's number, and the buyer's name and phone are nowhere in it

### Requirement: One order is one conversation, and each comment is filed once

Epicentr gives comments no id. The helpdesk SHALL tell them apart by order, author, time and text, SHALL file each once in the order they were written, and SHALL show two equal comments as two. An order without comments SHALL make no conversation, also when the buyer left a note on it.

#### Scenario: Comments on two orders

- **WHEN** one operator writes two comments on one order and one on another, and a third order has only the buyer's note
- **THEN** there are two conversations, each with its own comments, and none for the third order

#### Scenario: Two equal comments in one second

- **WHEN** an operator's comment stands twice on an order with the same text and the same second, and the helpdesk reads the order again several times
- **THEN** the conversation holds it twice, not once and not more

#### Scenario: More comments than one answer holds

- **WHEN** an operator writes 30 comments on one order between two readings
- **THEN** the conversation has all 30 once, in the order they were written

### Requirement: Comments are found on orders of the last 60 days

The helpdesk SHALL look for new comments on orders made in the last 60 days. At every reading it SHALL look at the 100 newest orders and at one more hundred of the others, in turn, and SHALL read the comments of an order only when their number has changed. The first reading of a shop SHALL go through all of those orders instead. It SHALL read the comments of each order that has any, so that one written after the shop was connected comes in, whenever the reading comes to its order; an order found with its first comments later SHALL be read before those that still wait from the first reading. When Epicentr has not answered for one of those hundreds for an hour, or no longer knows where the reading stopped, the first reading SHALL end there: from then on the newest orders are looked at every time, and the hundreds that are missing get their turns like the others. The guide SHALL say how long a comment on an older order may take, and that one on an order made earlier does not come in.

#### Scenario: A comment on an order that is not among the newest

- **WHEN** a shop has 250 orders of the last 60 days and an operator comments on the oldest of them
- **THEN** the conversation appears after at most three readings, and no reading asked for more than two pages of orders

### Requirement: Who wrote a comment is derived and can be corrected

Epicentr does not say whether the shop or the operator wrote a comment. The helpdesk SHALL count as the shop's the comments of every author under whom its own replies appear or whom an administrator marked as the shop's, and as the operator's all others. An administrator SHALL be able to mark an author in the conversation and to take the mark back; it SHALL hold for the whole shop and for comments filed after it, and SHALL NOT change those already there. An agent SHALL see the marks and SHALL NOT change them. A comment of the shop written outside the helpdesk SHALL give a Pending conversation to the team.

#### Scenario: A comment written under the token's own author

- **WHEN** a teammate's reply has left the helpdesk, and somebody then comments on the order in Epicentr's cabinet under the same author
- **THEN** the reply is in the conversation once, and the later comment is shown as the shop's

#### Scenario: A colleague is taken for the operator

- **WHEN** a colleague with a login of their own comments on an order in the cabinet, an administrator marks that author as the shop's, and the colleague comments again while the AI agent has the conversation
- **THEN** the first comment stays an incoming one with the colleague's name, the second is shown as the shop's, and the conversation is with the team

### Requirement: A reply becomes a comment of the order

A public reply SHALL be added to the comments of the conversation's order as plain text. A reply with a file SHALL NOT leave, neither the file nor its text. No automatic text of the helpdesk, such as a greeting, an out-of-office text or the text at automatic resolution, SHALL be sent.

#### Scenario: A teammate answers the operator

- **WHEN** a teammate replies in a conversation about an order
- **THEN** the order's comments on Epicentr have the text once, and the message is shown as sent

#### Scenario: The AI agent answers the operator

- **WHEN** an operator writes in an inbox that is ticked for the AI agent
- **THEN** the AI agent is told the channel `epicentr`, the platform's operator as the other side and the order's number, its reply is among the order's comments once, and the conversation is still with it

#### Scenario: The same answer twice, one of them uncertain

- **WHEN** a teammate sends the same short text twice, and the connection breaks before Epicentr answers the second time
- **THEN** the order has the text exactly twice, and both messages are shown as sent

#### Scenario: A reply with a file

- **WHEN** a teammate sends a text with a picture
- **THEN** nothing is added to the order, and the message is marked failed and says that Epicentr takes only text

#### Scenario: The inbox has a greeting

- **WHEN** the inbox has a greeting and an operator writes on an order for the first time
- **THEN** the order gets no comment from the helpdesk, and the conversation holds no greeting and no failed message
