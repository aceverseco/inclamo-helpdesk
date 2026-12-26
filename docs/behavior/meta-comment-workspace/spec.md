# meta-comment-workspace

Behavior contract for this source revision.

The Comments page: where the team reads what shoppers wrote under posts and Reels, chooses the comment to answer and gives a post its product or link. The guide is [meta-comments.md](../../meta-comments.md); how comments come in is described in [meta-comment-intake](../meta-comment-intake/spec.md), what can be done with one in [meta-comment-actions](../meta-comment-actions/spec.md), and the AI agent's part in [meta-comment-drafts](../meta-comment-drafts/spec.md) and [meta-comment-handoff](../meta-comment-handoff/spec.md).

A thread is what one shopper wrote under one post or Reel, with what the store answered.

### Requirement: A comment workspace preserves the selected target

In an account the installation offers comments to, administrators and agents SHALL reach the Comments page from the navigation and SHALL see there the threads of the sources they may see, newest first: an administrator of every Page of the account, an agent of those whose inboxes they work in. Every other thread, comment or source SHALL be answered as one that does not exist, at the moment of each request. The list SHALL be searched by name, comment and caption, and filtered by source and by all, needs reply, answered and hidden, in an account whose comments an AI agent answers also by drafts and by what is handed to the team, with the number of threads beside each. A thread SHALL show the shopper, the account, the network, the time, the post with its caption, preview and link to the original, and every comment with what it answers and its own reply, hide or show, and delete; where a comment answers one that is not in the thread, it SHALL say so. The comment a reply is for SHALL be marked and named beside the text; the latest one that waits SHALL be offered first. Text that was not sent SHALL NOT move to another comment, thread or page without a question. The list SHALL follow the helpdesk as far as it is shown: a thread that no longer belongs under the filter, or whose source the member has lost, SHALL leave it. When Meta does not give the comments of a source, the list SHALL say so and keep the comments it has. A narrow screen SHALL show the list or the thread, and coming back SHALL keep the filter and the search.

#### Scenario: Two questions together

- **WHEN** a shopper asks about price and size under one post, and a member finds the thread by search among those that need a reply, chooses the earlier question on a phone and answers it
- **THEN** both questions are in one thread, the reply stands under the earlier one at Meta, and the member comes back to the same list with the same filter and search

#### Scenario: Changing a target

- **WHEN** a member with an unsent reply chooses another comment, another shopper or another page
- **THEN** a question comes first, a no keeps the text and the comment it is for, a yes discards the text, and nothing is sent

#### Scenario: Comments of another inbox

- **WHEN** a member asks for the comments of an inbox they do not work in, or was taken out of the inbox while a thread is open
- **THEN** the list does not hold them, every request about them is answered as if they did not exist, the open thread says that it is no longer available and keeps the text being written in it, and nothing is done at Meta

### Requirement: An unbound post prompts staff once per publication

A thread SHALL show the product or link chosen for its publication or, where there is none, an offer to add one, which opens the same editor as the gallery of posts. The choice belongs to the publication: it SHALL show in every thread under it and in the gallery, and a new one SHALL replace it everywhere. Saving a choice SHALL send nothing, and the questions under the post SHALL go on waiting; where an AI agent is at them or has prepared a reply that is not sent, it is asked about them anew, and what comes of that is a draft.

#### Scenario: First question arrives early

- **WHEN** a shopper asks the price under a post without a product and a member chooses one from the thread
- **THEN** the same product appears in another shopper's thread under that post and in the gallery, nothing is sent, and the questions still wait

#### Scenario: A link replaces a product

- **WHEN** a member saves a link in the gallery for a post that had a product and opens the thread again
- **THEN** the thread shows the link and no longer the product
