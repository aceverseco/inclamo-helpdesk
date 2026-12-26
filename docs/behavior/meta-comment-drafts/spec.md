# meta-comment-drafts

Behavior contract for this source revision.

A public reply that the connected AI agent has prepared to a shopper's comment, and what a member of the team makes of it. The guide is [meta-comments.md](../../meta-comments.md); how the agent is asked is described in [meta-comment-agent](../meta-comment-agent/spec.md), the page in [meta-comment-workspace](../meta-comment-workspace/spec.md), and a reply that a person writes in [meta-comment-actions](../meta-comment-actions/spec.md).

The marker is the words the helpdesk ends a reply with that began as the agent's: "(AI assistant)", or the same in Ukrainian.

### Requirement: A draft names its audience and leaves only with a person's consent

The page SHALL show with a draft that the reply is public, from which account, the comment it answers, where it will really stand when that is another place, and the marker at its end. A member who works with the source SHALL be able to change the words, to publish or reject the draft, and to write a reply of their own instead. The words that stand on screen SHALL be published, with the marker after them, which nobody can take away; they SHALL be held to what every public reply is held to. A draft SHALL be published once: whoever approves it at the same time or later SHALL be shown what became of it. One that was rejected, or whose comment got another answer, SHALL NOT leave later. Neither publishing nor rejecting it nor an own reply SHALL change who answers the shopper. A published draft SHALL be shown with the name of who published it and as begun by the AI. A button that has just appeared under a draft SHALL count only after a moment for reading.

#### Scenario: Draft changed and published

- **WHEN** a member finds a draft among the drafts, reads whom it is for, changes its words and publishes it
- **THEN** the changed words stand under that comment with the marker, the page shows who published them and that the AI drafted them, and the thread is still the agent's

#### Scenario: Own words instead of the draft

- **WHEN** a member writes a reply of their own to a comment that has a draft, and rejects the draft to another shopper
- **THEN** only the own reply is published, without the marker, the other question goes on waiting, both threads are still the agent's, and neither draft can be published later

#### Scenario: Concurrent approval

- **WHEN** two members publish the same draft at the same moment
- **THEN** the reply stands under the post once, and both are shown it

### Requirement: A draft that no longer holds is not published

A draft SHALL end when the shopper writes something more, the comment is changed, hidden, deleted or answered, the publication gets another product or link, the thread changes hands, the agent is disconnected or the operator switches the AI off for comments of the account; where the question still waits and is the agent's, the agent SHALL be asked anew. The page SHALL then say that the draft can no longer be published, and SHALL keep the words a member has changed in it until that member discards them. When Meta refuses the reply or the access is missing, the draft SHALL stay with the words of the member and the reason, and MAY be published again. When Meta does not say whether it published the reply, the page SHALL say so, and nothing more SHALL be sent to that shopper before a look at the comments.

#### Scenario: Another link under a draft

- **WHEN** a member is changing a draft and a colleague chooses another link for the post
- **THEN** the draft cannot be published any more, its changed words stay until the member discards them, the agent is asked anew with the new link, and its new draft can be published

#### Scenario: Meta refuses the reply

- **WHEN** a member publishes a changed draft and Facebook refuses it
- **THEN** nothing is published, the draft stays with the member's words and the reason, and a later attempt publishes it once
