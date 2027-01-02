# changed-address

Behavior contract for this source revision.

On a hosted installation (one with the store app's shared secret) an e-mail
address opens an account: the store app names a merchant by theirs, and Google
and a sign-up letter prove one. So a user has a new address only when one person
holds both, the letter sent to it and the session of that user. The operator's
view is in [app provisioning setup](../../app-provisioning-setup.md#a-persons-e-mail-address).

### Requirement: A changed address takes effect where its person is signed in

On a hosted installation, when a person who confirmed their e-mail address asks for another one, the user SHALL keep the old address until the link of the letter sent to the new one is opened in a browser that is signed in to the helpdesk as that very user. The profile page SHALL leave the person signed in, show the address they still have, and say that a letter was sent to the new one and that the old one works until its link is opened in this browser. Opening it there SHALL finish the change, and the person SHALL stay signed in and keep the password they have. Opened in any other browser, with nobody signed in or with somebody else, or by a program such as a mail scanner, the link SHALL change nothing and give no session, however often it is opened and by whichever of the helpdesk's addresses that take it.

There the link SHALL show a page that says to sign in with the address used until now and to open the link again in the same browser, and that nothing changes for a person who asked for nothing. The page SHALL be in English or Ukrainian by the browser, SHALL lead to the login page in that language and SHALL NOT say whose user it is.

The first confirmation of an address, the letter for a new password, and a change by the operator, in the super-admin console or through Chatwoot's platform API, SHALL need no session, as Chatwoot has them. An installation without the store app's secret SHALL have all of it as Chatwoot does.

#### Scenario: A person changes their address

- **WHEN** a person asks for another address in their profile, opens the letter's link on another device, where they are not signed in, and then in the browser they work in
- **THEN** the profile says that a letter was sent and shows the address they had, the other device shows the page with the words, and in the browser they work in the helpdesk opens under the new address, with which and the password they had they sign in later

#### Scenario: The owner of the address asked for nothing

- **WHEN** somebody enters a merchant's address as their own, the merchant opens the letter's link, and the store app then names the merchant for a store
- **THEN** the page says to close it, the user of whoever asked keeps the address they had, and the merchant gets a user of their own, who alone is in the store's account

#### Scenario: Somebody else is signed in

- **WHEN** the link is opened in a browser where another user of the helpdesk is signed in, and then in the browser of the person who asked
- **THEN** the first shows the page with the words and changes neither user, and the second finishes the change

### Requirement: The letter to a new address holds no words of whoever asked

On a hosted installation the letter to a new address SHALL greet its reader by that address. It SHALL hold neither the name of the person who asked nor the address they have, nor the name of their account.

#### Scenario: A name written like a message

- **WHEN** a person whose name reads like a message asks for another address
- **THEN** the letter to it holds nothing of that name

### Requirement: The links for a new password and a new address are read in the person's language

On every installation the letter with a link for a new password and the letter to a new e-mail address SHALL be in Ukrainian for a person whose interface language is Ukrainian ([interface-language](../interface-language/spec.md)): the language of their profile, else that of the account they work in. Everybody else SHALL get Chatwoot's letters, in English. The links SHALL be the same in both. On a hosted installation the letter to a new address SHALL say that its link is opened in the browser where the person is signed in. The first confirmation of an address SHALL stay Chatwoot's letter, its subject included.

#### Scenario: A person whose language is Ukrainian

- **WHEN** a person whose profile's language is Ukrainian asks for another address, and then for a new password on the login page
- **THEN** both letters are in Ukrainian, and the link of each does what that of the English letter does

### Requirement: One mailbox gets few letters to a new address

On a hosted installation one mailbox SHALL get at most 3 letters to a new address in an hour, whoever asks for them and however the address is spelled. Over it the change SHALL be refused with the reason, the person SHALL keep the address they have, and no letter SHALL be sent. A request that is refused for another reason SHALL NOT count.

#### Scenario: The fourth letter in an hour

- **WHEN** four people ask for the same address one after another
- **THEN** three letters go to it, and the fourth person is told to try again in an hour

### Requirement: Only a person of an account asks for another address

On a hosted installation a person who is in no account, such as after their account was deleted, SHALL NOT change their e-mail address: the request SHALL be refused with the reason and no letter SHALL be sent. A person who never confirmed the address they have SHALL be refused in the same way. Whoever is in an account asks within its letters of the day ([website-account](../website-account/spec.md)).

#### Scenario: A person in no account

- **WHEN** a person whose only account the operator deleted asks for another address, and later is in an account again and asks once more
- **THEN** the first request is refused with the reason and no letter goes, and the second sends the letter
