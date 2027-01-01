# google-sign-in

Behavior contract for this source revision.

Lets a person who already belongs to an account of a hosted helpdesk come in
with Google instead of a password, without weakening who may come in, while an
installation that did not set it up stays as it was. The installation's
settings are in
[app provisioning setup](../../app-provisioning-setup.md#signing-in-with-google).

### Requirement: The login page offers Google and creates nothing

On a hosted installation (one with the store app's shared secret) where our Google client is set and request limits work, the login page SHALL offer to sign in with Google. A user of an account who comes back from Google SHALL be signed in, with their password, accounts and roles as they were. An e-mail no user has, or whose user belongs to no account, SHALL create nothing here. While a way of signing up on the website is open, with Google or by e-mail ([website-sign-up](../website-sign-up/spec.md)), it SHALL lead to the sign-up page with a line that says there is no account yet; otherwise it SHALL lead back to the login page with a line that says there is no account. A user the login page would refuse SHALL be refused here too.

#### Scenario: A merchant from Shopify comes back

- **WHEN** a merchant with a gmail address, whose store's account was made by the Shopify app, presses "Sign in with Google" and chooses that address
- **THEN** they are signed in to the store's account, and their password still works

#### Scenario: A person who signed up on the website comes back

- **WHEN** a person who signed up with Google presses "Sign in with Google" a month later
- **THEN** they are signed in to their account without a password

#### Scenario: An unknown e-mail on the login page

- **WHEN** sign-up is closed and a person whose e-mail no user has presses "Sign in with Google"
- **THEN** no user and no account are created, and the login page says there is no account with this e-mail

#### Scenario: An unknown e-mail while sign-up is open

- **WHEN** sign-up is open and a person whose e-mail no user has presses "Sign in with Google"
- **THEN** no user and no account are created, and they see the sign-up page with a line that says there is no account yet

### Requirement: Sign-in with Google is closed unless the operator sets it up

While the hosted mark, one of the client's two values or the request limits are missing, the login page SHALL be what it was, the addresses of this way SHALL be answered as addresses that do not exist, and the operator SHALL be able to read which setting is missing, without its value. When Google refuses the client itself to the helpdesk, such as a wrong secret, nobody comes in this way, so the operator SHALL be alarmed, once a day, and the status command SHALL show the last such refusal, its time and what to compare until Google takes the client again.

#### Scenario: Nothing is set

- **WHEN** somebody opens the login page of an installation without our Google client
- **THEN** there is no Google button, and the page loads nothing from Google

#### Scenario: The client's secret is missing

- **WHEN** the operator set the client's id only
- **THEN** the page has no button, and the status command names the missing setting

#### Scenario: Google refuses the client

- **WHEN** Google refuses the client's secret and two people come back from Google
- **THEN** both are told to try again, one alarm that names the settings and the redirect address reaches the operator, and the status command shows the refusal until a person comes in with Google again

### Requirement: Google proves the e-mail and gives nothing else

The helpdesk SHALL ask Google for the person's identity, e-mail and name only, and SHALL accept them only when Google's answer was made for this helpdesk, for this attempt and for the browser that started it, names an e-mail as verified, and is used for the first time. An attempt SHALL be usable for 15 minutes. This SHALL NOT make the helpdesk offer to connect a Google mailbox, and nothing of Google's answer SHALL be kept on the user.

#### Scenario: The e-mail is not verified

- **WHEN** Google answers with an e-mail it does not call verified
- **THEN** nobody is signed in

#### Scenario: The answer is opened in another browser

- **WHEN** a stranger starts an attempt and makes another person's browser open the address Google returned to
- **THEN** that browser is not signed in

#### Scenario: The answer is opened twice

- **WHEN** the address Google returned to is opened a second time
- **THEN** it signs nobody in

#### Scenario: The person cancels at Google

- **WHEN** the person declines on Google's page
- **THEN** they are back on the page they came from, and nothing changed

### Requirement: Google's word is taken only for mailboxes Google runs

The helpdesk SHALL act on an e-mail from Google only when the address is at gmail.com or Google names the Workspace it belongs to. For any other address, verified or not, nobody SHALL be signed in and nothing SHALL be created or changed; the person SHALL be told to use their password, in the same words whether or not a user has that address.

#### Scenario: A Google account over somebody else's mailbox

- **WHEN** Google verifies an address of a domain it does not host, and a user of the helpdesk has that address
- **THEN** nobody is signed in and the login page asks for the password

#### Scenario: A Workspace address

- **WHEN** a user's address belongs to a Google Workspace and Google names that Workspace in its answer
- **THEN** the user is signed in

### Requirement: An unconfirmed user is made safe before they come in

When the e-mail belongs to a user who never confirmed it, the helpdesk SHALL first make them safe as [app-provisioned-account](../app-provisioned-account/spec.md), "An unconfirmed user is made safe before it is given anything", says, and then treat them as any user. When they are not let in after all, they SHALL be left exactly as they were.

#### Scenario: An invited colleague who has not answered

- **WHEN** an administrator invited a gmail address, and that person presses "Sign in with Google" before they answered, and again after their yes
- **THEN** the login page first says that there is no account with that address and nothing is made, and the invitation still works; after the yes they are signed in to the account, with the role they were given

#### Scenario: A password set by a stranger

- **WHEN** a stranger registered somebody's gmail address with a password of their own and never confirmed it, and the owner says yes to an invitation and signs in with Google
- **THEN** the owner is signed in, and the stranger's password is refused

### Requirement: The second factor is not skipped

A user with two-factor authentication SHALL be asked for the code before a session exists. A user who has to turn it on because an account of theirs requires it SHALL NOT be signed in; they SHALL be given the helpdesk's page to set a password, by a link that works once, and from there set the second factor up. Their old password SHALL stay until they set another.

#### Scenario: A user with a second factor

- **WHEN** a user who turned on two-factor authentication signs in with Google
- **THEN** the login page asks for their code, and without it no session exists

#### Scenario: An account requires a second factor

- **WHEN** a person without a password belongs to an account that requires a second factor, has none yet, and signs in with Google
- **THEN** they set a password, then the second factor, and only then are in the account

### Requirement: Attempts are limited and recorded without personal data

The helpdesk SHALL accept at most 30 attempts from one network address in 5 minutes. An IPv6 address SHALL count by its network (/64), which one visitor has to themselves. It SHALL write one log line for each attempt that came back from Google, with the outcome and, when there are any, the numbers of the user and the account. No log SHALL hold an e-mail, a name, Google's answer, a token, a link or a secret.

#### Scenario: Too many attempts

- **WHEN** a thirty-first attempt comes from one network address within 5 minutes
- **THEN** it is refused, and an attempt from another address passes

#### Scenario: An outcome is looked up

- **WHEN** a person says they could not sign in with Google
- **THEN** the operator finds a line with the time and the reason, and no e-mail in it
