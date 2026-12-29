# account-invitation

Behavior contract for this source revision.

On a hosted installation (one with the store app's shared secret) anybody can
have an account and add whom they like to it, and what an account decides for its
members, such as a second factor, holds for them wherever they work. So a person
who is a user already joins an account by their own yes. The operator's view is
in [app provisioning setup](../../app-provisioning-setup.md#adding-a-person-who-is-a-user-already).

### Requirement: Nobody joins an account without their own yes

On a hosted installation, when an administrator adds a person whose email belongs to a user who confirmed it, one at a time or several at once, no membership SHALL be made and nothing of the user SHALL change. The helpdesk SHALL send that person a letter with a link and SHALL make the membership when they say yes on the page the link opens, with the role and the availability the administrator chose. The account's own rules for adding a person SHALL be kept: one who is in the account already is refused, a full account adds nobody, and the letter is one of those the account may send in a day ([website-account](../website-account/spec.md)), once however often it is sent again.

A person whose email no user has, or whose user never confirmed it, SHALL be added at once, and a new one SHALL get Chatwoot's own invitation. A person the store app names in a signed request and a person who signs up themselves SHALL be added at once too: those emails are proved. A membership that exists SHALL stay. An installation without the store app's secret SHALL add everybody at once, as Chatwoot does.

#### Scenario: A stranger adds a merchant

- **WHEN** the administrator of an account they made for themselves adds a merchant's email, turns on the second factor for the account's members and tries to give the merchant another name
- **THEN** the merchant is in their own account alone, keeps their name, and comes in from the store app as before

#### Scenario: A person new to the helpdesk

- **WHEN** an administrator adds an email that no user has
- **THEN** the person is in the account's list at once, not confirmed, and gets Chatwoot's invitation

#### Scenario: An installation without the store app

- **WHEN** an administrator there adds a person who is a user already
- **THEN** the person is a member at once and no letter asks them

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

### Requirement: The page asks, and the press of its button is the yes

The page of the link SHALL name the account, the inviter's whole email address and the role, and SHALL say what follows from a yes: the people of the account see the person's name and email, and the account may require a second factor, which the person then needs for their other accounts too. The account's name SHALL be shown as plain text and shortened when long. Opening the link SHALL change nothing, however often and by whomever it is opened.

The press of the page's button SHALL make the membership, and SHALL lead to the account in a browser where the person is signed in and to the login page in any other. Neither the link nor the press SHALL give a session, set a password or change anything about the second factor.

#### Scenario: A person says yes

- **WHEN** a user opens the link of the letter in a browser without a session, reads the page and presses its button
- **THEN** they are at the login page, and once signed in with the password they had they are in the account with the role the administrator chose

#### Scenario: A person who is signed in

- **WHEN** a user presses the button in the browser they work in
- **THEN** the account opens

#### Scenario: A mail service opens the link

- **WHEN** the link is opened several times by something that presses nothing
- **THEN** nobody joined the account, and the link still works for the person

#### Scenario: The account's name holds a page of its own

- **WHEN** the account's name holds markup and is longer than a line
- **THEN** the page shows its beginning as plain text

### Requirement: An invitation works once, for a while, and only while it stands

An invitation SHALL work for one yes and for 7 days. At the press the helpdesk SHALL ask again whether the account is active, whether the person who invited is still its administrator, whether the reader's email is the one the letter went to, whether the reader is in the account already, and whether the account has room for one more user. While it is full the page SHALL say so and the link SHALL work on; a person who is a member already SHALL be led to the account; in any other case the page SHALL say that the invitation no longer works. A new invitation of the same person to the same account SHALL take the place of the earlier one. When a person leaves an account or is removed from it, no invitation from before SHALL bring them back.

#### Scenario: An administrator removes a person who said yes

- **WHEN** an administrator removes a person who joined by an invitation, and the person opens the same letter and presses the button
- **THEN** the page says that the invitation no longer works, and the person is not in the account

#### Scenario: Whoever invited is no administrator any more

- **WHEN** the inviter lost the role of an administrator before the person pressed the button
- **THEN** the page says that the invitation no longer works, and the person is not in the account

#### Scenario: The account filled up

- **WHEN** the account reached its limit of users after the letter was sent, the person presses the button, a user is removed and the person presses it again
- **THEN** the first press says that there is no room, and the second makes them a member

#### Scenario: The same person is invited again

- **WHEN** an administrator adds the same person a second time, with another role
- **THEN** the link of the first letter no longer works, and that of the second gives the new role

#### Scenario: Seven days have passed

- **WHEN** the person opens the link more than 7 days after they were added
- **THEN** the page says that the invitation no longer works

### Requirement: The administrator learns that a letter was sent and nothing of the person

The answer to an administrator who adds a user SHALL say that an invitation was sent and that the person appears in the list after they accept it. It SHALL hold neither the person's name nor their number, nor any other field of their user. The dashboard SHALL show those words, close the dialog and leave the list as it was until the person joined.

#### Scenario: A colleague is added in the dashboard

- **WHEN** an administrator adds a user on the page of the agents
- **THEN** the dashboard says that an invitation was sent, the list is as it was, and it has the person after their yes

### Requirement: The name of a person in several accounts is theirs

On a hosted installation the name of a user who is a member of more than one account SHALL be changed by that user only. A change by an administrator that gives another name SHALL be refused with the reason, in the dashboard too, and SHALL change nothing else. The administrator SHALL still be able to change the person's role and availability in the account, and the name of a person who is in this account alone.

#### Scenario: An administrator changes the name of a person who works elsewhere too

- **WHEN** an administrator gives a member who is in another account as well another name on the page of the agents, and then changes the role alone
- **THEN** the first is refused with the reason and the name is as it was, and the second is saved

### Requirement: Letters that do not go are seen, and nothing personal is recorded

A letter the mail server does not take SHALL be sent again for an hour with the same link; then, or at once when the server refuses it for good, the operator SHALL be told, at most once in an hour. The log SHALL have a line for each letter and each press, with the outcome and the numbers of the account and the user. No line for either SHALL hold an email, a name or a link, and nothing the helpdesk keeps of an invitation SHALL open its page.

#### Scenario: The mail server takes no letters

- **WHEN** the mail server does not answer for an hour
- **THEN** the operator is told, without the person's email, and the log says that the letter was not sent

#### Scenario: The link is opened and accepted

- **WHEN** the operator reads the log of a person who opened the link and pressed the button
- **THEN** it holds the outcome and the numbers of the account and the user, and neither the link nor anything personal
