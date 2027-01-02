# account-without-store

Behavior contract for this source revision.

An account that was made for a website (`website-account`) and has no Shopify
store finishes its setup and works without being asked for a store it does not
have.

### Requirement: What counts as an account without a store

The helpdesk SHALL treat an account as one without a store while it is a website account (`website-account`), has no store connection, working or broken, and is not tied to a store by the store app or the operator. It SHALL decide this from its own records, never from what a browser sends. Every other account SHALL keep the setup and the surfaces it had, including an account from the Shopify app whose store is not connected yet, an account an operator made by hand in the console, and every account of a self-hosted installation. When the account gets a store while its dashboard is open, the open page SHALL show what is about the store from its next answer about a conversation's orders on, without a reload.

#### Scenario: An account from the Shopify app that is not connected yet

- **WHEN** an administrator of an account made by the store app, with no connection yet, opens setup and a conversation
- **THEN** setup asks for the store, and the Orders section says the store is not connected, as before

#### Scenario: A website account gets a store

- **WHEN** a website account that finished its setup gets a store connection
- **THEN** the Orders section and the store's settings pages are shown, and setup is not complete until the store and both reviews of order rights are done

#### Scenario: A store comes while the dashboard is open

- **WHEN** a website account gets a store connection while a member has a conversation open
- **THEN** once the page has read the conversation's orders again, the Orders section and the purchase statistics are there and the store's settings pages are in the menu, without a reload

#### Scenario: The store connection breaks

- **WHEN** the store connection of a website account stops working
- **THEN** the account still counts as one with a store and shows the broken connection

### Requirement: Setup is finished without a store

For an account without a store, setup SHALL have three steps: website, channels and team, verification. It SHALL be ready when the account has at least one channel, the AI's phone inbox not counted, and SHALL ask for no store and no review of order rights. Its first and its last step SHALL state that the AI agent is not connected while it is not. They SHALL add what an administrator can do about it only where that is what keeps the agent from answering, as the page of the AI agent has it ([website-account-agent-connection](../website-account-agent-connection/spec.md)): that it needs a published article to answer from, or that one an administrator disconnected can be connected again. For an account the store app says it does not serve, and while there is no answer about the agent, they SHALL say no more than that the team answers. The last step SHALL state that the helpdesk cannot see whether the chat's code is on the website, and, once the AI is connected, where a conversation is that the AI answers first.

#### Scenario: A person finishes setup without a store

- **WHEN** the administrator of a website account, with its website inbox, opens setup and completes it
- **THEN** setup is complete, no step named Shopify, and the page says that the AI is not connected, what it needs, and that nobody can see from here whether the chat's code is on the website

#### Scenario: The AI is not served to the account

- **WHEN** the store app says that it does not serve the AI to the account, and the administrator opens setup
- **THEN** the page says that the AI agent is not connected and that the team answers, and asks for no article

#### Scenario: No channel is left

- **WHEN** the account's only inbox was deleted and a request to complete setup is sent
- **THEN** it is refused, setup is not complete, and the page asks for a channel

#### Scenario: An old link to a step that is not there

- **WHEN** the administrator opens setup at the address of the Shopify step
- **THEN** the website step is shown

### Requirement: Setup gives the chat's code for the person's own site

The website step SHALL show the code of the account's website inbox, the address of the site it is for, a way to change that address, and a button that copies the code. The code SHALL be the same as on the widget's settings page. With several website inboxes the step SHALL show the oldest and lead to the widget settings for the others. When the browser does not let the page copy, the code SHALL be left selected and the button SHALL NOT say "copied", here and on the widget's settings page, and in an account without a store the page SHALL say that nothing was copied. The step SHALL NOT say or suggest that the code was found on the site. For an account without a website ([website-account-agent-connection](../website-account-agent-connection/spec.md)) it SHALL show the chat's link in place of the code and the address.

#### Scenario: The code is copied

- **WHEN** the administrator of an account made for `example.com` presses the copy button in the website step
- **THEN** the clipboard holds the code of that account's website inbox, and the step names `https://example.com`

#### Scenario: The browser refuses to copy

- **WHEN** the browser refuses access to the clipboard and the administrator presses the copy button
- **THEN** the page says that the code was not copied, the code is selected, and the button does not say "copied"

#### Scenario: The website inbox was deleted

- **WHEN** the account has no website inbox
- **THEN** the step shows no code, says that there is no website chat, and leads to adding a channel

### Requirement: Store-only surfaces are not shown

For an account without a store, the helpdesk SHALL NOT show: the Orders section of a conversation, in the sidebar or under Manage; the widgets "Orders" and "Purchase statistics", in a conversation, in the personal layout or in the administrator's; the settings pages for order rights, rule presets and discount codes in the menu; the AI's order rights on the AI agent page; and any way to connect Shopify. For a post or Reel it SHALL offer a link and no product, on the Posts & Reels page and beside the comments. A conversation of TikTok Shop or of a marketplace SHALL keep the section of that platform. A hidden page SHALL keep its address. Saved layouts SHALL NOT be changed. While the helpdesk does not know yet whether the account has a store, or could not learn it, it SHALL show what it showed before.

#### Scenario: A conversation from the website chat

- **WHEN** an administrator and an agent of an account without a store open a conversation
- **THEN** neither sees an Orders section, purchase statistics or a way to connect Shopify, and the customer's details, labels, assignment and history are there

#### Scenario: A TikTok Shop conversation

- **WHEN** an agent of an account without a store opens a conversation of a connected TikTok Shop
- **THEN** the buyer's TikTok Shop orders are shown, and in a conversation of a marketplace what its dialog is about

#### Scenario: The settings menu

- **WHEN** an administrator of an account without a store opens the settings
- **THEN** the menu has no order rights, rule presets or discount codes, and the AI agent page has no order rights

#### Scenario: A post of the account's Facebook Page

- **WHEN** a member of an account without a store opens the choice for a post of its Facebook Page
- **THEN** a link can be saved for the post, no product is offered, and nothing says that a store is to be connected

#### Scenario: Arranging widgets

- **WHEN** a member of an account without a store opens the widget layout and moves the customer profile down by one
- **THEN** no order widget is listed, the profile moves past the next listed widget or stays when it is the last one, and the saved places of the order widgets are kept

#### Scenario: The question fails

- **WHEN** the dashboard cannot learn whether the account has a store
- **THEN** the surfaces are shown as before, and the dashboard asks again the next time it is opened

### Requirement: Store queues start hidden

A website account SHALL get the eight ready queues, with "Delivery", "Cancellation", "Damage", "Missing parts" and "Return" hidden and the other three shown. An administrator SHALL be able to show and hide each as in any account. The helpdesk SHALL NOT change that choice later, also not when a store is connected.

#### Scenario: A new website account

- **WHEN** a person who signed up on the website opens the workspace
- **THEN** the navigation lists "Urgent", "Handed over by AI" and "Overdue" and none of the five store queues

#### Scenario: An administrator shows a store queue

- **WHEN** the administrator shows "Delivery" and the ready queues are installed again
- **THEN** "Delivery" stays in everybody's navigation and the other four stay hidden

#### Scenario: A store's account

- **WHEN** the store app creates an account
- **THEN** its navigation lists all eight ready queues
