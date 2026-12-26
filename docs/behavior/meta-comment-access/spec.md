# meta-comment-access

Behavior contract for this source revision.

Comments are enabled separately for each Facebook Page and for the Instagram account linked to it: what Meta lets the helpdesk do with them, and the setup that starts them. The guide is [meta-comments.md](../../meta-comments.md).

A source is a Facebook Page connected as an inbox, or the Instagram account linked to that Page. Access is what Meta says at that moment the helpdesk may do with a source's comments. A setup is an administrator's finished wizard for one source. How comments come in after that is described in [meta-comment-intake](../meta-comment-intake/spec.md).

### Requirement: Comment permissions are independent

In an account the installation offers comments to, an administrator SHALL see for each Page and linked Instagram account whether its comments can be received and answered, as Meta says it now and never guessed from an access that has not expired, and SHALL be able to request the missing permissions through Page login even when private messages work. That login SHALL ask for the permissions of a new connection and the three for comments; every other login SHALL ask for what it asked for before. A decline, a partial grant or a revocation SHALL disable only the affected operations of the affected source and SHALL say what to do. A login that allows less on the Page than the access the helpdesk holds, does not include the Page or is not accepted by Meta SHALL NOT replace that access. When Meta does not say what is allowed, the source SHALL be shown as not checked, not as access that was lost. Private messages SHALL be called unaffected only while the access still has what they need. No answer to the browser SHALL hold a token.

#### Scenario: Declined extension

- **WHEN** an administrator of a working Page logs in for comments and declines the new permissions, or only those for Instagram
- **THEN** what private messages need stays in place, comments cannot be set up for the denied source, and a login that would allow less than before is refused and the earlier access kept

#### Scenario: Independent sources

- **WHEN** Instagram comments lose their permission while Facebook comments of the same Page keep theirs
- **THEN** only the Instagram source is shown as stopped, with its choices kept and a login offered, and neither a token nor the name of a Meta permission is shown

### Requirement: A source starts with explicit setup

Each source SHALL receive comments only after an administrator has finished its wizard. Where the operator has the AI off for comments the wizard has nothing to choose ([meta-comment-agent](../meta-comment-agent/spec.md)); what follows about its choices is for every other account. Every time the wizard opens, checking by a person SHALL be selected; automatic sending SHALL require choosing it and at least one of two kinds of comments, questions about a product and requests for a link. Complaints, criticism, insults and requests for the team SHALL go to the team and spam SHALL be skipped. What happens to a comment the AI has no answer to SHALL be chosen in the wizard too, with giving it to the team selected at every opening; a source set up before there was that choice SHALL give it to the team. Closing the wizard before its last button SHALL change nothing. The start time SHALL be the server's and set once: repeating the same confirmation SHALL change nothing, and a different one for a source that has started SHALL be refused. What happens when the AI has no answer is the one choice an administrator SHALL be able to change after the start, at any time and whatever Meta allows then; changing it SHALL change nothing else of the setup and nothing of another source. The settings of private messages, including an AI agent that answers them, SHALL neither start a setup nor be changed by one. Renewing the access SHALL keep the choices and the start time. Removing the inbox SHALL end its setups.

#### Scenario: Direct already automatic

- **WHEN** the AI agent answers the private messages of a Page's inbox and an administrator opens the wizard of its Instagram account, looks at both ways and cancels
- **THEN** drafts, and the team for what the AI has no answer to, were selected at every opening, no comments are activated, and Direct stays automatic

#### Scenario: Grant renewed

- **WHEN** Facebook ends the access of a Page whose comments are set up and an administrator logs in again
- **THEN** both sources resume with their earlier choices and start time, and the Page's subscription to private messages is complete

#### Scenario: Non-admin request

- **WHEN** a member without administrative rights calls the setup, a change of it, the login or the subscription directly
- **THEN** the request is refused, and access, setups and subscription stay as they were

#### Scenario: Page connected anew

- **WHEN** a Page whose comments were set up is removed from the helpdesk and connected again
- **THEN** its comments are off, and the wizard begins with drafts and sets a new start time

### Requirement: Facebook is asked for comments only when they are wanted

The helpdesk SHALL take comments in only where it has the id and the secret of the installation's Facebook app, by which it knows Meta's notices and learns what an access allows; without them no comments SHALL be set up, asked for or taken from a notice, and what was set up SHALL wait unchanged. It SHALL ask Facebook to send the comments of a Page only while it takes comments in and a workspace the installation offers them to has set that Page up. A Page has one subscription for the whole installation: what the helpdesk writes there for comments SHALL keep the fields of private messages and every other field Facebook reports, and removing a Page from one workspace SHALL NOT end what another workspace receives whose access Facebook accepts for that Page. An inbox that only names the Page, with an access that has ended or is another Page's, SHALL neither count as having it nor be able to set its comments up; after a new login the Page SHALL be subscribed again. When Facebook refuses, the setup SHALL stay, the source SHALL be shown as not started with a way to try again, and the helpdesk SHALL also try again by itself every hour. A check that Facebook does not answer SHALL NOT turn a source that has started into one that has not.

#### Scenario: Helpdesk without the secret of the Facebook app

- **WHEN** the secret of the Facebook app is removed from a helpdesk where a Page's comments are set up, and notices signed with an empty secret arrive
- **THEN** the page says that comments do not come in and offers neither a setup nor a login, the notices change nothing, Meta is asked nothing, and with the secret back everything goes on from the same setup

#### Scenario: Facebook does not start sending comments

- **WHEN** Facebook refuses the subscription after an administrator has finished the wizard
- **THEN** the source is shown as not started with its choices kept, private messages and the Instagram source are unaffected, and trying again starts it with the same start time

#### Scenario: One Page in two workspaces

- **WHEN** a Page is connected in two workspaces and one of them removes it
- **THEN** private messages of the other stay subscribed, and comments go on exactly when the other has set them up
