# account-invitation

Behavior contract for this source revision.

On a hosted installation (one with the store app's shared secret) anybody can
have an account and add whom they like to it, and what an account decides for its
members, such as a second factor, holds for them wherever they work. So there is
one way into somebody else's account, for a person who is a user and for one who
is not: an invitation they answer with a yes. The operator's view is in
[app provisioning setup](../../app-provisioning-setup.md#adding-a-person-to-an-account).

### Requirement: Nobody joins an account without their own yes

On a hosted installation, when an administrator adds a person, one at a time or several at once, in the dashboard or by the API, neither a user nor a membership SHALL be made, and nothing of a user who is there SHALL change. The helpdesk SHALL send that person a letter with a link, its own and never Chatwoot's invitation, and SHALL make the membership when they say yes on the page the link opens, with the role and the availability the administrator chose. That holds for whoever has the email: a user who confirmed it, one who never did, and nobody.

The account's own rules for adding a person SHALL be kept: one who is in the account already is refused, and the letter is one of those the account may send in a day ([website-account](../website-account/spec.md)), once however often the mail server makes the helpdesk try it again. An account with a limit of users SHALL invite no more people than it has room for: its members and the people who have not answered yet count together.

A person the store app names in a signed request and a person who signs up themselves SHALL get into their own account at once: those emails are proved. An invitation that waits for such a person SHALL go on waiting. An installation without the store app's secret SHALL add everybody at once, as Chatwoot does.

#### Scenario: A stranger adds a merchant

- **WHEN** the administrator of an account they made for themselves adds a merchant's email, turns on the second factor for the account's members and tries to give the merchant another name
- **THEN** the merchant is in their own account alone, keeps their name, and comes in from the store app as before

#### Scenario: A stranger adds a merchant who is not there yet

- **WHEN** the administrator of an account they made for themselves adds an email no user has and turns on the second factor for the account's members, and the store of the person with that email installs the store app later
- **THEN** the person is in their store's account alone, under the name the store app gave, and comes in from the store app

#### Scenario: A stranger adds a merchant's colleague first

- **WHEN** a stranger adds the email of a person who is not there yet, the merchant adds the same email, and the person says yes to the merchant
- **THEN** the person is in the merchant's account alone, under the name they chose, and comes in from the store app

#### Scenario: A person new to the helpdesk

- **WHEN** an administrator adds an email that no user has
- **THEN** the answer is the one for a user, nobody is in the account's list, there is no user with that email, and the person gets the helpdesk's letter alone

#### Scenario: An installation without the store app

- **WHEN** an administrator there adds a person who is a user already
- **THEN** the person is a member at once and no letter asks them

#### Scenario: The account waits for as many people as it has room for

- **WHEN** an account for 5 users has one member and four people who were invited and have not answered, and its administrator adds another
- **THEN** the request is refused with the reason, which says that those who have not answered count too, and no letter goes; once one of them is withdrawn the person can be added

#### Scenario: The account has sent its letters of the day

- **WHEN** an administrator adds a user while the account may send no more letters today
- **THEN** the request is refused with the reason, no letter goes to that user, and there is no invitation

### Requirement: The letter holds no words of whoever invites

The letter SHALL say that a person with the inviter's email address invites its reader, that nothing changes until the reader accepts, how long the link works, and that a letter from an unknown address can be ignored. It SHALL NOT hold the account's name, the inviter's name or the name the administrator typed. Of an inviter's address whose name or domain could be read as a message, because of its length, its number of words or its signs, that part SHALL be left out. The letter SHALL be in the language the reader chose in their profile, or else in the account's, English or Ukrainian.

#### Scenario: An account named like a message

- **WHEN** an administrator with a plain address, whose own name and whose account's name read like a message, adds a user
- **THEN** the letter names the address and holds neither of the two names

#### Scenario: An address made to be read as a message

- **WHEN** the part of the inviter's address before the "@" is made of many words
- **THEN** the letter leaves that part out and names the domain

### Requirement: One mailbox gets few invitations

One mailbox SHALL get at most 3 letters with an invitation in an hour from all accounts together, and at most one from the same account, however its address is spelled. When an account asks a mailbox again that can have no letter of it now, an invitation that still waits for an answer SHALL stay as it is; without one the letter SHALL go at the mailbox's next free time, which no later request SHALL put off, and the list of those who have not answered SHALL say until then that it is still to be sent. The administrator SHALL get the same answer in each case.

#### Scenario: Several accounts write to one mailbox

- **WHEN** administrators of four accounts add the same person within a minute, and the first of them adds the person again with another role
- **THEN** each is told that the person is invited, the person gets 3 letters, the first of them still works, with the role it was sent with, and the letter of the fourth account is still to be sent

#### Scenario: A stranger asks a mailbox over and over

- **WHEN** an administrator adds a person, withdraws the invitation and adds the person again, three times within a minute, and then the administrator of another account adds the same person
- **THEN** the person gets one letter from the first account and the one from the other at once

#### Scenario: A letter waits for its turn

- **WHEN** an administrator withdraws an invitation on the page of the agents and adds the person again within the hour
- **THEN** the list of those who have not answered says that the email is still to be sent

#### Scenario: The turn comes

- **WHEN** a letter waits, and the accounts that wrote to the mailbox before it ask again and again meanwhile
- **THEN** the letter goes an hour after the first of the 3 before it, and its link works

### Requirement: The page asks, and the press of its button is the yes

The page of the link SHALL name the account, the inviter's whole email address and the role, and SHALL say what follows from a yes: the people of the account see the person's name and email, and the account may require a second factor, which the person then needs for their other accounts too. The account's name SHALL be shown as plain text and shortened when long. Opening the link SHALL change nothing, however often and by whomever it is opened, and SHALL show the beginning of the page.

The press of the page's button SHALL make the membership, and SHALL lead to the account in a browser where the person is signed in and, in a browser without a session, to the login page in the letter's language, which SHALL open that account once they are signed in. Where another user is signed in the press SHALL lead to that login page too, which says that the account is ready; that user is signed out in this browser. Neither the link nor the press SHALL give a session, and of a user who confirmed the email they SHALL change neither the password nor anything about the second factor.

A person who has no user, or whose user never confirmed the email, SHALL be asked on the page for a name and a password, by the rules, the words and the number of tries of the page of website sign-up ([website-sign-up](../website-sign-up/spec.md)). The name the administrator typed SHALL be no more than what the field holds at first. Without a name, or with a password the helpdesk does not take, nothing SHALL be made and the page SHALL say what is missing, beside the field. The press SHALL make the user, confirmed, with that name, that password and this one membership, and SHALL lead to that same login page, which says that the account is ready. A user who was there and never confirmed SHALL be made safe first as when the store app names them ([app-provisioned-account](../app-provisioned-account/spec.md)).

#### Scenario: A person says yes

- **WHEN** a user opens the link of the letter in a browser without a session, reads the page and presses its button
- **THEN** they are at the login page, and once signed in with the password they had they see that account and are in it with the role the administrator chose

#### Scenario: A new person says yes

- **WHEN** a person with no user opens the link, finds the name the administrator typed, gives a name of their own and a password, and presses the button
- **THEN** they are at the login page, and once signed in with that password they are in the account under their own name, with the role the administrator chose

#### Scenario: A new person gives a password the helpdesk does not take

- **WHEN** a new person sends the page with a password that is too simple
- **THEN** the page says what the password lacks, there is still no user with that email, and the link works on

#### Scenario: A person who is signed in

- **WHEN** a user presses the button in the browser they work in
- **THEN** the account opens

#### Scenario: Another user is signed in

- **WHEN** a user presses the button in a browser where another user is signed in
- **THEN** the login page says that the account is ready, and opens it once the person who was invited signed in

#### Scenario: A mail service opens the link

- **WHEN** the link is opened several times by something that presses nothing
- **THEN** nobody joined the account, and the link still works for the person

#### Scenario: The account's name holds a page of its own

- **WHEN** the account's name holds markup and is longer than a line
- **THEN** the page shows its beginning as plain text

### Requirement: An invitation works once, for a while, and only while it stands

An invitation SHALL work for one yes and for 7 days. At the press the helpdesk SHALL ask again whether the account is active, whether the person who invited is still its administrator, whether the reader's email is the one the letter went to, whether the reader is in the account already, and whether the account has room for one more user. While it is full the page SHALL say so and the link SHALL work on; a person who is a member already SHALL be led to the account; in any other case the page SHALL say that the invitation no longer works. A new invitation of the same person to the same account SHALL take the place of the earlier one. When a person leaves an account or is removed from it, no invitation from before SHALL bring them back. An invitation SHALL be removed after its 7 days, and with its account, its inviter or the user of its address. When that user is deleted because the last account they had removed them, or with the erasure of the store whose account was their only one, the invitations of other accounts SHALL stay and work as a new person's.

#### Scenario: An administrator removes a person who said yes

- **WHEN** an administrator removes a person who joined by an invitation, and the person opens the same letter and presses the button
- **THEN** the page says that the invitation no longer works, and the person is not in the account

#### Scenario: Another account removes a person who is invited

- **WHEN** a person who has not answered an invitation is removed from the only account they had, and their user is deleted
- **THEN** the link works, asks them for a name and a password as a new person, and makes them a member

#### Scenario: Whoever invited is no administrator any more

- **WHEN** the inviter lost the role of an administrator before the person pressed the button
- **THEN** the page says that the invitation no longer works, and the person is not in the account

#### Scenario: The account filled up

- **WHEN** the account reached its limit of users after the letter was sent, the person presses the button, a user is removed and the person presses it again
- **THEN** the first press says that there is no room, and the second makes them a member

#### Scenario: The same person is invited again

- **WHEN** an administrator adds the same person a second time more than an hour later, with another role
- **THEN** the link of the first letter no longer works, and that of the second gives the new role

#### Scenario: Seven days have passed

- **WHEN** the person opens the link more than 7 days after they were added
- **THEN** the page says that the invitation no longer works

### Requirement: The administrator learns that the person is invited and nothing else of them

The answer to an administrator who adds a person SHALL say that the person is invited and appears in the list after they accept; it SHALL NOT say that a letter has gone, since it may have to wait for the mailbox's turn or fail later. It SHALL be the same whether the email belongs to a user or to nobody, and SHALL hold no field of a user. The dashboard SHALL show those words, close the dialog and leave the list as it was until the person joined.

#### Scenario: A colleague is added in the dashboard

- **WHEN** an administrator adds a user on the page of the agents
- **THEN** the dashboard says that the person is invited, the list is as it was, and it has the person after their yes

### Requirement: The administrator sees who has not answered

On a hosted installation the page of the agents SHALL show, below the agents, the people who were invited and have not answered: the address, the role and the last day the link works. An administrator of the account SHALL be able to send such a person the letter again, with a new link that works for another 7 days, under the rules for adding a person and as often as a mailbox gets letters, and to withdraw the invitation, whose link then no longer works. Nobody else SHALL see the list or change it. While nobody is waited for, and on an installation without the store app's secret, also one that had it before, the page SHALL be as it was.

#### Scenario: An administrator looks at who has not answered

- **WHEN** an administrator adds two people on the page of the agents, and one of them says yes
- **THEN** both are in the list of those who have not answered at once, and after the yes the one is among the agents and the other is still in that list, with the role and the last day of the link

#### Scenario: An administrator withdraws an invitation

- **WHEN** an administrator withdraws an invitation on the page of the agents, and the person opens the letter
- **THEN** the person is in the list no more, and the page says that the invitation no longer works

#### Scenario: An administrator sends an invitation again

- **WHEN** an administrator sends an invitation again on the page of the agents more than an hour after its letter
- **THEN** the person gets a new letter whose link works, and the link of the first no longer does

#### Scenario: An administrator sends an invitation again within the hour

- **WHEN** an administrator sends an invitation again on the page of the agents a minute after its letter
- **THEN** the dashboard says that the person is invited, and the link of the letter the person has works on

### Requirement: Who was added before people were asked first stays

A person whom somebody added in the way of an installation without the store app SHALL stay a member, with their inboxes, their teams and the conversations assigned to them, also when they never confirmed the email. Chatwoot's own letter, which such a person has, SHALL still confirm the email and set the password.

#### Scenario: A person opens Chatwoot's letter from before

- **WHEN** a person whom an administrator added in that way and gave an inbox opens Chatwoot's letter and sets a password
- **THEN** the person can sign in, is in the account with that inbox, and gets no invitation

### Requirement: The name of a person in several accounts is theirs

On a hosted installation the name of a user who is a member of more than one account SHALL be changed by that user only. A change by an administrator that gives another name SHALL be refused with the reason, in the dashboard too, and SHALL change nothing else. The administrator SHALL still be able to change the person's role and availability in the account, and the name of a person who is in this account alone.

#### Scenario: An administrator changes the name of a person who works elsewhere too

- **WHEN** an administrator gives a member who is in another account as well another name on the page of the agents, and then changes the role alone
- **THEN** the first is refused with the reason and the name is as it was, and the second is saved

### Requirement: Letters that do not go are seen, and nothing personal is recorded

A letter the mail server does not take SHALL be sent again for an hour with the same link; then, or at once when the server refuses it for good, the operator SHALL be told, at most once in an hour. Where the settings of the installation name no mail server or no sender, no letter can leave it: an administrator who adds a person, several at once or sends an invitation again SHALL then be told that no invitation was sent and why, none SHALL be made, one that stands already SHALL stay as it is, and the operator SHALL be told, at most once in a day. Only the settings SHALL be read for that; no mail server SHALL be asked while the administrator waits. The log SHALL have a line for each letter and each press, with the outcome and the numbers of the account and, when there is one, the user. No line for either SHALL hold an email, a name or a link, and nothing the helpdesk keeps of an invitation SHALL open its page.

#### Scenario: The mail server takes no letters

- **WHEN** the mail server does not answer for an hour
- **THEN** the operator is told, without the person's email, and the log says that the letter was not sent

#### Scenario: No mail can leave the helpdesk

- **WHEN** the installation has no mail server set and an administrator adds a person
- **THEN** the dashboard says that no invitation was sent because mail is not set up, the dialog stays open, nobody is waited for, and the operator is told

#### Scenario: The link is opened and accepted

- **WHEN** the operator reads the log of a person who opened the link and pressed the button
- **THEN** it holds the outcome and the numbers of the account and the user, and neither the link nor anything personal
