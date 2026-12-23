# social-comments

Behavior contract for this source revision.

The comments under the posts of a store's Facebook Page and of the Instagram account linked to it, as a section of the helpdesk where the team answers them.

### Requirement: The Comments section shows comments by post
The helpdesk SHALL show a Comments section when comments are on for a connected Facebook Page or Instagram account. It SHALL list posts, videos and ads with the number of new comments, SHALL mark the platform and an ad, SHALL open one conversation per commenter and post, and SHALL show the post's preview, link and product beside it. The reply box SHALL say that a reply there is public and SHALL name the comment it answers. A comments inbox SHALL have the members of its Page's inbox.

#### Scenario: A comment under an ad

- **WHEN** a person comments under an ad of a connected Page
- **THEN** the Comments section shows the post with an ad mark, and the commenter's conversation under it

#### Scenario: A team member is about to answer

- **WHEN** a team member opens a commenter's conversation
- **THEN** the reply box says "Public reply, everybody sees it", names the comment it answers, and offers only the actions the platform has

### Requirement: A comment is received once
The helpdesk SHALL accept a comment event only with a valid signature and SHALL hold a comment once, however often it is delivered and whether it came by webhook or by polling. It SHALL show the comment within 1 minute of a webhook and, where only polling reads it, within 15 minutes of its writing under a post active in the last 30 days. A comment written by the connected account SHALL never become an incoming comment. The comments of a Page SHALL go to one account of the installation only, whose connection the platform confirmed.

#### Scenario: A webhook and a poll bring the same comment

- **WHEN** a comment arrives by webhook and the next poll reads it again
- **THEN** the conversation holds it once

#### Scenario: A boosted post on Instagram

- **WHEN** Instagram notifies about one comment for the post and for its ad
- **THEN** one comment is shown, under the original post

#### Scenario: The store answers in the platform's own app

- **WHEN** the store replies to a commenter in the Instagram app
- **THEN** the reply is shown as the team's in that commenter's conversation

#### Scenario: Reading fails

- **WHEN** two polls of an account in a row fail, or the platform refuses the subscription to comments
- **THEN** the Comments section says that the account's comments are not being read, and since when

### Requirement: Only new comments open conversations
Only a comment written after comments were turned on for the account, and first read within a day of its writing, SHALL open a conversation. Older ones SHALL only be counted on their post's card.

#### Scenario: A store with old comments connects

- **WHEN** a Page with hundreds of comments of the last month is connected
- **THEN** no conversation is opened for them, and the next new comment opens one

### Requirement: Edits and deletions are followed
An edited comment SHALL show its new text and a mark. A comment its author deleted SHALL have its text erased from the comments table and the message; a comment the store deleted from the helpdesk SHALL keep its text with a deleted mark.

#### Scenario: The author deletes the comment

- **WHEN** the platform reports a comment as deleted, or two complete polls in a row no longer find it
- **THEN** the conversation shows "Comment deleted", and the text is gone from the helpdesk

### Requirement: The team acts only in the ways the platform has
The helpdesk SHALL offer a public reply, hide and show again, like, and deletion of a commenter's comment on Facebook and Instagram. An action the platform refuses SHALL be shown as failed with the platform's reason and SHALL be tried again on Retry, but never published twice. Deleting the store's published reply SHALL delete it on the platform first.

#### Scenario: A refused reply

- **WHEN** the platform refuses a public reply
- **THEN** the message is marked failed with the reason, and Retry sends it again

#### Scenario: The answer to a sent reply is lost

- **WHEN** a public reply was sent, the platform's answer did not come, and a team member presses Retry
- **THEN** the helpdesk first checks whether the reply is under the post, and publishes it only if it is not

### Requirement: Nothing automatic is published by accident
In a Comments conversation the helpdesk SHALL publish only what a person sent. Every other message, a greeting, an auto-resolve text, a survey or an automation rule's, SHALL NOT be published.

#### Scenario: Auto-resolve

- **WHEN** the account's auto-resolve message is written into a Comments conversation
- **THEN** nothing appears under the post, and the message is marked as not sent

### Requirement: One private message per comment, continued in the direct conversation
The helpdesk SHALL send at most one private message to a comment, only within the platform's 7 days, and SHALL check this before calling the platform. The message SHALL appear once in the store's direct inbox of that platform, the person's answer SHALL arrive in the same conversation, and the two conversations SHALL open each other.

#### Scenario: A product sent privately

- **WHEN** a private message with a product is sent to a comment on Instagram and the person answers it
- **THEN** both messages are in one conversation of the store's Instagram inbox, linked to the comment

#### Scenario: A second private message

- **WHEN** a team member tries to send another one to the same comment, or a Facebook comment is 8 days old
- **THEN** nothing is sent and the reason is shown

### Requirement: The product of a post is confirmed by a person
A team member SHALL be able to pick the product of a post from the store's catalogue, and the helpdesk SHALL offer it for private messages under that post only after a team member confirmed it. Price and stock SHALL come from the store's catalogue at the time of the message.

#### Scenario: A team member confirms a product

- **WHEN** a team member finds the product of a post in the store's catalogue and confirms it
- **THEN** the post's card shows the product, and the private message of a comment under that post offers it

### Requirement: A product link is built by code and counted
A product link SHALL be built by code from the product and SHALL carry the UTM marks of its platform and action.

#### Scenario: A buyer under a Facebook post

- **WHEN** a team member sends the confirmed product to a person who asked for it under a Facebook post
- **THEN** the person receives a private message with the product, its price and a link with the UTM marks

### Requirement: Meta's comment permissions are asked only where they can be granted
Until Meta grants the comment permissions to the app, the helpdesk SHALL ask them only from accounts on the installation's trial list, and SHALL connect every other store as before.

#### Scenario: A store outside the trial connects its Page

- **WHEN** a store that is not on the trial list connects its Facebook Page
- **THEN** Meta's window asks for the permissions of messages only

### Requirement: Comments can be switched off without touching messages
The helpdesk SHALL have a switch per platform for the installation. Switching a platform off SHALL stop receiving, polling and answering its comments, SHALL count the events it drops, and SHALL leave Messenger and Instagram messages running. Switching it on SHALL start it for Pages connected before, too.

#### Scenario: The switch is turned off

- **WHEN** the installation's switch for Facebook comments is turned off
- **THEN** no comment is received or answered there, and Messenger messages arrive and are answered as before

#### Scenario: The switch is turned on for a connected Page

- **WHEN** the switch is turned on and a Page was connected before it
- **THEN** its new comments arrive without connecting the Page again, if it granted the comment permissions
