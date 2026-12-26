# meta-comment-dispatch

Behavior contract for this source revision.

Public replies the connected AI agent may send by itself, to the kinds of comments an administrator chose for that. The guide is [meta-comments.md](../../meta-comments.md); how the agent is asked and what its texts are held to is described in [meta-comment-agent](../meta-comment-agent/spec.md), and replies that wait for a person in [meta-comment-drafts](../meta-comment-drafts/spec.md).

### Requirement: Temporary limits preserve work

A reply SHALL go by itself only when the store bears out every word it has of a price or the stock and every number in it, it speaks of no reduction and no gift, and it is in English, Ukrainian or Russian; any other SHALL be a draft. Such replies SHALL leave one after the other within limits that the operator sets for the whole installation, and that no account sees or changes: how many in an hour under one post and in one account, how far apart in one account, and how many questions the agent is asked in an hour and in a day. While any of these numbers is missing nothing SHALL leave by itself, and the replies SHALL wait and say so. A reply that has to wait for a limit, for Meta's own, or for Meta to answer at all SHALL keep its place, SHALL say what it waits for and, when that is known, until when, and SHALL go by itself later, once, with no approval and without becoming a draft. A member MAY reject it meanwhile, answer in their own words or take the thread over. What a person publishes SHALL NOT wait for these limits and SHALL NOT count in them.

#### Scenario: Two replies at once

- **WHEN** an administrator has let the AI answer questions about products by itself, and two shoppers ask at once where one reply may go at a time
- **THEN** the first reply goes, the second waits with the reason and the time, and then goes by itself once, shown as the AI agent's

### Requirement: Eligibility is checked at dispatch

At the moment of sending, everything SHALL be looked at again: that the comment is there, visible and unanswered, that no other one of the shopper waits, that the thread has been the agent's all the time, that the publication has the same product or link, that the store still says what the reply says, that the AI may still answer comments of the account and such comments by itself, and that Meta lets the store reply. A reply that no longer holds SHALL NOT be sent; when Meta refuses it, it SHALL be a draft with the reason. A reply of which Meta did not say whether it was published SHALL NOT be sent again: the next look at the comments SHALL settle it, the agent SHALL NOT be asked about that shopper by itself before, and when the look does not find the reply, the thread SHALL go to the team.

#### Scenario: Work changes while waiting

- **WHEN** of four replies that wait one loses its comment, another its thread to a member and a third the permission of its Page, and the fourth still holds
- **THEN** only the fourth is published, the first comment is shown as deleted, the second thread as the member's, and the third reply is a draft that says what is missing and can be published by a person once the permission is back

#### Scenario: Unknown outcome

- **WHEN** Meta publishes such a reply and the connection ends before it says so
- **THEN** no second one is sent, and a look at the comments finds the first and shows it as the AI agent's
