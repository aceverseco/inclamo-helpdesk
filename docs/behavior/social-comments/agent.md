# social-comments: the AI agent

Behavior contract for this source revision.

The AI agent in the store's comments: it proposes an action for a comment, and the helpdesk carries it out, keeps it as a draft for a person, or refuses it. The calls between the two are in [ai-connector.md](../../ai-connector.md) §5.6. Each scenario has a test in `e2e/tests/social-comments-agent.spec.mjs`, or a reason in `scripts/check-e2e-coverage.mjs`. The races and the limits of time and number are covered by the overlay's own specs (`custom/spec/requests/inclamo/comments/agent_*_spec.rb`, `custom/spec/requests/inclamo/comments/tiktok/agent_spec.rb`, `custom/spec/lib/inclamo/comments/agent/`).

### Requirement: The store decides whether the agent answers comments
The helpdesk SHALL have a switch "AI answers comments" per account, off until an administrator turns it on. Turning it on SHALL give the agent the account's comments inboxes, one made later included, beside the inboxes it has; turning it off SHALL take them back and give every conversation of comments that waits for the agent to the team at once. While it is off no conversation of comments SHALL be Pending.

#### Scenario: The switch is off

- **WHEN** a person comments and nobody turned the switch on
- **THEN** the conversation is open for the team, and the agent gets no turn

#### Scenario: The switch is turned off while comments wait

- **WHEN** an administrator turns the switch off while the agent has comments, and the AI service does not answer
- **THEN** the conversations are the team's at once, no automatic reply that waits is published, and the AI service is told later

#### Scenario: The switch is turned on twice

- **WHEN** an administrator turns the switch on again while the agent's inboxes are being changed
- **THEN** they are asked to try again, and the switch stays on with the comments the agent has

### Requirement: The helpdesk enforces the agent's mode in each category
The agent SHALL name the category and language of a comment, and the helpdesk SHALL carry its action out, keep it as a draft or refuse it by the account's mode for that category. By default spam, scams and abuse are hidden, praise is liked, a product is sent privately to a person who wants to buy, and public replies and private messages about an order are drafts. For a store that has set up the comments of a Page or an Instagram account, the kinds chosen there SHALL begin as every one of its setups says, and as drafts when they differ. A topic switched off for the store SHALL go to the team. A comment the agent named several categories SHALL be held to the strictest of them. An administrator SHALL change a mode, also for a reply that waits for its moment, and the helpdesk SHALL keep who did it and when.

#### Scenario: A person wants to buy

- **WHEN** a person writes that they want the item under an Instagram post whose product is confirmed
- **THEN** the product is sent to them privately at once, and the public line waits as a draft in an open conversation

#### Scenario: A draft waits for the team

- **WHEN** the agent answers a product question in public and the category's replies are drafts
- **THEN** nothing is published, and the team may send the draft, edit it or reject it

#### Scenario: No product is known

- **WHEN** a person asks "how much?" under a post without a confirmed product
- **THEN** the agent offers no product and the conversation is with the team

#### Scenario: A refused action under another name

- **WHEN** the agent proposes to hide a complaint, is refused, and proposes the same as abuse
- **THEN** it is refused again, the comment stays visible, and the conversation is with the team

#### Scenario: The mode changes while a reply waits

- **WHEN** an administrator takes automatic replies from a category while one of its replies waits for its moment
- **THEN** the reply is not published and the conversation is with the team

#### Scenario: The same action twice

- **WHEN** the agent proposes the same action for one comment again, or two calls bring it at once
- **THEN** it is done once, and both answers name it

### Requirement: The agent acts only by the helpdesk's decision
In a conversation of comments the ordinary calls of the agent (the protected reply, the store's orders, the proposals of order actions, cards) SHALL be refused and SHALL do nothing. The agent SHALL have no way to delete.

#### Scenario: The agent uses the ordinary reply call

- **WHEN** the agent posts a reply to a conversation of comments past the helpdesk's decision
- **THEN** the call is refused and nothing is published

### Requirement: A comment conversation shows who has it
A conversation SHALL be resolved when the agent finished with the comment and nothing waits, SHALL be open for the team while a draft waits, when nothing was done, or after a hand-over, and SHALL be resolved when the draft is sent or rejected. A new comment in a resolved conversation SHALL go to the agent again. A turn the agent never finishes SHALL end 10 minutes after its last call, and one it never began 40 minutes after the comment. When several comments of the person waited, the conversation SHALL be resolved only when something was done with each of them. A comment without words SHALL go to the team without a turn. An automatic reply that waits SHALL NOT be published once a person took the conversation, also when they resolved it again, or the comment was edited, or the conversation was deleted.

#### Scenario: Spam

- **WHEN** the agent hides a spam comment
- **THEN** the conversation is resolved and nothing is published

#### Scenario: Another comment during the turn

- **WHEN** the person writes again while the agent answers the first comment
- **THEN** the conversation stays with the agent, and the second comment has a turn of its own

#### Scenario: A comment comes out of order

- **WHEN** a comment reaches the helpdesk after a newer one of the same person was dealt with
- **THEN** the agent reads the older one, which waits, and not the newer one

#### Scenario: A person takes the conversation while a reply waits

- **WHEN** a person opens the conversation before an automatic reply's moment comes
- **THEN** the reply is not published

#### Scenario: The agent stops in the middle

- **WHEN** the agent acted on a comment and never said that its turn is over
- **THEN** ten minutes later the conversation is resolved or the team's, by the same rule as after a finished turn

### Requirement: A draft is decided once, by a member of the inbox
A member of the comments inbox SHALL send a draft as it is, send it edited or reject it, and only the first decision SHALL count. A draft SHALL go when its comment is deleted by its author or answered by somebody else, or its conversation is deleted, and SHALL NOT be sent while the comment is hidden. When the author deletes a comment, the notes the agent wrote since it came SHALL lose their words. A draft the platform refused SHALL NOT be lost. When a person sent one of its private drafts, the agent SHALL be told so once, whatever inbox the message went into.

#### Scenario: Two people send one draft

- **WHEN** two members send the same draft at the same moment
- **THEN** it is published once, and the second one hears that it is decided already

#### Scenario: A private draft is sent into an inbox the agent does not answer in

- **WHEN** a member sends the agent's private draft, and the person's direct conversation is in an inbox the agent is not connected to
- **THEN** the agent hears that its draft was sent, by which comment and in which conversation, without the words of the message

#### Scenario: The comment is deleted while its draft waits

- **WHEN** the author deletes the comment
- **THEN** the draft goes with its text, the agent's note about the comment loses its words, and a conversation with nothing else in it is resolved

#### Scenario: The conversation is deleted while a reply waits

- **WHEN** somebody deletes the conversation and the person comments again
- **THEN** nothing of the earlier draft or reply is published under the new comment

### Requirement: The Comments section shows the agent's work
The Comments section SHALL list the drafts that wait, each with its comment, what will happen and the words the helpdesk adds, and SHALL show under a comment the agent's drafts, what it did by itself and why it left the comment to the team, or that its note in the conversation says why. A draft that cannot be sent SHALL say why, and one longer than the platform takes, with the words the helpdesk adds, SHALL say by how much, where the platform's limit is known. A draft somebody else decided about SHALL stay on screen and say what became of it. The agent's settings SHALL be open to every member who may see the section, and SHALL be changed only by an administrator.

#### Scenario: A colleague was first

- **WHEN** a member changes a draft and sends it after a colleague rejected it
- **THEN** nothing is published, and the member reads that it is decided, by whom and how

#### Scenario: A member opens the settings

- **WHEN** a member who is no administrator opens the agent's settings
- **THEN** they read the switch, the modes, the turns used and what holds the agent back, and have nothing to press

### Requirement: Automatic public replies are earned and turned on by an administrator
The first 50 public replies of a category SHALL be drafts. When at least 95 % of a category's last 50 decided drafts were sent without an edit, counted per account, the helpdesk SHALL offer automatic public replies for that category. A rejected draft, and one a person answered in words of their own, SHALL count against it. Only an administrator SHALL turn them on.

#### Scenario: The category earned automatic replies

- **WHEN** 48 of a category's last 50 drafts were sent without an edit
- **THEN** the helpdesk offers automatic replies for it, and they stay off until an administrator turns them on

### Requirement: Complaints and threats go to the team
By default a complaint, a threat, a comment about a competitor and a comment in a language the store does not serve SHALL go to the team without a public reply by the agent. The agent SHALL NOT hide a complaint in any mode.

#### Scenario: An angry customer

- **WHEN** a person writes that their order never came and calls the store a disgrace
- **THEN** the comment stays visible, the agent publishes nothing, and the conversation is with the team

### Requirement: Personal data and orders stay out of public comments
A comment with personal data SHALL be answered privately and hidden after that; one hidden without a private message SHALL go to the team. An order question and personal data SHALL have no public answer of the agent in any mode.

#### Scenario: A phone number in a comment

- **WHEN** a person leaves their phone number under an Instagram post
- **THEN** they receive a private message, and the comment is hidden after it

#### Scenario: Where is my order

- **WHEN** a person asks about their order under a Facebook post
- **THEN** a private message that asks them to write there waits as a draft, and nothing about the order is public

### Requirement: Every public reply of the AI says so
The helpdesk SHALL end every public text that began as the agent's, a draft a person edited included, with an AI marker in the comment's language, and SHALL refuse such a text that holds a link, an email address, a phone number, an account name or an order number. The text SHALL be checked as it will be read: without markdown, in the digits of any script. The agent's private message SHALL open with the store's AI introduction. A reply a person typed SHALL carry no marker.

#### Scenario: An edited draft

- **WHEN** a team member changes the agent's draft and sends it
- **THEN** the published reply ends with "(AI assistant)" in its language

#### Scenario: The model wrote a link

- **WHEN** the agent's public text holds a web address
- **THEN** it is not published and the agent is told why

#### Scenario: Markdown in the text

- **WHEN** the agent's text ends with a stray code fence, or sets part of an order number in bold
- **THEN** the first is published with the marker at its end, and the second is refused

### Requirement: The agent keeps a pace
The helpdesk SHALL hold the agent to one public reply per comment and two per conversation, 20 an hour under one post, 60 an hour per Page or Instagram account and 30 per TikTok account, one private message to a person a day, and no public text repeated within 7 days. A comment above a limit SHALL wait for the team, and the helpdesk SHALL say so. Two public replies of an account SHALL be at least 20 seconds apart, the second one waiting, also when they leave late. No limit SHALL hold a person back.

#### Scenario: A viral post

- **WHEN** the agent has published 20 replies under one post within an hour and the next comment comes
- **THEN** no public AI reply is published, and the comment waits for the team

#### Scenario: Two comments at once

- **WHEN** two automatic public replies of one account are ready in the same second
- **THEN** both are published, 20 seconds apart

### Requirement: Comments do not use up the agent
The agent SHALL take at most 100 turns an hour and 500 a day on an account's comments; the comments above that SHALL go to the team without a turn, and the helpdesk SHALL say so. An administrator SHALL be able to let it go on.

#### Scenario: The day's turns are used up

- **WHEN** a store's comments took 500 turns of the agent within a day and another comment comes
- **THEN** it goes to the team without a turn, and the section says why

### Requirement: Public AI replies pause when a platform objects
A spam block from the platform, or three of the last 20 public AI replies that the platform kept from the public, SHALL pause public AI replies on that Page or account for a day and SHALL tell the store. The agent's other actions SHALL go on. A reply the platform shows after all SHALL count no more. An administrator SHALL be able to end the pause.

#### Scenario: The platform calls a reply spam

- **WHEN** the platform refuses an action of a Page as spam
- **THEN** public AI replies on that Page stop for a day, a reply that waited is not published, and the store sees the reason

#### Scenario: TikTok does not show the replies

- **WHEN** three of the last 20 public AI replies of a TikTok account are not public 15 minutes after TikTok took them
- **THEN** the next public AI reply there is refused and its comment goes to the team, a reply that waited is not published, and the store sees the reason

### Requirement: The agent does on TikTok only what TikTok has
Under a TikTok video the agent SHALL be offered no private message. The helpdesk SHALL tell it where the store's products are bought, the basket on the video or Shop in the profile, as an administrator chose for that account, and SHALL refuse a public text that is longer than TikTok takes together with its AI marker before anything is published.

#### Scenario: A person wants to buy under a TikTok video

- **WHEN** the agent answers a person who wants to buy under a TikTok video
- **THEN** it is told where to buy and that a private message cannot be sent, and its public reply waits as a draft

#### Scenario: The marker makes the text too long

- **WHEN** the agent's text, or a draft a person edited, fits into TikTok's 1,200 characters only without the AI marker
- **THEN** it is refused as too long, and nothing is published

#### Scenario: An order question under a TikTok video

- **WHEN** a person asks about their order under a TikTok video
- **THEN** no private message is offered or drafted, nothing about the order is public, and the conversation is with the team
