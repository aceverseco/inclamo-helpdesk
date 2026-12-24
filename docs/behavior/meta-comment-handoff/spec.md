# meta-comment-handoff

Behavior contract for this source revision.

Who answers a shopper's comments under a post: the connected AI agent, the team, or one member who took them over. The guide is [meta-comments.md](../../meta-comments.md); how the agent is asked is described in [meta-comment-agent](../meta-comment-agent/spec.md), the page in [meta-comment-workspace](../meta-comment-workspace/spec.md). Private conversations have an owner of their own, described in [ai-reply-ownership](../ai-reply-ownership/spec.md).

A thread is what one shopper wrote under one post or Reel, with what the store answered.

### Requirement: Explicit transfer controls ownership

In an account with an AI agent a thread SHALL be the agent's until a member takes it over or it is handed to the team, and the page SHALL say whose it is. An own reply, publishing a draft and rejecting one SHALL leave it with its owner. Every member who works with the source SHALL be able to take a thread over, also from a colleague, and to return it to the agent. A change of the owner SHALL end for good whatever the agent has prepared there and not sent, and a member SHALL be asked first when that would lose a draft or a reply that waits; a reply that is at Meta already cannot be called back. While a thread is not the agent's, the agent SHALL NOT be asked about it. When it is returned with a question that waits, the agent SHALL be asked anew.

#### Scenario: One-time intervention

- **WHEN** a member answers a question by hand while the agent is thinking about it, without taking the thread over, and the shopper then asks something else
- **THEN** the agent's late reply is refused, the thread is still the agent's, and it is asked about the new question alone and told what the member answered

#### Scenario: Takeover of a waiting reply

- **WHEN** a member takes over a thread whose reply waits to be sent by itself, and returns it to the agent
- **THEN** that reply is never published, not even when its time has come and not by a person, and the agent is asked anew and its new reply goes

### Requirement: Only human work reaches the team

What the settings leave to people, what the agent hands over or calls urgent, and what it could not or may not answer SHALL be handed to the team, and the thread SHALL say why. Among the threads handed to the team SHALL be those that are not the agent's and still wait for an answer, and no others; an answer SHALL take a thread out of them. A complaint, and what the agent calls urgent, SHALL be marked as urgent as long as it waits. A thread SHALL be neither a conversation nor a contact, and SHALL start no SLA timer. What the agent has left without a reply, such as spam, SHALL NOT be handed to anybody, and the thread SHALL say that it was left and why.

#### Scenario: Urgent complaint

- **WHEN** the agent takes a comment for a complaint and sends a reply with that, while another shopper's question is still the agent's
- **THEN** nothing is published, the complaint alone is handed to the team as urgent, with the reason, no conversation and no timer appears, and once a member has answered it is no longer among what is handed over

#### Scenario: Spam

- **WHEN** the agent takes a comment for spam and sends a reply with that
- **THEN** nothing is published and nobody is given the thread, and whoever opens it reads that the AI has left it as spam
