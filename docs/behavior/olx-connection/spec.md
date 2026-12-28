# olx-connection

Behavior contract for this source revision.

An administrator connects a seller's OLX account by signing in at OLX, so that
the account's chats get an inbox of their own. What
[marketplace-connection](../marketplace-connection/spec.md) says about who may do
it, the new inbox, disconnecting and deleting holds here too. How it is set up
and used: [marketplaces.md](../../marketplaces.md).

### Requirement: OLX is offered only with an application of the installation

The helpdesk SHALL offer OLX only for the countries whose OLX application the operator has entered, and SHALL connect every seller of a country through that one application. It SHALL refuse any other country before anybody is sent to OLX.

#### Scenario: A country without an application

- **WHEN** an administrator asks through the API to connect an OLX account of Poland on an installation that has only the application for Ukraine
- **THEN** the helpdesk refuses, says that OLX of this country is not offered here, and gives no address to sign in at

### Requirement: An account is connected by signing in at OLX

The helpdesk SHALL send the administrator to OLX to sign in and allow the access, and SHALL say beforehand what OLX will ask for and what the helpdesk uses. It SHALL accept the return once, within thirty minutes, and only in the browser and from the administrator that started. Before saving anything it SHALL read the account and its chats at OLX. It SHALL create the inbox only when both were readable, and otherwise say in plain words what to do.

#### Scenario: An administrator connects an OLX account

- **WHEN** an administrator starts connecting, signs in at OLX and allows the access
- **THEN** the Marketplaces page shows the account as connected and says that buyers are on the other side, and the account of the helpdesk has an inbox named after OLX and the seller, unticked on the "AI agent" page

#### Scenario: The seller declines at OLX

- **WHEN** the person at OLX does not allow the access
- **THEN** the page says that OLX gave no access and offers to start again, and no inbox exists

#### Scenario: The return address is opened in another browser

- **WHEN** the address OLX returns to is opened in a browser that did not start connecting
- **THEN** nothing is connected, OLX is not asked for access, and the page says to start again

#### Scenario: OLX does not accept the code

- **WHEN** OLX refuses the code it returned with, because it was used or is older than ten minutes
- **THEN** the page says that OLX did not confirm the sign-in and offers to start again, and no inbox exists

#### Scenario: The application may not read chats

- **WHEN** OLX confirms the sign-in but refuses the application the account's chats
- **THEN** the page says that the operator of the installation has to settle this with OLX, and no inbox exists

### Requirement: One OLX account has one inbox

An OLX account SHALL be connected to one account of the installation at a time. Connecting it again SHALL bring back its earlier inbox. When a connection is renewed and another OLX account signs in, the helpdesk SHALL change nothing.

#### Scenario: An account connected elsewhere on this installation

- **WHEN** an administrator signs in at OLX with an account that another account of the helpdesk has connected
- **THEN** the page says that it is connected elsewhere on this installation, without naming where, and no inbox exists

#### Scenario: An account disconnected earlier is connected again

- **WHEN** an administrator disconnects an OLX account and signs in at OLX with the same one
- **THEN** it is connected with its earlier inbox and there is no second one

#### Scenario: Another OLX account signs in while connecting again

- **WHEN** an administrator presses "Sign in again" beside one OLX account and signs in at OLX with another
- **THEN** the page says which account this connection belongs to, nothing about it has changed, and the other account has no inbox

### Requirement: The access stays secret

The helpdesk SHALL store the access OLX gives encrypted, and SHALL NOT return it, the code or the application's secret in any page, answer or address. It SHALL NOT ask for the OLX password.

#### Scenario: The access is not shown

- **WHEN** an administrator has connected an OLX account and reads the page, its address and the list of connections through the API
- **THEN** none of them holds the access, the code or the application's secret
