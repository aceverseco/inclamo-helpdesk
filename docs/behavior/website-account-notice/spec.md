# website-account-notice

Behavior contract for this source revision.

Keeps the store app informed of every account that was made for a website and
not for a store (`website-account`), so that both sides hold the same accounts,
states and user limits, and the operator sees when they do not. The contract
between the two is `docs/app-website-account.md`; the settings, the alarms and
the commands are in `docs/app-provisioning-setup.md`.

### Requirement: Every website account is told to the store app

The helpdesk SHALL tell the store app of each website account (`website-account`) that it is active, suspended or erased, by the contract `docs/app-website-account.md`. A change SHALL be sent within 2 minutes while the app answers. The request SHALL carry the account's id, the helpdesk's address, the state, the account's creation time and the site's address, and no name, e-mail or account name. An account of any other origin SHALL never be sent. Sign-up, suspension and deletion SHALL NOT wait for the app or fail because of it.

#### Scenario: A person signs up

- **WHEN** a person creates an account on the website
- **THEN** within 2 minutes the app is sent a signed request with the state "active" and that account's creation time, and nothing about the person

#### Scenario: The app is down during sign-up

- **WHEN** the app does not answer while a person signs up, and answers again two hours later
- **THEN** the person works in the account all that time, and the app is told without anybody's help

#### Scenario: Accounts made before the app was told of any

- **WHEN** website accounts exist from before this behaviour was installed
- **THEN** each of them is told to the app

#### Scenario: A store's account

- **WHEN** the store app creates an account and the operator suspends it
- **THEN** no request about that account is sent by this contract

### Requirement: The app is told the site's address, and when it changes

The site's address SHALL be the `https:` origin of the account's oldest website inbox, or none. When it changes, the app SHALL be told the new one within 2 minutes while it answers.

#### Scenario: The address is corrected

- **WHEN** an administrator changes the address of the website inbox from `https://old.example` to `https://new.example`
- **THEN** the app is sent a request with `https://new.example` and the account's present state

#### Scenario: The app does not read the address yet

- **WHEN** the app's answer does not name the address
- **THEN** the state counts as told, and the address is sent again the next day

### Requirement: The app is told the state as it is

Each attempt SHALL send the account's state at that moment. For one account at most one request SHALL be under way. Attempts to tell the same state SHALL carry one request id, with a new time and signature each; another state SHALL get another id. "Erased" SHALL be sent only after the app confirmed "suspended", also when the account was deleted while active. What this needs SHALL be kept when the account itself is gone, and removed once the app confirmed the erasure.

#### Scenario: Suspended and restored

- **WHEN** the operator suspends a website account and restores it a day later
- **THEN** the app is told "suspended", then "active"

#### Scenario: An active account is deleted

- **WHEN** the operator deletes a website account that is active
- **THEN** the app is told "suspended" and, after it confirmed that, "erased", both with the creation time sent before

#### Scenario: The state changes before the app answered

- **WHEN** the app has not accepted "active" yet and the operator suspends the account
- **THEN** the next attempt says "suspended" under a new request id

### Requirement: Only a readable confirmation counts

The app SHALL count as told only when it answers with success, for this account, and names the state that was sent, or says that it holds nothing for a suspended or erased account. The helpdesk SHALL then apply the user limit in the answer, when there is one. On no answer, or a server error that names no time to wait, it SHALL try up to 3 times, 1 and 3 seconds apart, waiting at most 10 seconds for each answer. After that, and after any other refusal, it SHALL try again within a day at the latest, and not before the time the app named. It SHALL stop for an account the app says belongs to another merchant, has another creation time or was erased.

#### Scenario: The app confirms

- **WHEN** the app answers "created" with a limit of 5 users
- **THEN** the account has a limit of 5 users and no further request is sent until its state changes

#### Scenario: The app asks to wait

- **WHEN** the app answers that it is unavailable and names 60 seconds
- **THEN** the next attempt comes no sooner than 60 seconds later, with the same request id

#### Scenario: A page instead of an answer

- **WHEN** the request is answered with success and a page that is not the contract's answer
- **THEN** the app does not count as told and the request is tried again

#### Scenario: The app erased the account

- **WHEN** the app answers that the account was erased, while it is active in the helpdesk
- **THEN** no further attempt is made for it, the account goes on working, and the operator is alarmed

### Requirement: The operator sees what the app was not told

The operator SHALL be alarmed when a request is refused for a reason a repeat does not cure, when it stopped for an account, when an account has waited more than 24 hours, and when website accounts exist while the app's address or the shared secret is not set. There SHALL be at most one line a day for one reason, with the number of accounts. A command SHALL print how many website accounts are told as active and as suspended, how many wait and since when, and which stopped and why, and SHALL be able to start a stopped one again. Alarms, records and logs SHALL hold account ids, states, codes and times, and no secret, signature or personal data.

#### Scenario: The shared secret differs

- **WHEN** the app refuses the signature of requests for three accounts on one day
- **THEN** the operator gets one line that names the reason and three accounts, and the accounts go on working

#### Scenario: The app's address is not set

- **WHEN** a website account exists and the installation has no address of the store app
- **THEN** the operator is alarmed that day, and the command names the missing setting

#### Scenario: Both sides are compared

- **WHEN** the operator runs the command
- **THEN** it prints the numbers of active and suspended website accounts the app confirmed, to be compared with the app's own daily count
