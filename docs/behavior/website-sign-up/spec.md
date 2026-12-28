# website-sign-up

Behavior contract for this source revision.

Lets a person create an account in a hosted helpdesk on its own page, without a
Shopify store, while every installation that did not open this stays closed and
nobody gets a user on a mailbox that may not be theirs. The operator's settings
are in
[app provisioning setup](../../app-provisioning-setup.md#sign-up-on-the-website).

### Requirement: Website sign-up is closed unless the operator opens it

Creating an account on the sign-up page SHALL be possible only on a hosted installation (one with the store app's shared secret), only with a way of signing up that the operator switched on, and only while everything that way needs is set: the Google client, both captcha keys, the addresses of the terms and of the privacy policy, the version of the terms, and working request limits. By default no way SHALL be on. Each way SHALL have a switch of its own; in this version there is one, Google. While no way is open the sign-up address SHALL be answered as an address that does not exist, and no page SHALL link to it; while one is, the login page SHALL. When a way is switched on and something is missing, it SHALL stay closed, and the operator SHALL be able to read which setting is missing, without its value.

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

On a hosted installation Chatwoot's own registration SHALL create no user and no account by any of its addresses, whatever the installation's stored setting for it says. On any other installation it SHALL be as Chatwoot has it.

#### Scenario: The stored setting is turned on

- **WHEN** Chatwoot's sign-up setting is turned on in the super-admin console of a hosted installation, and a stranger sends a registration with an email and a password
- **THEN** it is answered as not found and no user exists with that email

### Requirement: The sign-up page is ours

The page SHALL carry the product's name and look, SHALL be shown in English or Ukrainian by the visitor's browser with a way to change it, and SHALL ask for the address of the person's website. It SHALL link to the operator's terms and privacy policy and SHALL NOT link to Chatwoot's. It SHALL offer only the ways that are open.

#### Scenario: A visitor with a Ukrainian browser

- **WHEN** a visitor whose browser prefers Ukrainian opens the page
- **THEN** the page is in Ukrainian, and the account they create has Ukrainian as its language

#### Scenario: The website's address does not read

- **WHEN** a visitor enters something that is not a website's address and continues
- **THEN** the page says so, keeps what was entered, and nobody is sent to Google

### Requirement: The terms are accepted before and the acceptance is kept

An account SHALL be created only after the person ticked that they accept the terms, in the version shown to them. The helpdesk SHALL keep, for each account made this way, who accepted, when, which version, and the way of signing up. A form that carries another version than the current one SHALL accept nothing and SHALL show the page again.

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

When the email belongs to no user, one pass SHALL make one website account as [website-account](../website-account/spec.md) describes it, for the address given on the page, in the page's language and with the name Google gives, and SHALL sign the person in and show the account. No letter SHALL be needed or sent. An address of a free mail service SHALL be accepted.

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

When the email belongs to a user who has an account of their own, as [website-account](../website-account/spec.md) defines it, the sign-up page SHALL sign that user in to it and create nothing, and SHALL leave their password, accounts and roles as they were. No second user SHALL ever be made for an email.

#### Scenario: A merchant from Shopify opens the sign-up page

- **WHEN** a merchant whose store's account was made by the Shopify app signs up with Google under the same gmail address
- **THEN** they are signed in to the store's account, the installation has no new account, and their password still works

#### Scenario: The same person signs up again

- **WHEN** a person who signed up a month ago completes the sign-up page again for another website
- **THEN** they are signed in to the account they have, and no second one exists

### Requirement: An invitation does not keep anybody from signing up

When a user has no account of their own, because they were only invited somewhere or belong to no account, the sign-up page SHALL create one for them, as for a new person, and SHALL show it to them. Every invited membership SHALL stay with its role. When an account of theirs requires a second factor they have not set, they SHALL be taken to set a password and the second factor, and SHALL find their own account after it.

#### Scenario: A stranger invited the address

- **WHEN** an administrator of another website account added a person's gmail address as an agent, no letter was opened, and that person signs up with Google for `example.com`
- **THEN** they are administrator of a new account "example.com" and see it first, no password anybody set before works, and they are still an agent of the other account

#### Scenario: An invited colleague who works there

- **WHEN** a person who works as an invited agent of a store signs up with Google for a website of their own
- **THEN** they get an account of their own, and their place in the store's account is unchanged

#### Scenario: The stranger's account requires a second factor

- **WHEN** a stranger's account that requires a second factor invited the address, and the person signs up with Google
- **THEN** their own account is created, and they are in it after they set a password and a second factor

### Requirement: Robots and floods are stopped

Every attempt to sign up SHALL pass the captcha before the person is sent to Google; an answer the captcha service does not confirm, or no answer from that service, SHALL stop the attempt. The helpdesk SHALL accept at most 5 attempts from one network address in 30 minutes and SHALL create at most 50 website accounts in a day (UTC), those the operator makes not counted; the operator SHALL be able to change both numbers. Signing in SHALL NOT be stopped by the day's number. An email of a throw-away service, or of a domain the operator blocked, SHALL create nothing. When the day's number is reached, the person SHALL be told to come back, and the operator SHALL be alarmed once that day.

#### Scenario: The captcha service does not answer

- **WHEN** the captcha service gives no answer within 5 seconds
- **THEN** the page asks to try again and nobody is sent to Google

#### Scenario: The sixth attempt

- **WHEN** a sixth attempt comes from one network address within 30 minutes
- **THEN** it is refused with the time to try again, and an attempt from another address passes

#### Scenario: The day's number is reached

- **WHEN** the day's number of website accounts was made today and another person completes Google
- **THEN** no user and no account are created for them, the page says to come back, one alarm reached the operator, and people who have an account still sign in

### Requirement: Attempts are recorded without personal data

The helpdesk SHALL write one log line for each attempt to sign up that came back from Google and each one it refused before, with the outcome and, when there are any, the numbers of the user and the account. The line SHALL NOT hold an email, a name, a website's address, Google's answer or a secret, and neither SHALL the request log.

#### Scenario: An outcome is looked up

- **WHEN** a person says they could not sign up
- **THEN** the operator finds a line with the time and the reason, and no email in it
