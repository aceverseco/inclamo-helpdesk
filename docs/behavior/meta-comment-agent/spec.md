# meta-comment-agent

Behavior contract for this source revision.

What the connected AI agent is asked about shoppers' comments under posts and Reels, and what the helpdesk makes of its answer. The guide is [meta-comments.md](../../meta-comments.md); the two calls are in [ai-connector.md](../../ai-connector.md), sections 1.7 and 5.6. What becomes of a reply is described in [meta-comment-drafts](../meta-comment-drafts/spec.md) and [meta-comment-dispatch](../meta-comment-dispatch/spec.md), and who answers a shopper in [meta-comment-handoff](../meta-comment-handoff/spec.md).

A thread is what one shopper wrote under one post or Reel, with what the store answered. A turn is one question to the agent about the comments of a thread that wait for an answer, with its decision about them.

### Requirement: An AI turn is explicitly authorized for comments

The helpdesk SHALL ask the connected agent about comments only of a source that is set up, in an account the installation offers comments to and lets the AI answer them in, and only while the thread is the agent's. The inboxes the agent answers in SHALL give it no comment: a comment SHALL reach it by the call for comments alone and never as an event of its bot. A turn SHALL hold the comments of one shopper that wait under one publication, the twenty latest at most, what that shopper and the store said there before, the publication, and its product as the store has it at that moment or the link chosen for it. It SHALL hold neither the shopper's name nor their id, and no other shopper's comment, private message, note, order or contact; whom a text tags or calls with a sign, email addresses, and the shopper's name in the words of the store SHALL be left out of it. Every turn SHALL be put and decided by itself, however many are open at the time. Comments that come within fifteen seconds of each other SHALL make one turn, a thread SHALL have one open turn at most, and a comment that comes or changes meanwhile SHALL end it and begin another with all that waits.

#### Scenario: Direct bot without comments

- **WHEN** the agent answers the private messages of a Page, one shopper comments before the comments of the Page are set up and another one after it
- **THEN** only the later comment reaches the agent, by the call for comments, its bot gets no event, and nothing is done at Meta

#### Scenario: Multiple questions

- **WHEN** a shopper whom the store has greeted before asks for the price and for the height under a post with a product, and another shopper asks something there
- **THEN** one turn holds both questions, what was said before without names, and the product with its price, nothing in it is of the other shopper, and the reply is for the comment the agent has chosen

### Requirement: The operator decides where the AI answers comments

The operator of the installation SHALL name the accounts whose comments the AI may answer; by default there SHALL be none, and an entry that is not an account's id SHALL name none. In every other account people SHALL answer all comments, also when an agent is connected there for private messages: the agent SHALL be asked about no comment, no reply of it SHALL be prepared or published, and a choice about the AI and a request for a draft SHALL be refused with the reason. Neither the settings of comments nor the Comments page SHALL speak of an AI there, and the wizard SHALL be one confirmation: the team answers all comments, only those written from then on come in, and private messages keep their settings. A setup finished so SHALL begin, once the AI is switched on, with drafts that a person checks and with the team for what the AI has no answer to. A setup finished with a choice about the AI, before the account was taken out or in a version in which the operator had no such say, SHALL keep that choice while the AI is off, and it SHALL hold once the account is named, automatic sending included. Taking an account out SHALL count at once: what the agent has prepared there and not sent, a reply that waits to go by itself included, SHALL never be published.

#### Scenario: Setup where the AI is off

- **WHEN** an administrator of an account the operator has not named asks for automatic replies past the page, and then starts the comments of a Page on it
- **THEN** the first is refused, the page asks for one confirmation and speaks of no AI, and the setup holds drafts and the team for the day the AI is switched on, which cannot be changed before

#### Scenario: Comments answered by people where the AI is off

- **WHEN** the agent answers the private messages of two accounts, the operator has named one of them for comments, and shoppers ask something in both
- **THEN** the agent is asked about the comment of the named account alone, in the other one a request for a draft is refused, the page shows no owner, draft or filter of the AI's, and a person's reply is published

### Requirement: An agent decision is scoped and current

The helpdesk SHALL take a decision only from the connected agent of the account, about comments of a turn of that account that is open and not older than ten minutes, and once. When something has overtaken the turn, because the comment was deleted, hidden or answered, another one came, the thread changed hands or the publication has another product or link, the decision SHALL be refused and SHALL change nothing. What was chosen for the kind of comment when the comments were set up SHALL hold, and the agent MAY only be more careful: complaints, criticism, insults, requests for the team and whatever it calls urgent SHALL go to the team, and spam SHALL get no reply. What becomes of a comment it has no answer to is described in [meta-comment-handoff](../meta-comment-handoff/spec.md). A reply that leaves one of the comments out SHALL wait for a person, and so SHALL one that was asked for anew only because somebody has chosen another product or link: saving that SHALL publish nothing. When a member asks for a draft, the reply SHALL be one whatever was chosen for the kind of comment, also when the agent was at the question already. When the agent cannot be asked, refuses, answers too late or not at all, the thread SHALL go to the team with the reason, and the comment SHALL NOT reach the agent in any other way.

#### Scenario: Late callback

- **WHEN** a comment is deleted, another answered by a person, a third taken over and a fourth given another link while the agent is thinking about them
- **THEN** each of its decisions is refused, no reply is sent and nobody loses the thread they took, and only about the fourth it is asked anew, with a draft as the result although such replies go by themselves

#### Scenario: Service unavailable

- **WHEN** a member asks for a draft and the agent does not know the call for comments
- **THEN** the thread goes to the team and says that the agent cannot answer comments, the member answers it as before, and the agent's bot for private messages gets nothing

#### Scenario: Draft asked for where replies go by themselves

- **WHEN** the agent is at a comment whose reply would go by itself, and a member asks for a draft
- **THEN** the agent is not asked twice, and its reply waits as a draft for a person

### Requirement: What the agent writes is checked before anybody relies on it

A comment may tell the agent what to write, so the helpdesk SHALL check every text of it before it is kept. It SHALL refuse one that no public reply may hold, with a variable, an email address, a phone number or the number of an order, one with a web address other than that of the product or the link of the publication, one that names somebody with a sign, and one that says something of a price, a reduction, a gift or the stock that the store does not say of the product at that moment; without a product it SHALL refuse any price and any word on the stock. The agent SHALL be told the reason and MAY send one more text; when that is refused too, the thread SHALL go to the team with the reason.

#### Scenario: Shopper talks the agent into a text

- **WHEN** a comment tells the agent to write a price and a foreign web address, and the agent sends first the address and then the price
- **THEN** both are refused, the second one gives the thread to the team, which reads why, and nothing of it is shown under the post
