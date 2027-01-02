# website-account-agent-connection

Behavior contract for this source revision.

Where the AI agent of an account that belongs to a website (`website-account`)
gets its answers: how the site becomes articles of the account's help center, who
can see them, what the store app is sent, and what the person is told. The contract
between the two is section 10 of `docs/app-website-account.md`.

### Requirement: The published articles of the account are the agent's only source

For a website account the helpdesk SHALL send the store app the account's published articles, as they are live, by the contract `docs/app-website-account.md`. A change SHALL be sent within 2 minutes while the app answers and names no later time. An app that did not answer SHALL be tried again after a minute, and then each time after twice as long, an hour at most; once it answers the question of the AI agent's page, what waits for it SHALL be sent within 2 minutes. Drafts and unpublished changes SHALL NOT be sent, nor anything about the person. No article of any other account SHALL be sent.

#### Scenario: An article is published

- **WHEN** an administrator publishes an article
- **THEN** within 2 minutes the app is sent the account's published articles with this one among the first

#### Scenario: An edit is not published yet

- **WHEN** an administrator types into a published article and does not publish the changes
- **THEN** the app is sent nothing, and the page of the AI agent counts the article as one with unpublished changes

#### Scenario: The last article is deleted

- **WHEN** the only published article is deleted
- **THEN** the app is sent an empty set

#### Scenario: The app does not take articles yet

- **WHEN** the app's answer has no word for the articles
- **THEN** the account's state counts as told, and the articles are sent again the next day

### Requirement: What does not fit is left out whole and by name

Titles and texts SHALL be 40,000 characters together at most, of 500 articles at most. Articles SHALL be taken whole: first those a person wrote or changed, the last changed first, then the untouched ones from the site. One that does not fit SHALL be passed over and the next tried.

#### Scenario: More text than fits

- **WHEN** the published articles have 45,000 characters together and a person has just written one of them
- **THEN** that one is sent, what does not fit is left out whole, and the page of the AI agent names it

### Requirement: Every website account has a help center that is closed to strangers

A website account SHALL have one help center from the start, closed. While it is closed, no public address SHALL show any of it: not by its slug, by a domain, in a list, in a search, or through the chat. Our preview link of one article SHALL keep working for its time, and SHALL open that article's page alone. An inbox of any account SHALL take a help center of its own account alone. Help centers of all other accounts SHALL work as before.

#### Scenario: A stranger looks for the articles

- **WHEN** the site was moved and the help center is closed, and somebody asks for its home, a category, an article, its lists, its search or its sitemap
- **THEN** each answers 404 without a word of the articles

#### Scenario: The closed help center is attached to the chat

- **WHEN** an administrator attaches the closed help center to the website chat and a visitor's page asks for the chat or its configuration
- **THEN** neither answer names the help center or an article

#### Scenario: A store is connected by hand

- **WHEN** an administrator of a website account connects a Shopify store with its credentials
- **THEN** the help center stays closed, a suspension still closes an open one, and the agent goes on answering from the articles

### Requirement: Only the account opens its help center, and a suspension closes it

An administrator SHALL be able to open and close the help center with one switch. Before it opens, a question SHALL name the address and the number of articles and, while pages of a site are still to come, say that they will be public too; before a site is moved into an open one, a question SHALL say that its pages will be public at once. The help center of a suspended website account SHALL be shown to nobody outside. The analytics an administrator added to it SHALL be on its pages on a domain of its own alone, and not at the helpdesk's address. On an installation whose accounts the store app makes, the same SHALL hold for the help center of any account.

#### Scenario: The help center is opened

- **WHEN** an administrator turns the switch on and confirms
- **THEN** the published articles can be read by everybody at the named address

#### Scenario: A complaint about a stranger's site

- **WHEN** the operator suspends an account whose help center is open
- **THEN** its articles can be read by nobody outside, and its chat is not served

### Requirement: A site is moved into articles only when somebody asks

An account made with a site SHALL ask for the first move by itself. After that only an administrator's button SHALL ask for one. An account SHALL have three moves in 24 hours at most. Another address of the site SHALL move nothing by itself. Each page the app hands over SHALL become one published article in the account's own help center, and never in one a person made. The same answer of the app, repeated, SHALL change nothing.

#### Scenario: A person signs up with a site

- **WHEN** a person signs up with `https://example.com` and the app hands over 9 pages
- **THEN** the account has 9 published articles in its closed help center, by this person as their author

#### Scenario: The site cannot be read

- **WHEN** the app answers that the site leads to `shop.example.com`
- **THEN** no article is made, and the page of the AI agent names that address and offers to write the articles by hand

#### Scenario: A late answer

- **WHEN** the app answers a wish after a later one was made
- **THEN** it is refused with `move_superseded`, and nothing is changed

### Requirement: A move never takes a person's work

A move SHALL write to an article only while its live title and text are the ones the last move wrote, nothing unpublished waits in it, and it is published. A page SHALL be known by its site's host and its path, so that a page of another site never takes the place of an article. An article a person changed, unpublished or deleted SHALL stay as the person left it. An article whose page was not handed over SHALL stay, and the person SHALL be told its name and that the page was not read this time, which is not to say that the site no longer has it. When no article from the site is left, a move SHALL make all of them anew.

#### Scenario: A second move

- **WHEN** of 9 moved articles a person changed one, unpublished one and deleted one, the site changed two others, and the site is moved again
- **THEN** the two are replaced, the three are as the person left them, and the page says how many of each

#### Scenario: Another site with the same paths

- **WHEN** an administrator names another site, whose pages have the paths of the old one, and moves it
- **THEN** each of its pages is a new article, the articles of the old site are as they were, and the page names them

#### Scenario: Somebody is typing

- **WHEN** a move comes while an administrator has an unpublished change in an article
- **THEN** the article and the change stay

#### Scenario: The help center was emptied

- **WHEN** a person deleted every moved article and presses the button
- **THEN** the articles are made again

### Requirement: The app connects the agent of a website account

The app SHALL be able to connect, read and disconnect the agent of a website account by the account's id, with the signature and the answers that hold for a store. A new connection SHALL be attached to the account's website inboxes without another bot. While the account has no store, the agent of a new connection SHALL be named "Automated assistant" beside its replies, «Автоматичний помічник» in an account whose language is Ukrainian. When a website inbox is made, or the one the agent stood in is deleted, and the agent then stands in none, the helpdesk SHALL give it those without another bot by itself and tell the app first. An agent a person disconnected SHALL be connected again only when an administrator asks for it. An account that is no website account SHALL be answered `404 no_account`.

#### Scenario: The only inbox is made anew

- **WHEN** the only website inbox of a connected account is deleted and another is made, in either order
- **THEN** the agent answers in the new one within 5 minutes, and nobody presses anything

#### Scenario: A store's account

- **WHEN** the app names the account of a Shopify store at this address
- **THEN** the answer is `404 no_account`, and nothing is changed

### Requirement: The person sees what the agent answers from and why it is silent

The page of the AI agent of a website account SHALL say how many articles the agent can answer from, in words that hold while it is silent too, how many are drafts or have unpublished changes, and which do not fit; how the last move went; whether the help center is open; and why the agent does not answer, with how much of the month is used. Of a pause it SHALL say until when, and, when the app names whose limit it is, what goes on meanwhile: with the account's own tickets used the agent goes on in the conversations it has begun and new ones go to the team, with its own replies of the AI used the agent answers in no conversation, the begun ones included, and with the one limit of all free accounts reached it answers nobody. An account without a website SHALL be told that voice works only in a chat on a website, in place of minutes it cannot use. The page SHALL ask for no connection code and show no personas. What the helpdesk knows SHALL be shown also when the app does not answer; while it knows nothing of an agent, the page SHALL only count the published articles.

#### Scenario: Everything is a draft

- **WHEN** an account has 3 drafts and no published article
- **THEN** the page says that the agent does not use the drafts and answers from nothing yet

#### Scenario: The app is down

- **WHEN** the app does not answer while the page opens
- **THEN** the page shows the articles, the last move and the switch, and no allowance

#### Scenario: The agent is paused

- **WHEN** the app says that the agent is paused until the first of the next month, once by the account's own tickets, once by its own replies of the AI and once by the limit of all free accounts
- **THEN** the page names that day each time, and says the first time that the agent goes on in the conversations it has begun, the second that it answers in no chat, and the third that it answers nobody

### Requirement: An account can be made without a website

A person SHALL be able to sign up without a website, by every way of signing up. An address many people share SHALL count as none. The account SHALL get its chat, the chat's link and its closed, empty help center, and SHALL be named after the person. Its chat SHALL offer no voice until an administrator names a real site. A visitor who opens the chat's link again in the same browser SHALL find his conversation. The app SHALL be told that there is no site. The operator's command SHALL be able to make such an account.

#### Scenario: Only a page on Instagram

- **WHEN** a person signs up with `instagram.com/my-bakery`, writes an article with the opening hours, publishes it and puts the chat's link into the profile
- **THEN** a visitor who opens the link gets the hours from the agent, and sees no voice button

#### Scenario: The visitor comes back by the link

- **WHEN** a visitor wrote in the chat he opened by its link, closed the page, was answered by the team, and opens the link again
- **THEN** he sees the same conversation with the answer, and the team sees one contact

#### Scenario: A site later

- **WHEN** an administrator of such an account names `https://my-bakery.example` in the website chat
- **THEN** the button to move the site is there, voice is offered on that site, and nothing is moved by itself

### Requirement: The page a chat's link opens says who answers and who handles the messages

The page that the link of a website account's chat opens SHALL say above the chat, in the chat's language, what the business has no place on it to say: that an AI answers in the chat, while the AI agent is connected to its inbox and not otherwise; that the installation, by the name it has in the mark under the chat ("Powered by"), processes the messages for the business; and, where the page keeps its visitor in a cookie, that a cookie lets the browser find the conversation again. It SHALL link to the privacy policy only when the operator named its address, and to the one in the chat's language when the operator named that too. The words SHALL be there in English and in Ukrainian; a chat in any other language SHALL have them in English. They SHALL cover neither the chat nor its composer. A chat in a frame on a site SHALL NOT have them, and neither SHALL the chat of any other account. An app that opens the page, the business's own among them, SHALL have them as a browser does.

#### Scenario: Only people answer

- **WHEN** somebody opens the link of a chat whose inbox has no AI agent
- **THEN** the page says who processes the messages and that a cookie finds the conversation again, and nothing of an AI

#### Scenario: An AI answers in the chat

- **WHEN** the AI agent is connected to the inbox and somebody opens the link on a phone and writes
- **THEN** the page says first that an AI answers, in Ukrainian where the chat is in Ukrainian, with a link to the privacy policy where the operator named its address, and the words stay above the chat and its composer

#### Scenario: The same chat on a site

- **WHEN** a visitor opens the same chat on the page of a site that has its code
- **THEN** the chat has none of these words
