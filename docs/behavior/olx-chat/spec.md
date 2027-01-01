# olx-chat

Behavior contract for this source revision.

The chats of a connected OLX account come into its inbox and replies go back,
within what OLX allows: no notice of a new message, a text in every message, one
limit of requests for everybody behind the same server, and an access that ends
every few minutes. What [marketplace-inbound](../marketplace-inbound/spec.md) and
[marketplace-replies](../marketplace-replies/spec.md) say holds here too, and an
account is connected as [olx-connection](../olx-connection/spec.md) says. How it
is used and what each trouble means: [marketplaces.md](../../marketplaces.md).

### Requirement: Changes are found by the number of messages

The helpdesk SHALL compare the number of messages in every chat of the account with the number it saw before, and SHALL read each chat whose number has changed. It SHALL look at the beginning of OLX's list in every reading and at the rest in turn, so that no chat is left out wherever OLX lists it. It SHALL NOT mark a chat as read at OLX. A first reading that is broken off SHALL go on where it stopped. A part of the list that OLX does not give SHALL NOT keep back the messages in the other parts; it SHALL be asked for again in every round, and the page SHALL say that messages may be missing when it has not come for three rounds. When a chat has more messages than before and OLX does not show all the new ones, those it shows SHALL come in, the page SHALL say that a conversation cannot be read, and the others SHALL come in once OLX shows them. A message that OLX still counts and, asked for it for an hour, says it does not have SHALL no longer be waited for.

#### Scenario: A buyer writes about an advert

- **WHEN** a buyer writes to a connected OLX account about one of its adverts
- **THEN** within two minutes its inbox has a conversation with the buyer's name and text, and the section beside it names OLX and the advert's title and links to the advert

#### Scenario: A chat far down the list

- **WHEN** a buyer writes in a chat that OLX lists after more chats than one answer holds
- **THEN** the message comes in once in a conversation of its own, and none of the other chats opens one

#### Scenario: A buyer writes while the account is being connected

- **WHEN** an account with old unread chats is connected, and one of these buyers wrote a minute before
- **THEN** only that chat has a conversation, and its last message is the new one

#### Scenario: The seller answers in the OLX app

- **WHEN** the seller answers a buyer in the OLX app while the AI agent has the conversation
- **THEN** the answer is shown as the shop's, marked as written on OLX, and the conversation is with the team

### Requirement: One chat is one buyer and one advert

Each OLX chat with a buyer SHALL be a conversation of its own, and a reply SHALL go to the chat of its conversation. A chat that the seller's account began about an advert of somebody else SHALL NOT come into the helpdesk.

#### Scenario: One buyer asks about two adverts

- **WHEN** the same buyer writes about two adverts and a teammate answers in the first conversation
- **THEN** one contact has two conversations, each naming its advert, and the answer is only in the chat about the first advert

#### Scenario: The seller writes about somebody else's advert

- **WHEN** the seller's account asks about an advert of another OLX user and gets an answer
- **THEN** the inbox has no conversation for it

### Requirement: A message to OLX always has a text

The helpdesk SHALL send files in one OLX message with the text of the reply. It SHALL give OLX an address for each file that needs no sign-in, leads to that file only and stops working after 24 hours. A reply with a file and no text SHALL NOT leave, and the message SHALL say why.

#### Scenario: A reply with a text and two pictures

- **WHEN** a teammate sends a text with two pictures
- **THEN** the chat at OLX has one message with the text and both pictures, and the helpdesk shows one message as sent

#### Scenario: A picture without a text

- **WHEN** a teammate sends a picture alone
- **THEN** nothing reaches OLX, and the message says that OLX takes a file only together with a text

#### Scenario: Somebody changes the address of a file

- **WHEN** the address given to OLX is opened without a sign-in, and then opened again with one character of its signature changed
- **THEN** the first gives the picture and the second gives "not found"

#### Scenario: OLX does not name the message it took

- **WHEN** OLX takes a reply of the AI agent and its answer holds no message
- **THEN** the reply is shown as sent, the next readings do not add it a second time, and the conversation stays with the AI agent

### Requirement: The limit of the server's address is shared

The helpdesk SHALL keep the requests of all connected OLX accounts within 540 a minute from one server address, and SHALL keep a part of them for replies. When OLX blocks the address, the helpdesk SHALL ask OLX nothing for 30 minutes, SHALL keep every account connected, SHALL say on the page until when it waits, and SHALL then file what was written meanwhile. A message whose picture the block kept back SHALL wait for it too, instead of coming in without the picture. A reply written during the wait SHALL be marked failed with that time and SHALL NOT leave by itself later.

#### Scenario: OLX blocks the server's address

- **WHEN** OLX answers one of two connected accounts with its page about a blocked address, and buyers write to both
- **THEN** no request of either reaches OLX before the wait ends, both are still connected and the page names the time, and afterwards each message is filed once

#### Scenario: A reply during the wait

- **WHEN** a teammate replies while the helpdesk waits, and presses Retry after the wait has ended
- **THEN** the message first says that OLX takes no requests and until when, and then the chat at OLX has the reply once

### Requirement: Access is kept without the seller

The helpdesk SHALL renew the access of a connected OLX account when it runs out, once for everything that needs it at that moment, without anybody signing in. When OLX no longer renews it, the helpdesk SHALL stop that account, give its Pending conversations to the team and ask to sign in at OLX again; after that it SHALL go on from where reading stopped. When OLX refuses the installation's application, the helpdesk SHALL keep every account connected, say that the operator has to act, and go on by itself once the application works.

#### Scenario: The access runs out

- **WHEN** the access of a connected account has run out, a buyer writes and a teammate replies at the same moment
- **THEN** the message comes in and the reply arrives, the account is still connected, and OLX was asked for new access once

#### Scenario: The seller takes the access back at OLX

- **WHEN** the seller removes the application in the OLX account, a buyer writes, and an administrator then signs in at OLX again
- **THEN** the page first says that OLX no longer lets the helpdesk in, and after the sign-in the buyer's message is filed once in the same inbox

#### Scenario: OLX refuses the installation's application

- **WHEN** OLX refuses the installation's application for a while and then accepts it again
- **THEN** the page says that the operator has to check the application, the account stays connected, and messages come in afterwards without anybody signing in
