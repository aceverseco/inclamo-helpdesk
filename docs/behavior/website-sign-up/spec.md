# website-sign-up

Behavior contract for this source revision.

Lets a person create an account in a hosted helpdesk on its own page, without a
Shopify store, with Google or with a letter to their e-mail, while every
installation that did not open this stays closed and nobody gets a user on a
mailbox that may not be theirs. The operator's settings are in
[app provisioning setup](../../app-provisioning-setup.md#sign-up-on-the-website).

### Requirement: Website sign-up is closed unless the operator opens it

Creating an account on the sign-up page SHALL be possible only on a hosted installation (one with the store app's shared secret), only with a way of signing up that the operator switched on, and only while everything that way needs is set: both captcha keys, the addresses of the terms and of the privacy policy, the version of the terms, and working request limits, and for signing up with Google the Google client. By default no way SHALL be on. Each way SHALL have a switch of its own; there are two, Google and a letter to an e-mail, and what the second needs besides is said below. While no way is open the sign-up address SHALL be answered as an address that does not exist, and no page SHALL link to it; while one is, the login page SHALL. When a way is switched on and something is missing, it SHALL stay closed, and the operator SHALL be able to read which setting is missing, without its value.

#### Scenario: A self-hosted installation

- **WHEN** the switch is set on an installation without the store app's shared secret, and somebody opens the sign-up address
- **THEN** it is answered as not found and no account can be created

#### Scenario: A captcha key is missing

- **WHEN** the operator switches Google sign-up on without the captcha's secret key
- **THEN** sign-up is closed, a request sent straight to it creates nothing, and the operator's status command names the missing setting

#### Scenario: The switch is turned off again

- **WHEN** the operator closes sign-up after people signed up with Google
- **THEN** nobody can create an account, and those people still sign in with Google

### Requirement: Chatwoot's own sign-up stays closed on a hosted installation

On a hosted installation Chatwoot's own registration, and that of the library it signs people in with, SHALL create no user and no account by any of its addresses and SHALL answer the same whoever's email it is given, whatever the installation's stored setting for it says. On any other installation it SHALL be as Chatwoot has it.

#### Scenario: The stored setting is turned on

- **WHEN** Chatwoot's sign-up setting is turned on in the super-admin console of a hosted installation, and a stranger sends a registration with an email and a password to each of its addresses
- **THEN** it is answered as not found and no user exists with that email

### Requirement: The sign-up page is ours

The page SHALL carry the product's name and look, SHALL be shown in English or Ukrainian by the visitor's browser with a way to change it, and SHALL ask for the address of the person's website, or for a tick that they have none ([website-account-agent-connection](../website-account-agent-connection/spec.md)). It SHALL take that address in any alphabet and with a path, and SHALL turn back one no account can be made for. It SHALL link to the operator's terms and privacy policy, to those in the page's language when the operator named an address of their own for it, and SHALL NOT link to Chatwoot's. It SHALL offer only the ways that are open. Under what an account costs it SHALL say how many conversations the AI answers and how many minutes it speaks for free in a month, when the operator set both numbers, each a whole number above zero, and otherwise it SHALL say nothing of the AI; when at least one of the two was set and the page says nothing, the log SHALL name what is missing when a process starts. Whoever is sent on from the page to the login page, or by a letter or a link of the page, SHALL find that one in the language they signed up in; a person who has to set a password first comes to it from the page for that, which does not keep the language.

#### Scenario: A visitor with a Ukrainian browser

- **WHEN** a visitor whose browser prefers Ukrainian opens the page
- **THEN** the page is in Ukrainian and links to the terms and the privacy policy in Ukrainian where the operator named them, and the account they create has Ukrainian as its language

#### Scenario: What the free AI gives

- **WHEN** the operator set 41 conversations and 22 minutes, and a visitor opens the page in English and then in Ukrainian
- **THEN** the line under "Free for up to 5 people. No card needed." names both numbers, each with its words in the right form in either language

#### Scenario: The website's address does not read

- **WHEN** a visitor enters something that is not a website's address and continues
- **THEN** the page says so, keeps what was entered, and nobody is sent to Google

#### Scenario: A website in another alphabet

- **WHEN** a person asks for an account for `магазин.укр/каталог` by e-mail, opens the link and sets a name and a password
- **THEN** the letter's page names `https://магазин.укр`, and they are administrator of the account "магазин.укр" with the chat of that website

### Requirement: The terms are accepted before and the acceptance is kept

An account SHALL be created only after the person ticked that they accept the terms, in the version shown to them. By e-mail, where a stranger may have ticked, the owner of the mailbox SHALL accept them on the page the letter's link opens, and that acceptance SHALL be the one that is kept. The helpdesk SHALL keep, for each account made this way, who accepted, when, which version, and the way of signing up. A form that carries another version than the current one SHALL accept nothing and SHALL show the page again.

#### Scenario: The tick is missing

- **WHEN** a visitor continues without the tick, or a request is sent without it
- **THEN** no account is created and the page asks for it

#### Scenario: The terms changed while the page was open

- **WHEN** the version of the terms changes while a visitor has the page open, and they continue
- **THEN** the page is shown again with the current terms and nothing is accepted

### Requirement: An account is made only where Google runs the mailbox

Sign-up with Google SHALL use the way through Google of [google-sign-in](../google-sign-in/spec.md), with its rules for the attempt, the answer and the mailbox. When the address is neither at gmail.com nor in a Workspace Google names, no user, account or membership SHALL be created or changed, also when Google calls the email verified. The page SHALL say which addresses are accepted, in the same words whether or not a user has the address.

#### Scenario: A Google account over an address on another mail service

- **WHEN** a person completes the page and Google names `info@shop.com` as verified, without a Workspace
- **THEN** no user and no account exist for it, and the page names the addresses it accepts

#### Scenario: The store app names that address later

- **WHEN** such an attempt was made for `info@shop.com`, and the Shopify app later creates a store's account for `info@shop.com`
- **THEN** its administrator is a new person to the helpdesk, and whoever made the attempt has no session, no password and no way in with Google

#### Scenario: A Workspace address

- **WHEN** a person completes the page and Google names a verified address and its Workspace
- **THEN** their account is created

### Requirement: One sign-up makes one account

When the email belongs to no user, one pass through Google SHALL make one website account as [website-account](../website-account/spec.md) describes it, for the address given on the page, in the page's language and with the name Google gives, and SHALL sign the person in and show the account, as said below for a new one. No letter SHALL be needed or sent. An address of a free mail service SHALL be accepted.

#### Scenario: A new person

- **WHEN** a person with a gmail address no user has completes the page and Google for `example.com`
- **THEN** they are signed in as administrator of the account "example.com", which has one website inbox for `https://example.com` and a limit of 5 users, and no letter was sent

#### Scenario: Something fails half-way

- **WHEN** the account cannot be made
- **THEN** no user and no account exist, the person is told to try again, and the next attempt succeeds

#### Scenario: Two tabs at once

- **WHEN** the same person completes two attempts at the same moment
- **THEN** one user and one account exist and both tabs are signed in to it

### Requirement: A person with an account of their own gets no second one

When the email belongs to a user who has an account of their own, as [website-account](../website-account/spec.md) defines it, signing up with Google SHALL sign that user in to it and create nothing, and SHALL leave their password, accounts and roles as they were. No second user SHALL ever be made for an email.

#### Scenario: A merchant from Shopify opens the sign-up page

- **WHEN** a merchant whose store's account was made by the Shopify app signs up with Google under the same gmail address
- **THEN** they are signed in to the store's account, the installation has no new account, and their password still works

#### Scenario: The same person signs up again

- **WHEN** a person who signed up a month ago completes the sign-up page again for another website
- **THEN** they are signed in to the account they have, and no second one exists

### Requirement: An invitation does not keep anybody from signing up

When a person has no account of their own, because they were only invited somewhere, joined others by an invitation or belong to no account, signing up with Google SHALL create one for them, as for a new person, and SHALL show it to them. A place they have in somebody else's account SHALL stay with its role, and an invitation that waits for their answer SHALL wait on ([account-invitation](../account-invitation/spec.md)). When an account of theirs requires a second factor they have not set, they SHALL be taken to set a password and the second factor, and SHALL find their own account after it.

#### Scenario: A stranger invited the address

- **WHEN** an administrator of another website account added a person's gmail address as an agent, nobody answered, and that person signs up with Google for `example.com`
- **THEN** they are administrator of a new account "example.com" and in no other, and the invitation still waits for their answer

#### Scenario: An invited colleague who works there

- **WHEN** a person who works as an agent of a store by an invitation signs up with Google for a website of their own
- **THEN** they get an account of their own, and their place in the store's account is unchanged

#### Scenario: The stranger's account requires a second factor

- **WHEN** a stranger's account that requires a second factor invited the address, and the person signs up with Google
- **THEN** their own account is created, and they are in it at once

### Requirement: Robots and floods are stopped

Every attempt to sign up SHALL pass the captcha before the person is sent to Google or a letter is asked for; an answer the captcha service does not confirm, or no answer from that service, SHALL stop the attempt. The helpdesk SHALL accept at most 5 attempts from one network address in 30 minutes, whichever way they take, and SHALL create at most 50 website accounts in a day (UTC), those the operator makes not counted; the operator SHALL be able to change both numbers. Of the passwords sent from the page of a letter it SHALL accept at most 20 from one network address in 5 minutes, SHALL NOT look at one over that, and SHALL leave its link usable. When the captcha service refuses the installation's own keys, nobody can sign up, so the operator SHALL be alarmed, once a day, and the status command SHALL show the last such refusal, its time and what to compare until the service confirms an answer again. All addresses of one IPv6 network (/64) SHALL count as one. Signing in SHALL NOT be stopped by the day's number. An email of a throw-away service, or of a domain the operator blocked, SHALL create nothing. When the day's number is reached, the person SHALL be told to come back, whether they come from Google or ask for a letter, no letter with a link SHALL be sent, and the operator SHALL be alarmed once that day.

#### Scenario: The captcha service does not answer

- **WHEN** the captcha service gives no answer within 5 seconds
- **THEN** the page asks to try again and nobody is sent to Google

#### Scenario: The captcha's keys are wrong

- **WHEN** the captcha service refuses the installation's keys and two people try to sign up
- **THEN** the page asks both to try again and nobody is sent to Google, one alarm that names the two settings reaches the operator, and the status command shows the refusal until the captcha is confirmed again

#### Scenario: The sixth attempt

- **WHEN** a sixth attempt comes from one network address within 30 minutes
- **THEN** it is refused with the time to try again, and an attempt from another address passes

#### Scenario: Too many passwords

- **WHEN** a person sends a 21st password from one network address within 5 minutes
- **THEN** nothing is created and the page says when to try again, and the same link works from another address

#### Scenario: The day's number is reached

- **WHEN** the day's number of website accounts was made today, another person completes Google, and one asks for a letter
- **THEN** no user and no account are created for them and no letter is sent, the page says to come back, one alarm reached the operator, and people who have an account still sign in

### Requirement: Attempts are recorded without personal data

The helpdesk SHALL write one log line for each attempt to sign up that came back from Google and each one it refused before, and by e-mail one for each request for a letter, for what became of the letter and for each press on the letter's page, with the outcome and, when there are any, the numbers of the user and the account. When an account could not be made, a line of its own SHALL name the kind of the error besides. No line SHALL hold an email, also not as a digest anybody can make, a name, a website's address, Google's answer or a secret, and neither SHALL the request log. No picture SHALL be looked up by the email of a person who signed up on the page.

#### Scenario: An outcome is looked up

- **WHEN** a person says they could not sign up
- **THEN** the operator finds a line with the time and the reason, and no email in it

### Requirement: Sign-up by e-mail opens apart from Google

Signing up by e-mail SHALL be possible only when the shared conditions of website sign-up hold (hosted installation, captcha, terms, privacy policy, request limits), the operator switched this way on, and outgoing mail with a sender of our own is set. It SHALL NOT depend on the Google client, and opening or closing it SHALL NOT open or close sign-up with Google.

#### Scenario: Mail is not set

- **WHEN** the operator switches sign-up by e-mail on without an outgoing mail server, while sign-up with Google is open
- **THEN** the page offers Google only, a request sent straight to the e-mail way creates and sends nothing, and the status command names the missing setting

#### Scenario: Only e-mail is open

- **WHEN** sign-up by e-mail is open and no Google client is set
- **THEN** the page offers the e-mail only, and an account can be made

### Requirement: Nothing exists before the e-mail is proved

After the person gave a website and an e-mail, accepted the terms and passed the captcha, the helpdesk SHALL send a letter with a one-time link to that e-mail and SHALL create no user and no account. It SHALL NOT ask for a name or a password at this step. The registration SHALL be forgotten 24 hours after it was made. The letter to a new person SHALL say that they enter a name and choose a password, how long the link works, and that nothing was created.

#### Scenario: A stranger enters somebody else's e-mail

- **WHEN** a stranger enters a merchant's e-mail and the merchant never opens the link
- **THEN** no user with that e-mail exists at any moment, and an account the Shopify app makes later for that merchant starts as for a new person

#### Scenario: The link is too old

- **WHEN** the link is opened 25 hours after the request
- **THEN** nothing is created and the page offers to start again

### Requirement: The link makes the account once a name and a password are set

Opening the link SHALL only show a page that names the website and the e-mail, asks for a name and a password, says that visitors of the website see the name in the chat, links to the terms and the privacy policy, and says that its button accepts them. Sending that page with a name and a password the helpdesk accepts SHALL make what sign-up with Google makes, a website account as [website-account](../website-account/spec.md) describes it, with the version of the terms that page showed and the moment it was sent, SHALL use the link up, and SHALL sign the person in. A missing name and a password the helpdesk refuses SHALL leave the link usable, and so SHALL a page that showed another version of the terms than the current one. The user SHALL be called by the name they gave, as plain text wherever it is shown, and never by their e-mail, as [website-account](../website-account/spec.md) says.

#### Scenario: A new person

- **WHEN** a person asks for an account for `example.com`, opens the link and sets a name and a password
- **THEN** they are signed in under that name as administrator of the account "example.com", and later sign in on the login page with that e-mail and password

#### Scenario: The owner of the mailbox reads what they accept

- **WHEN** a person opens the link of a letter somebody asked for with their e-mail and the website `example.com`
- **THEN** the page names `example.com` and their e-mail, links to the terms and the privacy policy, and says that "Create account" accepts them

#### Scenario: The terms changed after the page was opened

- **WHEN** the version of the terms changes while a person has the letter's page open, and they send a password
- **THEN** nothing is created or accepted, and the page is shown again with the current terms and works

#### Scenario: A mail scanner opens the link first

- **WHEN** a program opens the link before the person does
- **THEN** nothing is created, and the link still works for the person

#### Scenario: The password is too simple

- **WHEN** the person sends a password the helpdesk refuses
- **THEN** the page says what is missing, nothing is created, and the next password on the same page works

#### Scenario: The name is missing

- **WHEN** the person sends a password without a name
- **THEN** the page asks for the name, nothing is created, and the same page works with one

#### Scenario: Sent twice

- **WHEN** the person presses the button twice
- **THEN** one user and one account exist, and the person is signed in or asked to sign in

#### Scenario: The store app was quicker

- **WHEN** the Shopify app made a user with that e-mail between the request and the link
- **THEN** no second user or account is created, the password is not set on that user, and the page sends the person to sign in

### Requirement: An invitation that was never opened does not stand in the way

An e-mail whose user never confirmed it SHALL be treated as a new person's: the letter SHALL carry the link, and sending the name and the password SHALL first make that user safe as [app-provisioned-account](../app-provisioned-account/spec.md) says for an unconfirmed user, then set both and create an account of their own. An invitation that waits for their answer SHALL wait on. The password SHALL NOT be set on a user who confirmed the e-mail before.

#### Scenario: A stranger invited the address

- **WHEN** an administrator of another account added a person's e-mail as an agent, nobody answered, and that person signs up by e-mail for `example.com` and sets a name and a password
- **THEN** they are administrator of a new account "example.com" and in no other, sign in with the password they set, and the invitation still waits for their answer

### Requirement: A user without an account of their own needs the button only

A user who confirmed the e-mail and has no account of their own, as [website-account](../website-account/spec.md) defines it, SHALL get a letter with a link too, which says that they sign in the same way as now. Its page SHALL name the website and the e-mail, link to the terms and say that the button accepts them, and SHALL ask for neither a name nor a password. The button SHALL make the account and use the link up as for a new person, within the same numbers, and SHALL give no session and change nothing of the user: not the name, the password or the second factor. It SHALL send them to the login page, which SHALL say that the account is ready and that they sign in with the password they have, and has the way to set another.

#### Scenario: An invited colleague asks for an account of their own

- **WHEN** a person who works as an agent of another account by an invitation asks by e-mail for an account for `example.com`, opens the link and presses the button
- **THEN** the login page says that the account is ready, nobody is signed in before they enter the password they have, and then the setup of the account "example.com" opens, whose administrator they are, and they are still an agent of the other account

#### Scenario: In Ukrainian, with a second factor

- **WHEN** a user with a second factor asks in Ukrainian for an account of their own, opens the link and presses the button
- **THEN** the login page and its words are in Ukrainian, also when the used link is opened once more, and after the password and the code the setup of the new account opens

### Requirement: The answer does not tell who is known

The page SHALL give the same answer, in words and in kind, whether or not a user has the e-mail. When a user with an account of their own has it, the letter SHALL say that they already have one and how to sign in, and SHALL carry no link that creates or changes anything.

#### Scenario: A known e-mail

- **WHEN** a visitor enters the e-mail of a user who has an account of their own
- **THEN** the page says the same as for an unknown e-mail, and the user gets a letter with the address of the login page

### Requirement: One mailbox has one website account

Two spellings of one mailbox SHALL count as one in website sign-up: a "+" tag at any domain, dots at gmail.com, and googlemail.com for gmail.com. A mailbox that has a website account SHALL NOT get a second one, whichever way it was made and whichever way the person comes now. By e-mail the person SHALL get the letter of a known person. By Google, from the sign-up page, they SHALL be signed in to the account the mailbox has. Accounts from the Shopify app and invited people SHALL NOT be compared this way.

#### Scenario: The same mailbox under another spelling

- **WHEN** a person who has a website account as `name@gmail.com` asks for one by e-mail as `na.me+shop@gmail.com`
- **THEN** no second account can be made, and the letter says they have one

#### Scenario: First by e-mail, then by Google

- **WHEN** a person signed up by e-mail as `na.me@gmail.com` and later presses "Continue with Google" on the sign-up page with the account `name@gmail.com`
- **THEN** they are signed in to the account they have, their password still works, and no second user or account exists

### Requirement: A new account is ready for its first conversation

An account made on the page, with Google or by e-mail, SHALL open on its setup, which gives the code of the chat for the person's website as [account-without-store](../account-without-store/spec.md) says, also for a person who is led to the login page first and signs in there, with a second factor or without. A person who comes in to an account they already had SHALL see its dashboard, and one who has to set a password first SHALL see what the login page shows after it. The store app SHALL be told of the account as [website-account-notice](../website-account-notice/spec.md) says, and neither the person nor their visitors SHALL wait for that. With the code on a page of the website, a visitor's message SHALL reach the person and the person's answer the visitor, with nothing else set up: no store, no AI and no colleague.

#### Scenario: From the sign-up to the first answer

- **WHEN** a person signs up by e-mail for `example.com`, puts the code their setup gives on a page of their website, and a visitor writes there
- **THEN** the store app has been told of the account once, with its website and nothing of the person, the message is in the person's dashboard, and the visitor reads the person's answer under the name the person gave, and their e-mail nowhere

### Requirement: Letters are limited and their failure is seen

The helpdesk SHALL send at most 3 sign-up letters an hour to one address, whoever asks, and SHALL answer the page the same when it sends none for that reason. It SHALL take requests for at most 100 letters in a day (UTC), for all addresses together, and the operator SHALL be able to change that number; when it is reached, the page SHALL tell the next person to come back tomorrow, whether or not a user has the e-mail, and the operator SHALL be alarmed once that day. When a letter could not be handed to the mail server after its repeats, or was refused by it, the operator SHALL be alarmed, at most once an hour. The page SHALL tell the person to ask again when no letter comes.

#### Scenario: Somebody floods a mailbox

- **WHEN** ten requests in an hour name the same e-mail from different network addresses
- **THEN** that mailbox gets 3 letters

#### Scenario: The day's letters are asked for

- **WHEN** the day's number of letters was asked for, for many e-mails and from many network addresses, and another person asks for one
- **THEN** none is sent to them, the page says to come back tomorrow, and one alarm reached the operator

#### Scenario: The mail server is down

- **WHEN** the mail server refuses the helpdesk for an hour and two people ask for an account
- **THEN** one alarm reaches the operator, and neither an e-mail nor a link is in it

### Requirement: The link and the e-mail stay out of the logs

The link's secret part SHALL NOT be written to any record or log, and SHALL NOT be passed on to another site when the person follows a link from the page. The e-mail, also as a digest anybody can make, the name and the password SHALL NOT be written to a log.

#### Scenario: The link is opened

- **WHEN** a person opens the link and sets a name and a password
- **THEN** the helpdesk's log shows that a registration was completed, and holds neither the secret part, nor the e-mail, nor the name, nor the password
