# external-channels

Behavior contract for this source revision.

An external channel is an inbox whose conversations live on another platform,
such as TikTok Shop or a marketplace. This contract says what holds for all of
them, whatever the platform.

### Requirement: An external channel is recognised by its connection

The helpdesk SHALL decide that an inbox belongs to an external channel by the connection stored for that inbox, and by nothing a person or an API client can write on a conversation, a contact or an inbox.

#### Scenario: An attribute written by hand makes no external channel

- **WHEN** somebody sets the custom attribute `inclamo_channel` of an ordinary conversation to `tiktok_shop` through the API
- **THEN** a reply leaves as before, the AI agent is still told the conversation's own channel, and the store's orders can still be looked up for it

#### Scenario: The attribute removed from a real one

- **WHEN** the custom attribute `inclamo_channel` is removed from a TikTok Shop conversation
- **THEN** a teammate's reply still reaches the buyer in TikTok Shop

### Requirement: The AI agent's reply that did not leave gives the conversation to the team

When a public reply of the AI agent fails in an inbox of an external channel, the helpdesk SHALL open the Pending conversation for the team once, however many messages of that answer failed. The failed message SHALL keep its reason. A failed reply of a person, or a failed reply in a conversation the team already has, SHALL change nothing about who has it.

#### Scenario: The platform refuses the AI agent's reply

- **WHEN** TikTok Shop refuses a reply of the AI agent in a Pending conversation
- **THEN** the conversation is Open for the team, and the message is marked failed with the platform's reason

#### Scenario: Two messages of one answer are refused

- **WHEN** the AI agent posts two messages and TikTok Shop refuses both
- **THEN** the conversation is handed to the team once

#### Scenario: A teammate's reply is refused

- **WHEN** TikTok Shop refuses a teammate's reply in a conversation the team already has
- **THEN** the message is marked failed and the conversation keeps its status and assignee

### Requirement: The store's customers and orders do not apply

In a conversation of an external channel the helpdesk SHALL NOT match the contact with a customer of the connected store, SHALL NOT let anybody choose one, and SHALL NOT let a store order be looked up, marked, acted on or put into a reply, by a person or by the AI agent.

#### Scenario: Choosing a store customer is refused

- **WHEN** a teammate's client asks to choose a store customer for a TikTok Shop conversation
- **THEN** the helpdesk refuses with a conflict that names the reason, and the contact is linked to nobody

#### Scenario: The AI agent asks for an order action

- **WHEN** the AI agent asks what it may do with the store's orders in a TikTok Shop conversation
- **THEN** the helpdesk refuses and names the external channel as the reason

### Requirement: The public inbox API stays shut

The helpdesk SHALL answer every request to the public inbox API that names an inbox of an external channel as if the inbox did not exist.

#### Scenario: A stranger asks for a buyer's conversations

- **WHEN** somebody without an account asks the public inbox API for the conversations of a TikTok Shop buyer, with the right inbox identifier and buyer id
- **THEN** the answer is "not found", the same as for an inbox that does not exist
