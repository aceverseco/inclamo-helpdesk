# tiktok-shop-channel

Behavior contract for this source revision.

### Requirement: A shop is connected through TikTok Shop's authorization, never by a copied code
The helpdesk SHALL offer Connect on its TikTok Shop settings page, open TikTok Shop's authorization page with a state signed for the account, and on the installation's callback exchange the authorization code once, create one inbox per authorized shop and hand it to the account's AI agent. A shop SHALL be connected to at most one account of the installation at a time. No step SHALL ask the seller to copy a code. An installation without the TikTok Shop app's key, secret and service id, all three, SHALL NOT offer the channel.

#### Scenario: A seller connects a shop

- **WHEN** an administrator presses Connect and authorizes the app on TikTok Shop
- **THEN** the page shows the shop as connected, an inbox for it exists, and the AI agent serves that inbox

#### Scenario: The same shop from a second account

- **WHEN** an administrator of another account authorizes a shop that is already connected
- **THEN** no inbox is created and the page says the shop is connected elsewhere

### Requirement: A buyer's message is received once and echoes are never taken as the buyer's
The helpdesk SHALL accept a TikTok Shop webhook notification only with a valid signature over its body, and SHALL add a buyer's message to the shop's conversation with that buyer once, however often TikTok delivers it. It SHALL regularly read back from TikTok the messages the webhook missed, also under newer ones it received, within the bounds of time, conversations, messages and calls docs/tiktok-shop-channel.md §4 states. A conversation SHALL read and send only in the TikTok conversation the helpdesk made it for, whatever a member writes on it. A message the helpdesk sent SHALL never become an incoming message. A message of a person in Seller Center SHALL be shown and hand the conversation to the team; an auto-reply, a robot or a system message SHALL be shown without a hand-over; a message TikTok marks invisible SHALL NOT be shown.

#### Scenario: A delivery repeated

- **WHEN** the same buyer message arrives twice under two notifications
- **THEN** the conversation holds it once

#### Scenario: The echo of our reply

- **WHEN** TikTok delivers our own reply back on the webhook, before or after the send call returned
- **THEN** no incoming message is created

#### Scenario: A person answers in Seller Center

- **WHEN** a message with the customer service role arrives that the helpdesk did not send
- **THEN** it is shown as the shop's reply and the conversation is with the team, not the agent

### Requirement: A reply leaves within TikTok Shop's message rules
The helpdesk SHALL send a TikTok Shop conversation's replies as plain text of at most 2,000 characters per message, with markdown, links and contact details (email addresses, phone numbers, account names, call and messenger links) removed, and images, product cards and order cards by their own calls; a card SHALL be sent only once the helpdesk has checked it for the conversation. A send TikTok refuses SHALL be marked failed with TikTok's reason and SHALL be sent again on Retry; Retry SHALL send only the messages of a reply that had not left, and SHALL NOT send again a message whose earlier outcome is unknown unless the message is not found in TikTok; while that cannot be told, nothing SHALL be sent and the reply SHALL say so. When a person's reply reached the buyer without a link or a contact detail, the team SHALL be told in the conversation what kind of thing was removed, once per reply, without the thing itself. Nothing SHALL be sent to a conversation TikTok says cannot receive messages. A reply with nothing left once links are removed, or with an attachment TikTok Shop cannot take, SHALL be marked failed with the reason and nothing of it sent. Before a person's or the AI agent's reply leaves, the helpdesk SHALL mark the buyer's messages as read in TikTok, once each time the reply is sent and only when the buyer wrote since the last such reply; a failure to mark them SHALL NOT stop the reply.

#### Scenario: A long reply

- **WHEN** a reply of 3,000 characters is sent
- **THEN** the buyer receives two messages of at most 2,000 characters, split at a sentence boundary

#### Scenario: A refused send

- **WHEN** TikTok refuses a message
- **THEN** the message is marked failed with TikTok's reason, and Retry sends it again

### Requirement: The order beside the chat comes from TikTok Shop and belongs to the buyer
The side panel of a TikTok Shop conversation SHALL list the conversation buyer's TikTok Shop orders with status, packages, tracking and any cancellation, return or refund request, read from TikTok Shop, and SHALL open the order of an order card. An order that does not exist and another buyer's order SHALL be answered alike, as not found; TikTok refusing or failing to answer SHALL be told as such and never as an order that is not found. It SHALL NOT offer Shopify order actions, and SHALL NOT link the TikTok Shop contact to a Shopify customer.

#### Scenario: The buyer sends an order card

- **WHEN** a buyer's order card arrives
- **THEN** the side panel shows that order's status, packages and tracking

#### Scenario: An order of another buyer

- **WHEN** a TikTok Shop order id typed in the chat belongs to another buyer
- **THEN** the order is not shown and the agent does not discuss it

### Requirement: Products are sent as TikTok product cards
The team's product insert and the agent SHALL send a product of a TikTok Shop conversation as a TikTok product card, only for a product live in the shop's TikTok listing, and SHALL NOT send a product link. Every price or stock stated SHALL come from the TikTok product.

#### Scenario: A product not listed on TikTok

- **WHEN** the agent would suggest a product that is not live in the shop's TikTok listing
- **THEN** no card is sent for it

### Requirement: The agent answers within TikTok Shop's rules
The helpdesk SHALL tell the AI agent that a conversation is a TikTok Shop conversation (docs/ai-connector.md §5.5) and SHALL give it the buyer's TikTok Shop orders and the shop's live products for it, never another buyer's orders. In a TikTok Shop conversation the agent SHALL NOT have the Shopify price, tracking link, order lookup by ZIP or Shopify order action tools, SHALL NOT write a URL, email address, phone number or other contact, SHALL NOT offer a discount, refund, return or cancellation outside TikTok, and SHALL NOT ask the buyer for a phone number, email address, ZIP or code.

#### Scenario: Where is my order

- **WHEN** a buyer asks where their order is
- **THEN** the agent answers from the buyer's TikTok Shop order with its status, and sends the order card

#### Scenario: A refund request

- **WHEN** a buyer asks for a refund
- **THEN** the agent says where the buyer starts it in TikTok, or hands the conversation to the team

### Requirement: The buyer sees that the AI answers
In a TikTok Shop conversation the agent's replies SHALL leave with TikTok's ROBOT sender role, and its first reply in a conversation SHALL carry the store's AI introduction. A person's reply SHALL leave with the customer service role.

#### Scenario: The agent's first reply

- **WHEN** the agent answers a buyer's first message in a TikTok Shop conversation
- **THEN** the reply is sent with the ROBOT role and introduces the agent as the store's AI assistant

#### Scenario: A person takes over

- **WHEN** a team member replies in the same conversation
- **THEN** the reply is sent with the customer service role

### Requirement: Tokens are refreshed and a disconnected shop stops
The helpdesk SHALL refresh a shop's access token before it expires. A revoked authorization, Disconnect or a deleted inbox SHALL stop the shop's inbox and erase its tokens; the conversations the AI agent holds in it SHALL be handed to the team.

#### Scenario: The seller revokes the app

- **WHEN** TikTok reports that the seller revoked the authorization
- **THEN** the inbox stops receiving and sending, its tokens are erased, and the settings page shows the shop as disconnected
