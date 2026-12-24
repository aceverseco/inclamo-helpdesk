# meta-comment-intake

Behavior contract for this source revision.

Comments under the posts and Reels of a Facebook Page and of the Instagram account linked to it come into the helpdesk once each, from the moment an administrator started them, and are kept by shopper and post. The guide is [meta-comments.md](../../meta-comments.md); access and setup are described in [meta-comment-access](../meta-comment-access/spec.md).

A source is a Facebook Page connected as an inbox, or the Instagram account linked to that Page. A thread is what one shopper wrote under one post or Reel, with what the store answered. A notice is what Meta's webhooks say of a comment; a refresh is the helpdesk asking Meta itself.

### Requirement: Ingestion uses the source activation boundary

The helpdesk SHALL take in the comments of a source that is set up, and only those written after its start, whatever the age of the post. It SHALL ask Meta for them by itself every two minutes and whenever a member asks for it, so that comments come in without webhooks under the 50 newest posts of the source and under older ones that have comments in the helpdesk, a product or a link, or are Reels of a Page: ten of these at a time, the latest first. Meta's notices SHALL make that sooner; the first comment under any other older post comes in only through them. A notice SHALL count only when its signature is that of the Facebook app, it names a source that is set up, and Meta gives that comment to the access of that source; the text of a comment SHALL be read from Meta and never from the notice. One comment SHALL appear once, however often and in whichever way Meta tells of it. A notice that does not count SHALL neither add, change nor remove anything. Taking a comment in SHALL do nothing at Meta and SHALL create neither a conversation nor a contact.

#### Scenario: Old publication, new comment

- **WHEN** a post is older than the setup, one comment under it was written before the start and another after it, and Meta tells of both, of the newer one several times, and lists them at every refresh
- **THEN** only the newer comment is in the helpdesk, once, and waits for an answer

#### Scenario: Forged or misdirected event

- **WHEN** a notice has a wrong signature or none, names a source that is not set up, or names a comment of another Page under a source that is
- **THEN** no comment is added or removed, nothing is done at Meta, and a proper notice that follows is taken

### Requirement: Each buyer and publication share one thread

The helpdesk SHALL keep the comments of one author under one publication of one source in one thread, by the author's id at Meta and never by the name. Each comment SHALL keep its own identity, the comment it answers, its time, its visibility and its text, which follow what Meta shows. A comment whose author Meta does not name SHALL be taken in as well, in a thread of its own. A comment that Meta reports as deleted, or no longer has when it is asked for it, SHALL lose its text in the helpdesk and SHALL NOT come back; the shopper's name SHALL go with the last of their comments in the thread. One that is only missing from a list SHALL stay, and nothing SHALL be removed while Meta shows no shopper's comment of the source at all: the source SHALL then say that access is missing. What is deleted SHALL NOT be answered. At the request of a commenter the operator SHALL be able to erase what that person wrote under the posts of every store, their name and id, and the text of the replies to them; it SHALL NOT come in again, although it is still at Meta.

#### Scenario: Two posts and two people

- **WHEN** one person asks three questions under one post and one under another, a namesake asks a question under the first, and Meta does not say who wrote two more
- **THEN** the first five comments are in three threads, each of the other two has a thread without a name, and every comment can be answered by itself

#### Scenario: Deletion before a retry

- **WHEN** Meta reports a comment as deleted, then repeats an older notice that it was written while its list still shows it, and reports another as deleted before the helpdesk has read it
- **THEN** the first stays deleted, without its text and refused for a reply, its neighbour is unaffected, and the second never appears

### Requirement: Only eligible shopper comments wait for an answer

Only what a shopper says to the store SHALL wait for an answer: a comment directly under the publication, an answer to the store, or one that addresses the store by name. What shoppers say to each other SHALL be kept and marked as such and SHALL NOT wait. While it is not known whom a comment answers, it SHALL NOT wait either; that SHALL be decided once it is known. A reply of the store, sent from the helpdesk or written in Meta's own applications, SHALL be kept once, in the thread of the shopper it answers, and SHALL mark that shopper's earlier questions there as answered. A reply sent from the helpdesk SHALL NOT mark a question that came in only after it was sent.

#### Scenario: Mixed discussion

- **WHEN** the store answers a question from the helpdesk and adds a line on Instagram itself, the same press of the button arrives twice, another shopper joins in, and the first one answers the store and then the other shopper; and a similar discussion goes on under a post on Facebook
- **THEN** only the answers to the store wait, the words between shoppers are marked as theirs, and the reply sent from the helpdesk is there once, with the name of who sent it
