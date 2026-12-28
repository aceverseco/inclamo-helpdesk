# widget-voice-availability

Behavior contract for this source revision.

Keeps a website from offering a voice call that nobody can answer: hides the
"Talk to us" button of the website widget (capability
`website-widget-experience`) while the AI service says that it can take no
calls, brings it back by itself, and says why where the merchant sets the button
up. The calls are §1.5 and §5.8 of `docs/ai-connector.md`; the state is kept on
the account's AI agent connection. How many minutes of voice an account has, and
when they are used, only the AI service knows.

### Requirement: The AI service can say that voice is off

The AI service SHALL be able to tell the helpdesk, with its connection's credential, that voice is off until a moment or until it says otherwise, and that voice is available again. While voice is off the "Talk to us" button SHALL NOT be shown in any inbox of the account, without an explanation to the visitor; the widget SHALL request nothing for voice; the chat SHALL work as before; and a press on a page opened earlier SHALL be refused without asking the AI service. At the named moment the button SHALL come back by itself. A repeated message SHALL change nothing. A message with another credential, or one that does not read, SHALL be refused and SHALL change nothing. A new connection SHALL start with voice available. Every other condition of the button SHALL stay as it was.

#### Scenario: The month's minutes are used

- **WHEN** the AI service says voice is off until the first of the next month because the allowance is used
- **THEN** visitors see no button until then, and the chat works

#### Scenario: The next month begins

- **WHEN** that moment passes and nothing else was said
- **THEN** visitors see the button on the next page load

#### Scenario: The merchant moves to a paid plan

- **WHEN** voice is off and the AI service says it is available
- **THEN** visitors see the button on the next page load

#### Scenario: A page opened before

- **WHEN** a visitor presses the button on a page that was loaded before voice went off
- **THEN** they are told in words, the chat keeps working, and the AI service is not asked

#### Scenario: Another account's credential

- **WHEN** the message comes with the credential of another account's connection
- **THEN** it is refused and voice stays as it was

#### Scenario: The account is connected again

- **WHEN** voice is off, the AI agent is disconnected and connected again
- **THEN** visitors see the button on the next page load

### Requirement: A refusal at the press hides the button for an hour at most

When the AI service answers a press with "not available now" (`409`), the helpdesk SHALL hide the button for new page loads until the moment the answer names, and for at most one hour; without a moment, for one hour. A cap on calls, an error or no answer SHALL NOT hide it. A refusal SHALL NOT replace, shorten or lengthen a state the AI service changed after the press began.

#### Scenario: A refusal at the press

- **WHEN** a visitor presses the button and the AI service answers `409`
- **THEN** that visitor is told voice is not available now, and for the next hour, or until the named moment if it is sooner, new page loads show no button

#### Scenario: The AI service's message overtakes the refusal

- **WHEN** a visitor presses the button, the AI service says voice is off until the first of the next month, and only then the press is answered with `409`
- **THEN** the button stays hidden until the first of the next month, and does not come back after an hour

#### Scenario: Voice becomes available during a press

- **WHEN** voice was off until a moment that has just passed, a visitor presses, the AI service says voice is available, and only then that press is answered with `409`
- **THEN** visitors see the button on the next page load

#### Scenario: The AI service does not answer

- **WHEN** a visitor presses the button and the AI service gives no answer in time
- **THEN** that visitor is told voice is not available now, and the next page load shows the button

### Requirement: The merchant sees why the button is hidden

While voice is off, the widget editor SHALL tell an administrator of an account that is offered voice that visitors do not see the button, and why: that the month's voice minutes are used, with the date the button comes back, when the AI service said so; otherwise that voice is not available now. It SHALL say so in the words its language files hold for each of the two, and SHALL show nothing in the place of words they do not hold. The switch SHALL stay as the administrator set it.

#### Scenario: The minutes are used

- **WHEN** voice is off until the first of the next month because the allowance is used, and an administrator opens the editor
- **THEN** the editor names that date, once its language files hold the words for it, and the switch is still on

#### Scenario: Another reason

- **WHEN** voice is off without a moment, and an administrator opens the editor
- **THEN** the editor says that voice is not available now, once its language files hold the words for it

### Requirement: The operator can follow the state

The helpdesk SHALL write one log line for each change of the state and for each message it refused, with the account, the state, the reason's code and the moment, and without a credential or anything about a visitor. A reason that is not a short code SHALL be written as `other`.

#### Scenario: A merchant asks where the button went

- **WHEN** a merchant says the button is gone and the operator looks at the log for that account
- **THEN** there is a line with the time, the reason and the moment voice comes back
