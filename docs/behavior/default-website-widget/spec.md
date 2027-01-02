# default-website-widget

Behavior contract for this source revision.

A new account of a hosted helpdesk, one the operator's store app made or one
that belongs to a website (`website-account`), gets a website chat that is
ready to use: a look, voice switched on and, in English and in Ukrainian, a
greeting and starter buttons in the account's language. Every part of it is the
merchant's to change. The words and the accounts that may offer voice are the
operator's (`docs/website-widget.md`).

### Requirement: A new hosted account's website inbox starts ready

When a hosted installation makes the website inbox of a new account, for an account with a store or without one, the inbox SHALL start with the default look: header colour `#1F2937`, launcher on the right with the chat icon and no title, 20 px from the side and the bottom, light theme, the account's language, shown on all pages, no help links, no header logo, and voice switched on. It SHALL start with the reply time, business hours and conversation settings a storefront inbox starts with (`app-storefront-chat`). The start SHALL be the same with a store and without one, but for the starter buttons, and the account, the inbox and its settings SHALL be created together or not at all.

#### Scenario: A store gets its helpdesk

- **WHEN** the store app creates an account and a page loads the widget of its storefront inbox
- **THEN** the widget has the default look, and the editor shows the same values

#### Scenario: Voice is on from the start

- **WHEN** an administrator of a new account that is on the operator's voice list opens the editor
- **THEN** the switch of the "Talk to us" button is on

#### Scenario: The settings cannot be saved

- **WHEN** saving the widget's settings fails while the account is being created
- **THEN** no account and no inbox remain, and the app's repeated request makes both

### Requirement: The greeting and the starters are neutral and in the account's language

A new inbox SHALL start with the operator's approved greeting and at most three starter buttons in the account's language, chosen by whether the account has a store. They SHALL name no company, promise no time of reply, and mention neither voice nor AI. There SHALL be approved texts in English and in Ukrainian. When there is no approved text in the account's language, the inbox SHALL start without a greeting and starters, never with another language's, and the log SHALL say so.

#### Scenario: A Ukrainian account

- **WHEN** there are approved texts in Ukrainian and an account in Ukrainian is created
- **THEN** its greeting and starters are the approved Ukrainian texts

#### Scenario: A language without texts

- **WHEN** there are no approved texts in German and an account in German is created
- **THEN** its widget has the default look and voice on, and no greeting and no starters

#### Scenario: A shopper presses a starter

- **WHEN** a shopper presses a starter of a new store's widget
- **THEN** the starter's message opens an ordinary conversation in the inbox

### Requirement: The merchant can change or switch off everything

Every value a new inbox starts with SHALL be the team's to change in the widget editor and the inbox's settings, greeting and starters included, and voice once the operator's list names the account: until then the editor has no switch for it and no visitor sees the button. The helpdesk SHALL NOT set any of them again.

#### Scenario: The merchant turns voice off

- **WHEN** an administrator switches the "Talk to us" button off and saves, and the app sends its requests again
- **THEN** the switch stays off and visitors see no button

#### Scenario: The merchant changes the look and the texts

- **WHEN** an administrator changes the colour, removes the greeting and disables the starters
- **THEN** the widget shows the administrator's choice on its next load

### Requirement: What exists stays as it is

Installing this version SHALL change no inbox that exists. Giving older storefront inboxes the settings of a new store (`app-storefront-chat`) SHALL NOT give them the default look, texts or voice. A website inbox made by hand in the dashboard, and every inbox of a self-hosted installation, SHALL start as before: with Chatwoot's colour, without a greeting and starters, and with voice off.

#### Scenario: An account from before

- **WHEN** the helpdesk is upgraded and the operator gives the older storefront inboxes the settings of a new store
- **THEN** their colour, greeting, starters and voice are what they were

#### Scenario: An inbox made by hand

- **WHEN** an administrator adds a website inbox in the dashboard
- **THEN** it starts with the usual colour, without starters, and with voice off

### Requirement: Voice on does not promise a button

For an account that starts with voice on, the conditions of the "Talk to us" button SHALL stay what they are for every inbox (`website-widget-experience`): the operator's list names the account and the account's connected AI agent answers in the inbox. While one of them is missing the widget SHALL show no button and no explanation, and the chat SHALL work. An empty list SHALL mean no account. When the missing condition is met, the button SHALL appear without a step by the merchant.

#### Scenario: No agent yet

- **WHEN** a new account has voice on, is on the list and has no connected AI agent
- **THEN** visitors see no button and can write in the chat, and the editor says that the agent does not answer in this website

#### Scenario: The account is not on the list

- **WHEN** a new account has voice on and the operator's list does not name it
- **THEN** visitors see no button

#### Scenario: The operator adds the account

- **WHEN** the operator adds that account to the list and its agent answers in the inbox
- **THEN** visitors see the button on the next page load, without a step by the merchant
