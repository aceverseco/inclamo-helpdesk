# meta-comment-actions

Behavior contract for this source revision.

What a member of the team does in public with one comment of a shopper: a reply everyone sees, hiding, showing again and deleting. The guide is [meta-comments.md](../../meta-comments.md); the page is described in [meta-comment-workspace](../meta-comment-workspace/spec.md).

### Requirement: A public reply identifies its true audience

Before a reply is sent the page SHALL say that it is public, from which account, under which comment, and where it will really stand when that is another place: Instagram takes replies under first-level comments only, so a reply to an answer stands beside it and begins with the name of whom it answers. The account SHALL be the one that publishes the reply: on Instagram the Instagram account by the name Meta gave with its posts, and the Page it is linked to only as long as that name is not known. The age of a comment SHALL NOT keep a public reply back. Every action SHALL be checked against the access Meta gives at that moment and against the member's right to the inbox; when either is missing, nothing SHALL be sent, in public or in private messages, the text SHALL stay and the page SHALL say what to do. The same press of the button SHALL publish one reply however often it arrives. When the store has written in the thread since the member last saw it, the reply SHALL NOT be sent: the page SHALL show what was written and keep the text, which MAY then be sent again. When Meta does not say whether it published a reply, the page SHALL say that it may have, and SHALL NOT send another before a look at the comments; a reply found there SHALL be kept as sent. A refresh in which the comments were not read is no such look, and the page SHALL say so. Before one more is sent, the helpdesk SHALL look for the first at Meta itself, and SHALL refuse while Meta does not show the place. When the helpdesk itself gives no answer, the same text MAY be sent again at once, as the same reply, and any other SHALL wait for the look.

#### Scenario: Nested target on a restricted source

- **WHEN** a member answers a comment that stands under another shopper's on Instagram
- **THEN** the page tells the Instagram account by its own name, the audience, the comment and the actual place before anything is sent, and the reply stands under the first comment, begins with the shopper's name and is shown as public with the name of who sent it

#### Scenario: Revocation while editing

- **WHEN** Facebook takes the permission to answer away while a reply is being written
- **THEN** the member is told so with the text kept, nothing is sent in public or in private messages, and the same text goes out once the access is renewed

#### Scenario: Meta does not say whether the reply was published

- **WHEN** Meta publishes a reply and the connection ends before it says so
- **THEN** the member is told that it may be out and cannot send it again before a refresh, which finds the reply, and it stands under the post once

### Requirement: Public content stays separate from private data

A public reply SHALL be the text the member wrote. The helpdesk SHALL refuse a text with a variable, before anything is filled in, and one with an email address, a phone number or the number of an order; web links, names of accounts, prices, sizes and dates SHALL pass. A refusal SHALL name the reason and keep the text. Greetings, working hours, satisfaction surveys and automations of the inbox SHALL NOT publish anything under a post.

#### Scenario: Order macro at closing time

- **WHEN** a member puts the text of a macro with the customer's email and an order number under a post, or writes such details out, while the inbox greets, is closed and asks for ratings
- **THEN** each of them is refused with its reason before anything is filled in, a text without them is published as it was written, and no greeting or other automatic message follows it

### Requirement: Moderation targets a single comment

A member SHALL be able to hide one comment, to show it again and, after a confirmation that says it cannot be undone, to delete it at Meta. Only that comment SHALL change, except that Instagram deletes the replies under a comment with it, those of other shoppers too, which the confirmation SHALL say. The page SHALL show the result only once Meta has confirmed it, and otherwise the refusal beside the comment. The page SHALL NOT offer to answer a comment that is hidden or deleted, and a deleted one SHALL be refused; on Instagram no reply SHALL be sent under a hidden first comment, and the page SHALL say so; the text written for it SHALL stay until the member discards it.

#### Scenario: Hide and restore

- **WHEN** a member hides one of two comments of a shopper and then shows it again
- **THEN** the other stays visible all along, the thread is among the hidden ones only in between, and nobody is answered by it

#### Scenario: Delete refused

- **WHEN** a member confirms the deletion of a comment and Facebook refuses it
- **THEN** the comment stays with the refusal beside it, and it is shown as deleted only after a deletion that Facebook has carried out

#### Scenario: Comment deleted while the reply was written

- **WHEN** a shopper deletes the comment before the reply to it is sent
- **THEN** nothing is published, the comment is shown as deleted, and the text stays until the member discards it to answer another comment
