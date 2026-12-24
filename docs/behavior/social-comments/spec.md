# social-comments

Behavior contract for this source revision.

The comments under the posts of a store's Facebook Page, of the Instagram account linked to it and of its TikTok account, as a section of the helpdesk where the team answers them. What is asked of every platform holds for TikTok too, except where its own requirements below say otherwise.

### Requirement: The Comments section shows comments by post
The helpdesk SHALL show a Comments section when the comments of a Facebook Page or Instagram account are set up ([meta-comment-access](../meta-comment-access/spec.md)). It SHALL list posts, videos and ads with the number of new comments, SHALL mark the platform and an ad, SHALL open one conversation per commenter and post, and SHALL show the post's preview, link and product beside it. The reply box SHALL say that a reply there is public and SHALL name the comment it answers. A comments inbox SHALL have the members of its Page's inbox.

#### Scenario: A comment under an ad

- **WHEN** a person comments under an ad of a connected Page
- **THEN** the Comments section shows the post with an ad mark, and the commenter's conversation under it

#### Scenario: A team member is about to answer

- **WHEN** a team member opens a commenter's conversation
- **THEN** the reply box says "Public reply, everybody sees it", names the comment it answers, and offers only the actions the platform has

### Requirement: A comment is received once
The helpdesk SHALL accept a comment event only with a valid signature and SHALL hold a comment once, however often it is delivered and whether it came by webhook or by polling. It SHALL show the comment within 1 minute of a webhook and, where only polling reads it, within 15 minutes of its writing under a post active in the last 30 days. A comment written by the connected account SHALL never become an incoming comment. The comments of a Page SHALL go to one account of the installation only, the first that has set them up; another that has set the same Page up SHALL be told so and SHALL receive those written after the first removed the Page.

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
Only a comment written after comments were set up for the source, and first read within a day of its writing, SHALL open a conversation. Older ones SHALL only be counted on their post's card.

#### Scenario: A store with old comments connects

- **WHEN** a Page with hundreds of comments of the last month is connected
- **THEN** no conversation is opened for them, and the next new comment opens one

### Requirement: Edits and deletions are followed
An edited comment SHALL show its new text and a mark. A comment its author deleted SHALL have its text erased from the comments table and the message; a comment the store deleted from the helpdesk SHALL keep its text with a deleted mark. Deleting a contact SHALL delete the text and the author of their comments, also when the person commented before they wrote to the Page and so is two contacts, and deleting a direct conversation the text of the private message to a comment written into it.

#### Scenario: The author deletes the comment

- **WHEN** the platform reports a comment as deleted, or two complete polls in a row no longer find it
- **THEN** the conversation shows "Comment deleted", and the text is gone from the helpdesk

### Requirement: The team acts only in the ways the platform has
The helpdesk SHALL offer a public reply, hide and show again, like, and deletion of a commenter's comment on Facebook and Instagram; it SHALL NOT offer the like on Instagram while it does not ask Meta for the permission it needs. An action the platform refuses SHALL be shown as failed with the platform's reason and SHALL be tried again on Retry, but never published twice. Deleting the store's published reply SHALL delete it on the platform first.

#### Scenario: A refused reply

- **WHEN** the platform refuses a public reply
- **THEN** the message is marked failed with the reason, and Retry sends it again

#### Scenario: The answer to a sent reply is lost

- **WHEN** a public reply was sent, the platform's answer did not come, and a team member presses Retry
- **THEN** the helpdesk first checks whether the reply is under the post, and publishes it only if it is not

### Requirement: Nothing automatic is published by accident
In a Comments conversation the helpdesk SHALL publish only what a person sent, or what it decided for the store's AI agent ([agent.md](agent.md)). Every other message, a greeting, an auto-resolve text, a survey or an automation rule's, SHALL NOT be published.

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
A team member SHALL be able to pick the product of a post from the store's catalogue, and the helpdesk SHALL offer it for private messages under that post only after a team member confirmed it. The choice SHALL be the one the publication has on the page of published posts ([meta-post-bindings](../meta-post-bindings/spec.md)), and one made by somebody else meanwhile SHALL be shown, not overwritten. Price and stock SHALL come from the store's catalogue at the time of the message.

#### Scenario: A team member confirms a product

- **WHEN** a team member finds the product of a post in the store's catalogue and confirms it
- **THEN** the post's card shows the product, and the private message of a comment under that post offers it

### Requirement: A product link is built by code and counted
A product link SHALL be built by code from the product and SHALL carry the UTM marks of its platform and action.

#### Scenario: A buyer under a Facebook post

- **WHEN** a team member sends the confirmed product to a person who asked for it under a Facebook post
- **THEN** the person receives a private message with the product, its price and a link with the UTM marks

### Requirement: Comments can be switched off without touching messages
The installation SHALL name the accounts that may use the comments of Facebook and Instagram, and SHALL have a switch and a list for those of TikTok. Taking an account out SHALL stop receiving, polling and answering its comments, SHALL count the events it drops, and SHALL leave Messenger and Instagram messages running. Naming it again SHALL start the sources it has set up anew. While an account is suspended, as after its store removed the app, the helpdesk SHALL receive and read no comments for it, and SHALL start anew once it is active again.

#### Scenario: The switch is turned off

- **WHEN** an account is taken out of the installation's list for Facebook and Instagram comments
- **THEN** no comment is received or answered there, and Messenger messages arrive and are answered as before

#### Scenario: The switch is turned on again

- **WHEN** an account whose Page is set up is named in the list again
- **THEN** the comments written from then on arrive, without a new setup

### Requirement: A TikTok account is connected by its owner
The helpdesk SHALL offer an administrator to connect a TikTok account in the Comments section where the installation has TikTok's app, and SHALL offer and receive nothing of TikTok without it. The account SHALL be connected only through TikTok's own page, only in the browser that asked and once per attempt, and only when its owner allowed everything the section needs. A TikTok account SHALL belong to one account of the installation. Its comments SHALL have an inbox whose first members are the administrators. The helpdesk SHALL take an administrator's disconnection also while TikTok's comments are switched off.

#### Scenario: An administrator connects a TikTok account

- **WHEN** an administrator presses Connect a TikTok account and the owner allows the app on TikTok's page
- **THEN** the section says that the account is connected, and the next comment under one of its videos opens a conversation in the account's own inbox of comments

#### Scenario: A TikTok account of another store

- **WHEN** an administrator connects a TikTok account that another account of the installation has connected
- **THEN** nothing is connected, the reason is shown, and the first one's comments go on

#### Scenario: An administrator disconnects a TikTok account

- **WHEN** an administrator disconnects the TikTok account
- **THEN** its tokens are erased and given back to TikTok, nothing more is received or answered for it, and its conversations stay

### Requirement: A TikTok account's tokens are renewed, and an ended authorization stops it
The helpdesk SHALL keep a TikTok account's tokens sealed, SHALL renew them before they run out, once however many processes try, and SHALL NOT end an account because TikTok did not answer, because the installation's own app settings are wrong, or once its owner has signed in anew. When TikTok no longer takes the authorization, the account SHALL stop, and the section SHALL say why and since when.

#### Scenario: The owner takes the access back

- **WHEN** the owner of the TikTok account takes the app's access back in TikTok
- **THEN** the section says that TikTok no longer accepts the account's sign-in, and since when, and a new sign-in goes on in the same inbox

### Requirement: TikTok's events are taken only with its signature, once
The helpdesk SHALL take an event of TikTok only with a valid signature that is at most five minutes old, and once. It SHALL ask TikTok who wrote a new comment, and SHALL follow a comment that is hidden, visible to friends only, public again or deleted, in the order in which it happened.

#### Scenario: A comment is hidden in TikTok

- **WHEN** TikTok reports that a comment was hidden or made visible to friends only, and an older event about it comes afterwards
- **THEN** the comment is shown as hidden

### Requirement: The helpdesk stays inside TikTok's limits
The helpdesk SHALL read the posts of the last 30 days of a TikTok account every 10 minutes beside the events. It SHALL NOT make more than 40 calls a minute for one account and endpoint, or 600 for the installation's app, SHALL leave room in them for what people do, and SHALL NOT hold up other work of the helpdesk while a reading waits for them.

#### Scenario: A comment no event told of

- **WHEN** a comment is written under a TikTok video and no event about it arrives
- **THEN** the next reading opens the commenter's conversation

### Requirement: The team acts on TikTok only as TikTok allows
Under a TikTok video the helpdesk SHALL offer a public reply of at most 1,200 characters, hide and show again, like, and the deletion of the store's own reply. It SHALL offer neither the deletion of a commenter's comment nor a private message.

#### Scenario: A comment under a TikTok video

- **WHEN** a team member opens a commenter's conversation under a TikTok video
- **THEN** a public reply, hiding and a like are offered, deletion is refused with its reason, and no private message is offered

#### Scenario: A reply that is too long for TikTok

- **WHEN** a team member sends a reply of more than 1,200 characters
- **THEN** nothing is published, and the message is marked as not sent with the reason

### Requirement: A reply TikTok does not show is shown as such
A reply that TikTok took and did not make public within 15 minutes SHALL be marked as hidden, with a line in the conversation that says why. The mark SHALL go when TikTok shows the reply.

#### Scenario: TikTok takes a reply for spam

- **WHEN** a public reply was sent and TikTok has not reported it public 15 minutes later
- **THEN** the reply is shown as hidden, and the conversation says that TikTok does not show it to others
