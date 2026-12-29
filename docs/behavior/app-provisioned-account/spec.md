# app-provisioned-account

Behavior contract for this source revision.

The store app is the Shopify app run by the operator of a hosted helpdesk. On
its signed request the helpdesk creates a Shopify store's account and the
account's first administrator, keeps one account per store, suspends it when
the app is removed and restores it when the app returns. The calls themselves
are described in `docs/app-provisioning.md`.

### Requirement: The app's request creates an account for a store

On a valid request from the store app naming a Shopify store and a person, other than one that sets up no password, the helpdesk SHALL create an account named after the store and make that person its administrator, and SHALL answer with the account's identifier and the helpdesk's address. The account SHALL be usable at once: no operator action and no email SHALL be needed for it to exist. A request that lacks the store's domain, the person's email or the statement that Shopify verified that email SHALL be refused and SHALL create nothing.

#### Scenario: A store without an account

- **WHEN** the app sends a valid request for `example-store.myshopify.com` naming a staff member with a verified email
- **THEN** the answer says an account was created and gives its identifier and the helpdesk's address, the account carries the store's name, and the staff member is its administrator

#### Scenario: The email is not verified

- **WHEN** the app sends a request that names an email without stating that Shopify verified it
- **THEN** the request is refused with a reason, and no account and no user exist for that store or email

#### Scenario: The store's domain is not a Shopify domain

- **WHEN** the app sends a request whose store is not a `myshopify.com` domain
- **THEN** the request is refused with a reason and nothing is created

### Requirement: A store has one account

The helpdesk SHALL keep at most one account per Shopify store, recognised by the store's permanent `myshopify.com` domain whatever its letter case. A request for a store that already has an account SHALL answer with that account, SHALL say it already existed, and SHALL NOT create an account or change its name. Every answer to the request SHALL say whether the person it names is a user of the account. Two requests for the same store arriving together SHALL end with one account.

#### Scenario: The request is repeated

- **WHEN** the app sends a second valid request for a store that already has an account, naming its administrator
- **THEN** the answer gives the same account identifier, says the account already existed and that the person is a user of it, and the installation has one account for that store

#### Scenario: Two requests at the same moment

- **WHEN** two valid requests for the same new store arrive together
- **THEN** both are answered with the same account identifier and the installation has one account for that store

#### Scenario: Another person asks for a store that has an account

- **WHEN** the app sends a valid request for a store that already has an account, naming a staff member who is not a user of that account
- **THEN** the answer gives the existing account and says that the staff member is not a user of it, and that staff member is not made a user of it

### Requirement: The first administrator is the person the app names

The administrator SHALL be created with the name and the email the app gives, as a confirmed user whom no password signs in until they set one; when the app gives no name, or the email for one, the part of the email before the @ SHALL serve as the name, since visitors of the store read it. When the installation already has a confirmed user with that email, that user SHALL be made administrator of the new account and SHALL keep their password, their sessions, their other accounts and their roles in them. When the installation has a user with that email who never confirmed it, the helpdesk SHALL first make that user safe as "An unconfirmed user is made safe before it is given anything" says, and then make them administrator. The helpdesk SHALL NOT send a confirmation or an invitation letter for an account created this way.

#### Scenario: A person new to the installation

- **WHEN** an account is created for a staff member whose email no user has
- **THEN** a confirmed user with that name and email exists as administrator of the new account, no password signs them in yet, and no letter was sent

#### Scenario: A person the installation already knows

- **WHEN** an account is created for a staff member whose email belongs to a confirmed user of another account
- **THEN** that user is administrator of the new account, is still a member of the other account with the same role, is still signed in where they were, and signs in with the same password as before

#### Scenario: The app gives no name

- **WHEN** an account is created for a staff member new to the installation and the app gives no name, or an empty one
- **THEN** that person is created with the part of their email before the @ as their name and is administrator of the new account

#### Scenario: The email was registered by somebody else

- **WHEN** a stranger registered the merchant's email with a password of their own and never confirmed it, and the app then sends a valid request naming that email
- **THEN** the merchant is administrator of the store's account, and the stranger's password signs nobody in, before and after the merchant comes in from Shopify

### Requirement: A new administrator can set a password of their own

When a request creates a user, or makes an unconfirmed one safe, the answer SHALL carry a one-time link on which that person sets a password for the helpdesk, so they can sign in on the login page as well as from the Shopify admin. The link SHALL work once and only for a limited time, and SHALL set a password for that user only. Because the answer that carried a link may be lost, a request that finds or restores the account SHALL carry a new link when the person it names is a user of the account who has never signed in, and the earlier link SHALL then stop working, except on a request that sets up no password (see "A request can leave the person's way in alone"). No link SHALL be given for a person who has signed in, for a person who is not a user of the account, for a confirmed user the installation already had when the account is created, or in a repeated answer after the link's time has passed. A link SHALL NOT be written to any record or log, the stored answers included.

#### Scenario: The new administrator sets a password

- **WHEN** an account is created for a person new to the installation and they open the link from the answer and enter a password
- **THEN** they sign in on the helpdesk's login page with their email and that password and see the new account

#### Scenario: The link is used twice

- **WHEN** the link from the answer is opened again after a password was set with it
- **THEN** it is refused and the password is unchanged

#### Scenario: A person the installation already knew gets no link

- **WHEN** an account is created for a staff member whose email belongs to an existing confirmed user
- **THEN** the answer carries no password link and that user's password is unchanged

#### Scenario: A person whose email was registered but never confirmed gets a link

- **WHEN** an account is created for a staff member whose email belongs to a user who never confirmed it, and they open the link from the answer and enter a password
- **THEN** they sign in on the login page with that password, and the password set at the registration is refused

#### Scenario: The first answer was lost

- **WHEN** the app asks again, under a new key, for a store whose account was created for a person who has not signed in yet
- **THEN** the answer says the account existed and carries a new link, the first link no longer sets a password, the new one does, and once that person has signed in no answer carries a link for them

#### Scenario: The link's time has passed

- **WHEN** the link from the answer is opened after its time has passed
- **THEN** it is refused, no password is set, and the person can still get in from the Shopify admin

### Requirement: An unconfirmed user is made safe before it is given anything

When a valid request of the store app gives something to a user who never confirmed the email, the helpdesk SHALL first confirm that user without a letter and make useless all that anybody held for them: the password, the sessions, the API key, the key of live updates, push subscriptions, the second factor, a pending change of email, and every confirmation or password link sent before. It SHALL do all of it or nothing. A user the request gives nothing SHALL NOT be touched.

#### Scenario: The stranger holds a session and an API key

- **WHEN** a stranger's registration of the merchant's email left them a session and an API key, and the app then sends a valid request naming that email
- **THEN** the next call with that session and the next call with that API key are refused, and neither reads anything of the store's account

#### Scenario: The stranger turned on a second factor

- **WHEN** the unconfirmed user has a second factor, and the merchant comes in from Shopify
- **THEN** the merchant is signed in without a code

#### Scenario: The stranger asked to move the user to their own email

- **WHEN** a change of email to the stranger's address is pending on the unconfirmed user, the app sends its request, and the stranger then opens the letter
- **THEN** the letter's link is refused and the user keeps the merchant's email

#### Scenario: A request of the stranger is under way

- **WHEN** the stranger's request to change the password, the email, the second factor or the API key, or to delete the user, was let in before the user was made safe and is still running
- **THEN** it is refused and changes nothing

#### Scenario: A page of the stranger is under way

- **WHEN** the stranger's request to read their profile or anything else, or to open a live connection, was let in before the user was made safe and is answered after it
- **THEN** the answer is a refusal, with no API key, no key of live updates and nothing of the store's account in it

#### Scenario: The stranger's letter is opened at the same moment

- **WHEN** the letter that moves the user to the stranger's email is opened just before the app's request that makes or restores the store's account, naming the merchant's email, looks for that user
- **THEN** the store's account goes to a new user with the merchant's email, and that request gives the user who moved away nothing
- **AND** a request that finds the account there is, or asks for an entry, is answered that the person is no user of it, and carries no link and no address

#### Scenario: The user was about to be deleted

- **WHEN** an administrator removed the user, confirmed or not, from their last account, and the app's request makes them the store's administrator before the helpdesk has deleted them
- **THEN** they are not deleted and stay the store's administrator

#### Scenario: The person is no user of the account there is

- **WHEN** the store has an account, and the app's repeated request names an unconfirmed user who is not a user of it
- **THEN** the answer says so and carries no link, and that user is as they were

#### Scenario: Half-way failure

- **WHEN** a request fails after the user was made safe and before the account exists
- **THEN** nothing of it is kept, and the same request sent again does the whole

#### Scenario: Two requests at the same moment

- **WHEN** two valid requests naming the same unconfirmed user arrive together
- **THEN** the user is made safe once, and a password link given by the first is not broken by the second unless the second carries a newer link

### Requirement: Accounts an unconfirmed user never said yes to are left

When an unconfirmed user is made safe, the helpdesk SHALL end their membership of every account somebody added them to and of every account that is not a store's, and SHALL keep the others with their role, and so a place they have in the account they are given or let into now. It SHALL NOT delete an account or its content.

#### Scenario: The account made at the registration

- **WHEN** the stranger's registration made an account of its own, and the app then sends a valid request naming that email
- **THEN** the merchant sees the store's account and not the stranger's one, and the stranger's account still exists

#### Scenario: An account that added the person

- **WHEN** another account that requires a second factor added the unconfirmed user as an agent, and the app sends a valid request naming their email
- **THEN** they are administrator of the store's account and in no other, and come in from the store app without a second factor

### Requirement: Making a user safe is recorded without personal data

The helpdesk SHALL record each time it made a user safe, with the time, the store's domain, the request and the identifiers of the user and the account, and SHALL write to its log the identifiers of the accounts the user left. Neither SHALL hold an email, a name, a password, a key or a link.

#### Scenario: The operator looks for it

- **WHEN** the app's request met an unconfirmed user
- **THEN** the provisioning record has one entry that says so beside the entry of the request itself, and no email or name is in it

### Requirement: Only the app can ask

Every provisioning request SHALL be signed with the secret the hosted helpdesk shares with the app, over the request's time, its key, its method and address and its exact body, and SHALL carry a key that is used once. The helpdesk SHALL refuse as not authorised a request whose signature does not match or whose time is more than five minutes from its own, without saying which of the checks failed. A correctly signed request whose key it has already seen with a different request SHALL be refused as a reused key. The helpdesk SHALL create or change nothing for a refused request. A repetition that arrives while the first request is still being answered SHALL get the first answer if it is ready within a few seconds, and otherwise SHALL be told to try again later. The secret SHALL never appear in an answer or in a log.

#### Scenario: A request without a valid signature

- **WHEN** a request for a new store arrives with a signature made with another secret
- **THEN** it is refused as not authorised and no account exists for that store

#### Scenario: A stale request

- **WHEN** a correctly signed request arrives with a time ten minutes in the past
- **THEN** it is refused as not authorised and nothing is created

#### Scenario: The same request delivered twice

- **WHEN** the app delivers the same signed request, with the same key and body, a second time within five minutes
- **THEN** the second answer is the same as the first and nothing is created a second time

#### Scenario: A key reused for another store

- **WHEN** a correctly signed request reuses an earlier request's key with a different store
- **THEN** it is refused as a reused key, not as unauthorised, and no account exists for the second store

### Requirement: Requests are limited

The helpdesk SHALL limit how many provisioning requests it accepts in a period, for the installation as a whole and for one store, and SHALL answer a request over the limit by saying when to try again, without creating anything. A repetition answered from the first request's answer SHALL NOT count against a limit, and the removal notice SHALL NOT be limited.

#### Scenario: Too many requests

- **WHEN** valid requests for new stores arrive faster than the installation's limit
- **THEN** the requests over the limit are answered with the time to try again and no account exists for their stores

### Requirement: Removing the app suspends the account

On the app's signed notice that a store removed the app, the helpdesk SHALL suspend that store's account: its users SHALL NOT be able to open it, and messages arriving for its inboxes SHALL NOT be accepted into it. Nothing of the account SHALL be deleted. A notice for a store without an account, or for an account already suspended, SHALL be answered as done.

#### Scenario: The app is removed

- **WHEN** the app sends a valid removal notice for a store whose account has conversations
- **THEN** the account is suspended, its administrator can no longer open it, and its conversations, contacts and settings are still stored

#### Scenario: The notice is repeated

- **WHEN** the app sends the removal notice for the same store again
- **THEN** it is answered as done and the account is still suspended with its data

#### Scenario: A user of two accounts

- **WHEN** the account of one store is suspended and its administrator is also a member of another store's account
- **THEN** they can still open the other account

### Requirement: Installing again restores the same account

A valid provisioning request for a store whose account is suspended, other than one that sets up no password, SHALL make that account active again with everything it held, SHALL answer with the same account identifier, and SHALL say the account was restored. The person named in the request SHALL be its administrator afterwards, whether or not they were a user of it before. A person who is not a user of the account SHALL take a place under the account's user limit: when the account has as many users as that limit allows, the request SHALL be refused with a reason that says so, the account SHALL stay suspended, an erasure already scheduled for it SHALL stay scheduled, and nobody SHALL be added to it or removed from it.

#### Scenario: The store installs the app again

- **WHEN** the app sends a valid request for a store whose account was suspended with twelve conversations
- **THEN** the answer gives the earlier account identifier and says it was restored, and the administrator finds the twelve conversations

#### Scenario: Another person installs again

- **WHEN** the app sends a valid request for a store with a suspended account, naming a staff member who was never its user
- **THEN** the account is active again and that staff member is one of its administrators, next to the earlier ones

#### Scenario: A new person installs again into a full account

- **WHEN** the app sends a valid request for a store whose suspended account has as many users as its limit allows, naming a staff member who is not one of them
- **THEN** the request is refused with a reason that says the account has no place left, the account stays suspended with any erasure already scheduled for it, and one of its users can still restore it with the same users as before, which withdraws the erasure

### Requirement: The app sets how many users an account may have

The app MAY state in its request how many users the store's account may have, a whole number from 1 to 1000, or that it may have any number. The helpdesk SHALL keep the limit each request states, from the account's creation on, SHALL keep the limit the account has when a request states none, and SHALL refuse a request whose limit is anything else, changing nothing. Every user of the account SHALL count towards its limit, administrators and agents alike; agent bots SHALL NOT count. While the account has as many users as its limit allows, those who were invited and have not answered included ([account-invitation](../account-invitation/spec.md)), an invitation of another person SHALL be refused with a text that names the limit and the way to more users, and nobody SHALL be invited. The helpdesk SHALL NOT remove a user to bring an account under its limit.

#### Scenario: A store on a plan of five users

- **WHEN** the app's request for a new store states a limit of five users, and the account's administrator invites four people and then a fifth
- **THEN** the four are invited, the fifth invitation is refused with a text that names the plan's five users and a paid plan, and once the four said yes the account has five users

#### Scenario: The store moves to a plan without a limit

- **WHEN** the app sends the request again for that store, stating that the account may have any number of users, and the administrator invites another person
- **THEN** that person becomes a user of the account by their yes

#### Scenario: An account has more users than its new limit

- **WHEN** the app states a limit of five users for a store whose account has seven
- **THEN** all seven are still users of the account, and an invitation of an eighth person is refused

#### Scenario: A limit that does not read

- **WHEN** the app's request states a limit of zero users for a store whose account has a limit of five
- **THEN** the request is refused with a reason, and the account's limit is still five

### Requirement: A request can leave the person's way in alone

The app MAY state in its request that the request sets up no password. For a store that has an account and has not removed the app the helpdesk SHALL then keep what the request states of the account, its user limit among it, as on any other request, SHALL say whether the person it names is a user of the account, and SHALL do nothing to that person: the answer SHALL carry no link, a link they have SHALL go on working, their password, sessions and keys SHALL NOT change, an unconfirmed user SHALL NOT be confirmed or made safe, and no letter SHALL be sent. Because an account that is made or restored is given to the person named, such a request SHALL be refused, with a reason that says which, for a store that has no account, whose account is being erased or was erased, or whose account is suspended because the app was removed; nothing SHALL be created, restored or changed then, and an erasure already scheduled SHALL stay scheduled. A request whose statement is neither yes nor no SHALL be refused, changing nothing. A request without the statement, or one that says it does set up a password, SHALL be answered as the other requirements say.

#### Scenario: The person has a link they have not opened

- **WHEN** an account was created for a person who has not opened the link of the answer yet, and the app states another user limit in a request that sets up no password
- **THEN** the answer says that the account existed and that the person is a user of it and carries no link, the account has the new limit, and the link of the first answer sets a password

#### Scenario: The person has not confirmed the email

- **WHEN** a request that sets up no password names a user of the account who has not confirmed the email
- **THEN** the answer says that they are a user of the account and carries no link, and they are still unconfirmed, with a letter that still works

#### Scenario: The person is no user of the account

- **WHEN** a request that sets up no password names a staff member who is not a user of the store's account
- **THEN** the answer says so and carries no link, the account has the limit the request states, and nobody was created or added to it

#### Scenario: The store has no account

- **WHEN** the app sends a request that sets up no password for a store without an account
- **THEN** it is refused with a reason that says the store has none, and no account and no user exist for that store or email

#### Scenario: The app was removed from the store

- **WHEN** the app sends a request that sets up no password for a store whose account is suspended
- **THEN** it is refused with a reason that says so, and the account stays suspended until a request without that statement restores it

#### Scenario: A statement that does not read

- **WHEN** a request for a store with an account says neither yes nor no about setting up a password, and states another user limit
- **THEN** it is refused with a reason, and the account's limit and the person's link are as they were

### Requirement: The app can ask what a store has

The app SHALL be able to ask, with a signed request, whether a store has an account, and SHALL be told the account's identifier, whether it is active or suspended, and when it was created, or that there is none. The answer SHALL NOT include users, conversations or any shopper's data.

#### Scenario: A store with an active account

- **WHEN** the app asks about a store whose account is active
- **THEN** the answer gives the account identifier, the state "active" and the creation time, and nothing about its users or conversations

#### Scenario: A store without an account

- **WHEN** the app asks about a store that never had an account
- **THEN** the answer says there is none, and is marked as the answer of this installation's provisioning

### Requirement: Provisioning exists only where the operator enabled it

An installation without the shared secret SHALL answer every provisioning address as an address that does not exist, and SHALL offer no other way to create an account without an operator. Public sign-up SHALL stay as the installation set it. Where provisioning is enabled, every answer of a provisioning address SHALL carry a mark that says it comes from this installation's provisioning, so that the app tells "no account" from "no provisioning here".

#### Scenario: A self-hosted installation

- **WHEN** a request arrives at a provisioning address of an installation that has no shared secret
- **THEN** it is answered as not found without the provisioning mark, whatever its signature, and nothing is created

### Requirement: Every provisioning attempt is recorded without personal data

The helpdesk SHALL record each provisioning request and removal notice with its time, the store's domain and its outcome (created, existed, restored, suspended, refused, limited). The record SHALL NOT hold the person's name or email, the signature or the secret.

#### Scenario: A refused request is recorded

- **WHEN** a request with a wrong signature arrives for a store
- **THEN** a record exists with the time, the store's domain and the outcome "refused", and without an email, a name or a signature
