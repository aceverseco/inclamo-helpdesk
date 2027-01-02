# website-account

Behavior contract for this source revision.

An account of a hosted helpdesk that belongs to a website and not to a Shopify
store: what it starts with, what is kept about how it was made, and who counts
as having one already. The operator makes it by a command
(`docs/app-provisioning-setup.md`), and a person makes their own on the sign-up
page where the operator opened it ([website-sign-up](../website-sign-up/spec.md)).

### Requirement: A website account is made whole

When a website account is made for a person whose email was just proved, the helpdesk SHALL create, all together or not at all: a confirmed user with that email and the name given when no user has it; an account named after the website's host, in the letters people write it with, and in the language given; the person as its administrator; the website inbox every new hosted account starts with (`default-website-widget`), for that website; a help center of its own, closed to strangers, with the wish to move the website into it (`website-account-agent-connection`); and the record of how it was made. What is different for a person without a website, `website-account-agent-connection` says. No letter SHALL be sent. A new user SHALL have no password anybody knows, unless the person chose one with a link sent to that email. A user who never confirmed the email SHALL first be made safe as `app-provisioned-account` says for an unconfirmed user. The account SHALL open in the dashboard without Chatwoot's first-run questions. Visitors of the website see what the person is called, so it SHALL never be their email: when no name is given, or the email for one, it SHALL be the part of the email before the @.

#### Scenario: A new person

- **WHEN** a website account is made for a new email and `example.com`
- **THEN** that person is administrator of the account "example.com", which has one website inbox for `https://example.com`, and no letter was sent

#### Scenario: Something fails half-way

- **WHEN** the inbox cannot be created
- **THEN** no user, no account and no record exist, and the next attempt makes all of them

### Requirement: A person has one account of their own

A person's own account SHALL be one they belong to without having been invited by anybody. No website account SHALL be made for a person who has one. An account somebody added them to, or that they joined by an invitation, SHALL NOT count, and SHALL keep them with their role when their own account is made. An invitation that waits for their answer SHALL wait on.

#### Scenario: A store's administrator

- **WHEN** a website account is asked for a person whose store's account was made by the store app
- **THEN** nothing is made, and their accounts and password are as they were

#### Scenario: A stranger invited the address

- **WHEN** an administrator of another account added a person's address as an agent, nobody answered, and a website account is made for that person
- **THEN** they are administrator of a new account of their own and in no other, and the invitation still waits for their answer

#### Scenario: Two attempts at once

- **WHEN** two attempts for the same person arrive at the same moment
- **THEN** one user and one website account exist

### Requirement: A website account has at most 5 users

A website account SHALL start with a limit of 5 users, the administrator included. Who is refused SHALL be told how many users the plan includes, that the helpdesk has that many, and that a user has to be removed first, and SHALL NOT be sent to Shopify.

#### Scenario: The sixth user

- **WHEN** the administrator invites four people and then a fifth
- **THEN** the four are invited, and the fifth is refused with a text that names the limit of 5 and does not name Shopify

### Requirement: An account has so many letters a day

On a hosted installation the helpdesk SHALL count, for each day (UTC), the letters one account has it send to people outside it with the installation's sender, each when it goes and once for each address it goes to: transcripts and answers by e-mail, and the instructions for a help center's domain. A notice to the account's own people, whatever it is about, SHALL NOT count and SHALL go also when the letters are used up. An invitation ([account-invitation](../account-invitation/spec.md)) and the letter to a new address of a person SHALL count each time one is asked for. An answer the visitor has read in the chat is no letter and SHALL cost nothing. An account that belongs to a website SHALL have 50 letters a day, or the number the operator set for all of them; any other account SHALL have no limit unless the operator set one for those; and a number the operator gave one account SHALL hold for it before both. Answers to visitors SHALL NOT take the last fifth of the number, and neither SHALL all other letters together, so that each has room when the other used up its part.

A letter over the number SHALL NOT be sent, that day or later. Whoever asked for an invitation, a new address or those instructions SHALL be told that the daily email limit for the account is reached; an answer from an inbox of e-mail SHALL show it as the reason it failed; and when the letter with an answer from a chat does not go, a private note in the conversation SHALL say so to the team, once a day.

A transcript that a visitor asks for in the chat SHALL be sent, in an account with such a limit, once in an hour for one conversation and, for all visitors together, up to a tenth of the number; over it the chat SHALL say that it did not work. In such an account the answers by e-mail and the transcripts of one visitor, however many chats they opened, SHALL go to so many different addresses in a day as a tenth of the number is, one at least, and to each of them as often as there is an answer; an address SHALL count from the first letter meant for it, whether or not it went; an answer to one more address SHALL stay in the chat, and a private note in the conversation SHALL say so to the team, once a day. Digests alone SHALL be kept for that: of the network for a week, of the addresses for a day. On a hosted installation the visitors of one network SHALL count as one where the requests of one visitor are limited.

The operator SHALL be told, once a day for one account, which account was refused a letter, how many of each kind it sent, and nothing of whose it is, with the advice to look at what was sent first, for many answers can be one visitor's doing. A suspended account with such a limit SHALL have no letters, and its people no notices. A letter for a new password to a person who confirmed their address and the file of an export SHALL go in any case, and so SHALL whatever an inbox sends through a mail server of its own. An installation that does not work with a store app SHALL count and refuse nothing.

#### Scenario: The letters of a day are used up

- **WHEN** the administrator of a website account asks for transcripts by e-mail until four fifths of its letters are gone, asks for another, and then invites somebody
- **THEN** the letters within that number arrive and the next is refused, the invitation is refused with the reason and adds nobody, and the operator is told once which account it is

#### Scenario: Visitors ask for transcripts

- **WHEN** a visitor asks for the transcript of their conversation twice, and another visitor asks for one when visitors have had their tenth of the letters
- **THEN** the first request alone sends a letter, the others are refused as too many, and the team can still have a transcript sent

#### Scenario: Visitors left while the letters run out

- **WHEN** the team of that account answers more visitors who left the chat than the last fifth has letters
- **THEN** the answers within it arrive by e-mail, and the conversation of the next says in a private note that its answer did not

#### Scenario: One visitor leaves many chats

- **WHEN** a visitor opens several chats on the website of an account, each with another address, and leaves, and the team answers each, and then once more where the answer went by e-mail
- **THEN** letters go to so many of those addresses as a tenth of the account's letters is, the next answer to them too, the conversations of the others say in a private note that their answer did not go, and a visitor from another network gets theirs by e-mail

#### Scenario: Answers leave room for an invitation

- **WHEN** the team answers more visitors who left the chat than four fifths of the letters, and then invites somebody
- **THEN** the answers within that part arrive by e-mail, the conversation of the next says in a private note that its answer did not, and the invitation is sent

#### Scenario: The visitor has read the answer in the chat

- **WHEN** visitors who left an address read every answer in the chat
- **THEN** no letter goes to them, and the account has as many letters left as before

#### Scenario: A store's account asks for as many

- **WHEN** the same number of transcripts and one more are asked for in an account that belongs to a store
- **THEN** none is refused

### Requirement: The letters of a website account leave from the installation's address

A letter of an account that belongs to a website SHALL leave from the installation's sender, for its reader as for the mail servers on the way, whenever the installation's own mail server sends it. The name beside the address MAY be the account's own, in one line. An answer to such a letter SHALL go to the account's support address when it has one, unless the inbox reads the mail of an address of its own. An inbox with a mail server of its own SHALL send from its own address. The letters of any other account SHALL leave as Chatwoot sends them.

#### Scenario: An account with a support address

- **WHEN** a website account that gave a support address has a transcript sent
- **THEN** the letter comes from the installation's address, and an answer to it goes to the support address

### Requirement: The team is told when answers cannot go by e-mail

Chatwoot sends an answer from a chat by e-mail only where the installation, or the account, has a domain for such letters. On a hosted installation, when an answer in an account with a limit of letters does not go for want of one, a private note SHALL say so to the team, once in a conversation, and no letter SHALL be counted.

#### Scenario: There is no domain for these letters

- **WHEN** the team of a website account answers a visitor who left the chat, then once more, and no domain is set
- **THEN** no letter goes, and the conversation says so in one private note

### Requirement: Notices go to people who confirmed their address

On a hosted installation a notice to the people of an account, its administrators, a team or one agent, SHALL go to those of them who confirmed their address, and to nobody while none has.

#### Scenario: The letters are used up

- **WHEN** an import of contacts is done in an account that has no letter left that day
- **THEN** the notice of it goes to the administrator

#### Scenario: An administrator who never confirmed

- **WHEN** an import of contacts is done in an account one of whose administrators never confirmed the address, such as one added before people were asked first
- **THEN** the notice goes to the administrators who confirmed theirs, and not to that address

### Requirement: The record goes with the account

The helpdesk SHALL keep, for each website account, who it was made for, when, which way, in which language, and the version and time of the terms accepted, and SHALL keep no email, name or network address there. So that one mailbox gets one website account however it is spelled ([website-sign-up](../website-sign-up/spec.md)), it SHALL keep a digest of the mailbox, which tells nobody the email without the installation's secret and SHALL go when the person's user is deleted. The record SHALL be deleted together with the account, by an erasure as by the operator's console, and SHALL NOT stop either. A person whose website account was deleted SHALL be able to get another.

#### Scenario: The account is deleted

- **WHEN** the operator deletes a website account and another is made for the same person
- **THEN** nothing of the first record is left, and the new account is empty

#### Scenario: The person is deleted

- **WHEN** the user a website account was made for is deleted and the account stays
- **THEN** the record stays without the person and without anything made from their email, and the account still counts as a website account

### Requirement: The operator can make a website account

On a hosted installation (one with the store app's shared secret) the operator SHALL be able to make a website account by a command on the server, whether or not sign-up is open. It SHALL ask for the person's name, which visitors see, and make nothing without one. The record SHALL say that the operator made it, and name no terms. The command SHALL answer with the account's number and, for a person without a password, a link to set one, which works once and SHALL NOT be written to any log. Elsewhere it SHALL be refused.

#### Scenario: Our own account before the opening

- **WHEN** sign-up is closed and the operator runs the command for an address of their team and a website
- **THEN** the account exists as sign-up would make it, and the person sets a password with the link and signs in

#### Scenario: The name is missing

- **WHEN** the operator runs the command without a name
- **THEN** nothing is made, and the answer says that visitors see the name and how to give it

#### Scenario: A self-hosted installation

- **WHEN** the command is run on an installation without the store app's shared secret
- **THEN** it is refused and nothing is made
