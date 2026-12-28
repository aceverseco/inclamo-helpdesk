# app-storefront-chat

Behavior contract for this source revision.

The store app is the Shopify app run by the operator of a hosted helpdesk. A
store whose helpdesk account was created on the app's request gets a website
inbox for its storefront chat, made together with the account. On the app's
signed request the helpdesk tells it the public values the chat widget needs,
so the app can show the widget through its own theme extension. The inbox is
an ordinary website inbox that belongs to the account's team. The calls
themselves are described in `docs/app-storefront-chat.md`.

### Requirement: A new account has its storefront inbox

When the helpdesk creates an account on the store app's request, it SHALL create in the same step a website inbox for the storefront, named after the store, with the store's own Shopify address as its website address. The account and the inbox SHALL be created together or not at all. The request and the answer that create the account SHALL NOT change because of it. An account that is restored after a suspension, or that already existed, SHALL NOT be given a new inbox by that request.

#### Scenario: The account is created

- **WHEN** the app's request creates an account for a store
- **THEN** the account has one website inbox named after the store, and the app's request for the storefront chat answers that it already existed and gives its website token

#### Scenario: A restored account whose inbox was deleted

- **WHEN** a store's suspended account, whose team had deleted the storefront inbox, is restored by the app's request
- **THEN** the account is active and has no storefront inbox until the app asks for one

### Requirement: The app's request finds or makes the storefront inbox

On a valid request from the store app for a store that has an active provisioned account, the helpdesk SHALL answer with the storefront inbox's website token and the address the widget is loaded from. When the account has no storefront inbox, the request SHALL make one, named after the account, with the storefront address the app gives or, when it gives none, the store's own Shopify address. The inbox SHALL be usable at once: a widget loaded with the answered values SHALL open a conversation in it. A request that gives a storefront address which does not read as an HTTPS address SHALL be refused and SHALL create nothing.

#### Scenario: An account without a storefront inbox

- **WHEN** the app sends a valid request for a store whose account has no storefront inbox, naming the storefront address
- **THEN** the answer says the inbox was created and gives its website token and the widget's address, and the inbox carries the named address

#### Scenario: No storefront address is given

- **WHEN** the app sends a valid request without a storefront address for a store whose account has no storefront inbox
- **THEN** the inbox is created with the store's own Shopify address

#### Scenario: A shopper writes through the answered values

- **WHEN** a page loads the widget with the answered website token and address and a shopper sends a message
- **THEN** a conversation with that message appears in the store's inbox

#### Scenario: The storefront address does not read

- **WHEN** the app sends a request whose storefront address is present and is not an HTTPS address
- **THEN** the request is refused with a reason and the account has no new inbox

### Requirement: A storefront inbox starts with settings a new store can keep

A storefront inbox the helpdesk makes SHALL start with the reply time "in a day", with business hours on, Monday to Friday from 9:00 to 17:00 in the account's time zone, and without the shopper's button that ends the conversation. While the account's time zone is not known, business hours SHALL stay off. Its look, greeting, starter buttons and voice SHALL be those of `default-website-widget`, and every other setting SHALL be what a website inbox made in the dashboard starts with. All of them SHALL be the team's to change, and the page of an inbox's business hours SHALL offer the inbox's own time zone whatever it is, so that saving something else there keeps it. The operator SHALL be able to give these settings once to the storefront inboxes made before a time the operator names; that SHALL change only what their team left as it was made, SHALL turn business hours on only where the account's AI agent answers in the inbox, and SHALL go on after an inbox it could not change and tell of it.

#### Scenario: The chat window of a new store

- **WHEN** the app's request creates an account for a store in the time zone America/New_York, and a shopper writes in its storefront chat
- **THEN** the inbox has the reply time "in a day" and business hours on in that time zone, and the shopper's window has no button that ends the conversation

#### Scenario: A time zone the page of business hours did not list

- **WHEN** an administrator of a store in the time zone America/Toronto saves another change on the page of the inbox's business hours
- **THEN** the page shows America/Toronto, and the inbox keeps that time zone

### Requirement: An account has one storefront inbox

The helpdesk SHALL keep at most one inbox per account as the storefront inbox made this way. A request for an account that has its storefront inbox SHALL answer with the same inbox and the same token, SHALL say it already existed, and SHALL NOT create an inbox or change its name or any of its settings, except its website address as "The storefront inbox carries the store's real address" allows. Two requests arriving together SHALL end with one inbox. Website inboxes the team made themselves SHALL NOT be counted, changed or reported.

#### Scenario: The request is repeated

- **WHEN** the app sends a second valid request for a store that already has its storefront inbox
- **THEN** the answer gives the same website token and says the inbox already existed, and the account still has one storefront inbox

#### Scenario: The team changed the inbox

- **WHEN** an administrator renamed the storefront inbox and changed its greeting, and the app sends the request again
- **THEN** the inbox keeps the administrator's name and greeting and the answer gives the same token

#### Scenario: The team has a website inbox of their own

- **WHEN** an account without a storefront inbox has a website inbox an administrator created by hand, and the app sends its request
- **THEN** a separate storefront inbox is created, the administrator's inbox is unchanged, and its token is not in the answer

#### Scenario: Two requests at the same moment

- **WHEN** two valid requests arrive together for a store whose account has no storefront inbox
- **THEN** both are answered with the same website token and the account has one storefront inbox

### Requirement: The storefront inbox carries the store's real address

The website address of a storefront inbox SHALL be the address last named for the store, until the team sets another. The inbox's address SHALL be taken as the store's when it is the store's Shopify address or the address last named for the store; any other address SHALL be taken as the team's and SHALL NOT be changed. A valid request from the app that names an address for a store whose inbox carries the store's address SHALL set the named address and SHALL answer exactly as for an inbox that existed. A request that names no address SHALL change no address. Setting the address SHALL change nothing else of the inbox: not its token, name, look, greeting, hours, members or allowed domains.

#### Scenario: A new store on its own domain

- **WHEN** the app creates the account of a store and then sends the request for its storefront chat naming the store's own domain
- **THEN** the answer says the inbox already existed and the inbox carries the store's own domain

#### Scenario: The store moves to another domain

- **WHEN** the inbox carries the domain last named for the store and the app names another
- **THEN** the inbox carries the new domain and the same token

#### Scenario: The store goes back to its Shopify address

- **WHEN** the inbox carries the store's own domain and the app names the store's Shopify address
- **THEN** the inbox carries the Shopify address

#### Scenario: The team set the address by hand

- **WHEN** an administrator set an address that is neither the store's Shopify address nor the one last named, and the app names a domain
- **THEN** the inbox keeps the administrator's address

#### Scenario: No address is named

- **WHEN** the inbox carries the store's own domain and the app sends the request without an address
- **THEN** the address stays as it was

#### Scenario: The team saves another address at the same moment

- **WHEN** an administrator's address is saved while the helpdesk is about to replace the store's old one
- **THEN** the administrator's address stays

### Requirement: The helpdesk finds the store's address by itself

At least once a day the helpdesk SHALL read the primary domain of every store that has an active account, a storefront inbox and a working store connection, and SHALL treat it as an address named for the store. The operator SHALL be able to run the same reading at once, for all stores or for one, and SHALL be told for each store whether the address was changed, was already right, was left because the team set it, or could not be read and why. A store whose address cannot be read SHALL keep its address and SHALL NOT stop the reading of the others. An answer that is not about the account's own store SHALL change nothing.

#### Scenario: An inbox made before this change

- **WHEN** a store on its own domain has an inbox that still carries its Shopify address and the reading runs
- **THEN** the inbox carries the store's own domain, without a request from the app

#### Scenario: The team's address is met by the reading

- **WHEN** the reading runs for a store whose team set its own address
- **THEN** the address stays and the operator is told it was left

#### Scenario: One store does not answer

- **WHEN** one store's connection is broken or Shopify does not answer for it
- **THEN** its address stays, the operator is told the reason, and the other stores are read

#### Scenario: The answer is about another store

- **WHEN** the account's store connection leads to a store other than the one the account was made for
- **THEN** the inbox's address stays and the operator is told why

### Requirement: Voice is served on the store's own pages only

The helpdesk SHALL ask for a voice session only for a page whose host is the host of the inbox's website address, with or without `www.`, or one of the inbox's allowed domains. While a storefront inbox carries the address last named for the store, a page on the store's Shopify address SHALL be served as well. Every other page SHALL be refused as another website, and the AI service SHALL NOT be called for it. A host that only contains, extends or shares the ending of the store's domain SHALL be refused.

#### Scenario: A shopper on the store's own domain

- **WHEN** the inbox carries the store's own domain, voice is offered, and a shopper on that domain presses "Talk to us"
- **THEN** the AI service is asked for a session

#### Scenario: A page on the store's Shopify address

- **WHEN** the inbox carries the store's own domain and "Talk to us" is pressed on a page of the store's Shopify address
- **THEN** the AI service is asked for a session

#### Scenario: A page on a similar address

- **WHEN** the inbox carries `https://example.com` and the page's host is `example.com.other.test`, `notexample.com` or `shop.example.com`
- **THEN** each is refused as another website and the AI service is not called

#### Scenario: The Shopify address under the team's own address

- **WHEN** the team set its own address and "Talk to us" is pressed on a page of the store's Shopify address
- **THEN** it is refused as another website, as before this change

### Requirement: Only public values leave the helpdesk

The answer SHALL hold the inbox's website token, the address the widget is loaded from, the inbox's identifier and its state, and nothing else of the inbox. It SHALL NOT hold the inbox's identity-verification key, its settings, its conversations, its contacts or its members.

#### Scenario: The answer is read

- **WHEN** the app receives the answer for a storefront inbox
- **THEN** it holds the website token, the widget's address, the inbox identifier and the state, and no identity-verification key, conversation, contact or member

### Requirement: The storefront inbox is an ordinary website inbox

The storefront inbox SHALL appear to the account's team as any website inbox: in the inbox list, in the website widget editor and in the native inbox settings, with the same rights. This capability SHALL NOT attach a bot to it: whether the AI agent answers in it is decided by the agent's connection and by the team on the "AI agent" page, and while no agent is connected its conversations SHALL go to the team. Settings the team publishes for it SHALL apply to the widget on the storefront on its next load, without a new request from the app and without a change in the theme.

#### Scenario: An administrator changes the launcher

- **WHEN** an administrator saves a new launcher position for the storefront inbox in the website widget editor
- **THEN** a newly loaded widget with the same token shows the launcher in the new position

#### Scenario: No agent is connected

- **WHEN** a shopper writes in the storefront inbox of an account whose AI agent has not been connected
- **THEN** the conversation is open for the team and is held for no bot

#### Scenario: An agent of the account sees the inbox

- **WHEN** a member of the storefront inbox opens the conversation list
- **THEN** the inbox is listed and its conversations open as in any website inbox

### Requirement: The app can ask about the storefront chat

The app SHALL be able to ask, with a signed request, whether a store has its storefront inbox, and SHALL be told its website token, the widget's address, the inbox identifier and the state, or that there is none. The state SHALL say whether a widget loaded now would be served: "active" when the account is active, "suspended" when it is not.

#### Scenario: A store with its storefront inbox

- **WHEN** the app asks about a store whose account is active and has its storefront inbox
- **THEN** the answer gives the token, the widget's address, the inbox identifier and the state "active"

#### Scenario: A store without one

- **WHEN** the app asks about a store whose account has no storefront inbox
- **THEN** the answer says there is none

### Requirement: A deleted storefront inbox is reported, not silently replaced

When the team deletes the storefront inbox, the helpdesk SHALL answer a status request as none, and a widget loaded with the old token SHALL NOT be served. A new inbox SHALL be made only on a new request that asks for one; it SHALL have a new token and none of the old inbox's conversations.

#### Scenario: An administrator deletes the inbox

- **WHEN** an administrator deletes the storefront inbox and the app asks about the store
- **THEN** the answer says there is none, and a page that still loads the widget with the old token shows no chat

#### Scenario: The app asks for the inbox again

- **WHEN** the app sends the request for a store whose storefront inbox was deleted
- **THEN** a new inbox is created, the answer says created and gives a token different from the old one

### Requirement: A suspended account has no storefront chat

While a store's account is suspended, a widget loaded with its token SHALL NOT be served and SHALL NOT accept messages, and a request to make the inbox SHALL be refused as the account is not active. The inbox, its token and its conversations SHALL be kept; when the account is restored the same token SHALL serve the widget again.

#### Scenario: The app was removed

- **WHEN** a store's account is suspended and a page loads the widget with its token
- **THEN** the widget is refused and no conversation is created

#### Scenario: The store returns

- **WHEN** the account is restored and a page loads the widget with the same token
- **THEN** the widget opens and a shopper who wrote before the suspension finds their earlier conversation

#### Scenario: A request for a suspended account

- **WHEN** the app sends the request for a store whose account is suspended
- **THEN** it is refused with the reason that the account is not active and nothing is created

### Requirement: The storefront chat calls follow the provisioning channel's rules

Requests about the storefront chat SHALL be accepted only under the same conditions as the other provisioning requests: signed with the shared secret over the time, the key, the method, the path and the body, with a key used once, and a correctly signed request under a key already used for another request refused as a reused key; limited, the request for the inbox counting on the same count for its store as the request for the account, and a repetition answered from the first answer not counting; marked, in every answer, as the answer of this installation's provisioning; recorded with the time, the store's domain and the outcome and without personal data; and absent on an installation that has no shared secret. A request for a store that has no provisioned account SHALL be answered that there is no account and SHALL create nothing.

#### Scenario: A request without a valid signature

- **WHEN** a request for a store's storefront inbox arrives with a signature made with another secret, or correctly signed under a key already used for another request
- **THEN** the first is refused as not authorised and the second as a reused key, and the account has no new inbox

#### Scenario: A store without an account

- **WHEN** the app sends a correctly signed request for a store that never had an account
- **THEN** the answer says there is no account, marked as the answer of this installation's provisioning, and no account and no inbox are created

#### Scenario: A self-hosted installation

- **WHEN** a request arrives at a storefront chat address of an installation that has no shared secret
- **THEN** it is answered as not found without the provisioning mark, and nothing is created
