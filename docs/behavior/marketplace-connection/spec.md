# marketplace-connection

Behavior contract for this source revision.

An administrator connects a shop on a marketplace to the helpdesk with a key of
that platform, so that the shop's dialogs get an inbox of their own, and ends
that connection. How it is set up and used: [marketplaces.md](../../marketplaces.md).

### Requirement: Only platforms the operator lists are offered

The helpdesk SHALL offer for connection only the platforms named in the installation's setting, and SHALL refuse to connect any other. With an empty setting and no connected shop the page SHALL NOT be in the settings menu. Taking a platform off the setting SHALL leave its connected shops working, and they can still be given a new key or disconnected.

#### Scenario: A platform that is not listed

- **WHEN** an administrator of an installation whose setting is empty asks to connect a Prom shop through the API
- **THEN** the helpdesk refuses, says the platform is not offered here, and creates nothing

#### Scenario: A platform taken off the list keeps its shops

- **WHEN** the setting becomes empty after a shop was connected
- **THEN** the page still shows the shop and lets an administrator disconnect it, and offers no new connection

### Requirement: Only administrators manage connections

The helpdesk SHALL show the page and accept its requests from administrators of the account only.

#### Scenario: An agent looks for the page

- **WHEN** an agent opens the settings menu and then the page's address
- **THEN** the menu has no such entry, the page does not open, and the same request through the API is refused

### Requirement: A shop is connected with a key the platform accepted

Before saving anything the helpdesk SHALL read the shop's dialogs, or the orders they belong to, with the given key. It SHALL create the inbox only when the platform answered, and otherwise say in plain words whether the key is wrong, a right is missing, or the platform did not answer. The page SHALL say who is on the other side: the buyer, the platform's operator or the platform's support. A shop SHALL be connected once on the installation: the same key SHALL be refused, and so SHALL another key of the shop where the platform tells which shop a key belongs to.

#### Scenario: An administrator connects a shop

- **WHEN** an administrator enters the shop's name and a key the platform accepts
- **THEN** the page shows the shop as connected and says that buyers are on the other side, and the account has an inbox named after the platform and the shop

#### Scenario: The platform does not know the key

- **WHEN** the platform refuses the key
- **THEN** the form says the key is wrong or out of date, keeps the shop's name, and no inbox exists

#### Scenario: The key may not read dialogs

- **WHEN** the platform accepts the key but refuses it the dialogs
- **THEN** the form names the right to open in the platform's cabinet, and no inbox exists

#### Scenario: The platform does not answer

- **WHEN** the platform gives no answer in time
- **THEN** the form says so and offers to try again, and no inbox exists

#### Scenario: The same key in another account

- **WHEN** an administrator of another account enters a key that is already connected
- **THEN** the form says the shop is connected elsewhere on this installation, without naming where, and no inbox exists

#### Scenario: Another key of a connected shop

- **WHEN** a shop with dialogs of several buyers is connected, and an administrator enters another key of it as a new shop
- **THEN** the form says the shop is already connected on this installation, and there is no second inbox

### Requirement: The key is a secret

The helpdesk SHALL store the key encrypted and SHALL NOT return it, or a part of it, from any page or answer. Without the installation's encryption keys it SHALL refuse to connect a shop.

#### Scenario: The key is not shown again

- **WHEN** an administrator opens the page after connecting, and reads the list of connections and the inbox through the API
- **THEN** neither holds the key, and the field for a new key is empty

### Requirement: The new inbox is the team's

A new marketplace inbox SHALL NOT be given to the AI agent by itself. The administrator ticks it on the "AI agent" page, as any other inbox; the marketplaces page SHALL NOT bring the AI up.

#### Scenario: A new inbox in an account with an AI agent

- **WHEN** an administrator connects a shop in an account whose AI agent answers in other inboxes
- **THEN** the "AI agent" page lists the new inbox unticked, and the marketplaces page has no text about the AI

### Requirement: The key can be replaced

An administrator SHALL be able to give a connected shop another key. The new key SHALL be checked as at connection. The inbox, its conversations and its settings SHALL stay. When the new key is not accepted, or the platform tells that it belongs to another shop, the old one SHALL stay in use.

#### Scenario: A new key for the same shop

- **WHEN** an administrator gives a connected shop another key the platform accepts
- **THEN** the shop stays connected with the same inbox, the page shows the end date given with the new key, and that key cannot be connected a second time

#### Scenario: The new key is refused

- **WHEN** the platform refuses the new key
- **THEN** the form says so, and the shop stays connected with the old one

#### Scenario: The new key belongs to another shop

- **WHEN** an administrator gives a shop with dialogs of several buyers a key of another such shop
- **THEN** the form says the key belongs to another shop, and the shop stays connected with the old key and the same inbox

### Requirement: The end of the key is announced

When the administrator gave the date the key ends, the page SHALL warn from 14 days before it and SHALL say how to act. The section beside every conversation of the shop SHALL say it to the team for the same days, and SHALL say so as well when the platform has refused the key.

#### Scenario: The key ends in five days

- **WHEN** a shop is connected with an end date five days ahead
- **THEN** the page says the key ends in 5 days and offers to enter a new key or a new date

### Requirement: A shop can be disconnected and connected again

Disconnecting SHALL erase the key and keep the inbox with its conversations; those the AI agent had SHALL go to the team. Giving a disconnected shop a key again SHALL bring back the same inbox. Deleting the inbox SHALL end the connection and erase the key, and the shop SHALL then be free to connect anew.

#### Scenario: An administrator disconnects a shop

- **WHEN** an administrator disconnects a shop and confirms
- **THEN** the page shows it as disconnected, its inbox and conversations are still there, and the platform is asked nothing more with that key

#### Scenario: A disconnected shop is connected again

- **WHEN** an administrator gives a disconnected shop a key the platform accepts
- **THEN** the shop is connected with its earlier inbox

#### Scenario: The inbox is deleted

- **WHEN** an administrator deletes the inbox of a connected shop
- **THEN** the page no longer lists the shop, and the same key can be connected again

### Requirement: Nobody writes first from the helpdesk

The helpdesk SHALL NOT offer a marketplace inbox for starting a conversation with a contact.

#### Scenario: Starting a conversation with a contact

- **WHEN** an agent starts a new conversation from a contact's page and looks at the inboxes offered
- **THEN** the marketplace inbox is not among them
