# rozetka-questions-and-reviews

Behavior contract for this source revision.

What everybody can read about a shop on Rozetka is shown and answered on a page of
its own, apart from conversations: the questions about its products, the reviews of
them and the reviews of the shop. The private chats of the same shop are in
[rozetka-chat](../rozetka-chat/spec.md). How it is set up and used:
[marketplaces.md](../../marketplaces.md).

### Requirement: Public texts live beside conversations

Questions about products, reviews of products and reviews of the shop SHALL be shown on a page of their own. They SHALL NOT create a conversation, a contact, a notification, a timer, a greeting, a survey or an event for an automation, and SHALL NOT be given to the AI agent, also when the shop's inbox is ticked for it. An agent SHALL see only the shops whose inbox they work in; an administrator SHALL see all.

#### Scenario: A buyer asks a public question

- **WHEN** a buyer asks a question under a product, and the shop's inbox is ticked for the AI agent and has a greeting
- **THEN** the page shows the question with the product, its link, the buyer's name and the time, the inbox has no new conversation, the AI agent has been told nothing, and Rozetka has got no answer

#### Scenario: The three kinds side by side

- **WHEN** a shop has a question, a review of a product with a mark, advantages and shortcomings, and a review of the shop with its votes
- **THEN** the page shows each with its kind and those details, and can show one kind alone

#### Scenario: An agent of another inbox

- **WHEN** an agent who does not work in the shop's inbox opens the page, and then the address of one of its questions
- **THEN** the page is without that shop's texts, and the address answers as if there were no such question

### Requirement: The page shows what waits for an answer

A shop SHALL come in with its public texts of the last 30 days. A published question SHALL wait while the buyer's word is the last under it, and so SHALL a published review with a text. An answer given in Rozetka's cabinet SHALL end the waiting. A text that cannot be answered SHALL be shown with the reason and without a field for an answer.

#### Scenario: A shop with earlier questions is connected

- **WHEN** a shop is connected that has an unanswered question of last week, one answered in the cabinet, and one from two months ago
- **THEN** the first waits, the second is shown with its answer and does not wait, and the third is not there

#### Scenario: The buyer writes again

- **WHEN** a buyer writes under the shop's published answer
- **THEN** the question waits again, with the three texts in their order

#### Scenario: A text that cannot be answered

- **WHEN** a shop has a review of the shop without words, one that already has an answer, and a question Rozetka has not published yet
- **THEN** none of them waits or has a field for an answer, and each says why

### Requirement: Only what the page needs is kept

The buyer's email and phone and the contents of an order, which Rozetka sends with these texts, SHALL NOT be kept, shown or logged. The operator SHALL be able to erase an author's name and texts, and later readings SHALL NOT bring them back, also after another key was entered or a key turned out to be of a shop that is connected already.

#### Scenario: Contacts stay out

- **WHEN** Rozetka gives a question with the buyer's email and a review of the shop with the buyer's phone
- **THEN** neither the page nor the helpdesk's answer to the browser has them

#### Scenario: An author asks to be erased

- **WHEN** the operator erases an author of a shop by name with the command of the guide, and the shop is read again
- **THEN** the name and texts are gone from the page and do not return, and other authors' texts are unchanged

### Requirement: A person answers and knows that it is public

Before an answer leaves, the page SHALL say that everybody will see it on Rozetka, under which product or shop, and that it cannot be changed or removed from the helpdesk. An answer with a web address, an email, a phone, an order's number or an unfilled variable SHALL NOT leave, and the page SHALL say which of them it found. One press SHALL be one answer, also when the person looks at another text while it is under way: whoever comes back SHALL find it still under way, or an empty field once the answer is there. When somebody has answered since the page was opened, or the texts the person was shown stand otherwise now, the answer SHALL wait until the person has seen it.

#### Scenario: A teammate answers a question

- **WHEN** an agent writes an answer, reads the notice, confirms, and Rozetka publishes the answer
- **THEN** Rozetka has it once under that question, the page shows it with the agent's name first as in review and then as published, and the question no longer waits

#### Scenario: An answer with a phone or a link

- **WHEN** an agent writes an answer with a phone number, and then one with a web address
- **THEN** Rozetka gets neither, the page says what is not allowed, and the text is still in the field

#### Scenario: Two teammates answer at once

- **WHEN** two agents have the same question open, one answers, and the other then sends an answer
- **THEN** Rozetka has only the first, and the second agent sees it and can still send their own by confirming again

### Requirement: The fate of an answer is shown

The helpdesk SHALL show whether an answer is in review, published or blocked. An answer in review that Rozetka's list no longer shows SHALL be called blocked only when a second reading has not shown it either. After a blocked answer the text SHALL wait again; under a question or a review of a product a new answer SHALL be possible, and for a review of the shop the page SHALL send the person to Rozetka's cabinet. When Rozetka does not say whether it took an answer, the page SHALL say so and SHALL NOT let another be sent until Rozetka's list has shown whether the first arrived.

#### Scenario: Rozetka blocks an answer

- **WHEN** Rozetka takes an answer to a question and then blocks it
- **THEN** the page shows the answer as blocked, the question waits again, and a new answer can be sent

#### Scenario: A blocked answer to a review of the shop

- **WHEN** Rozetka blocks an answer to a review of the shop
- **THEN** the page shows it as blocked, has no field for a new one, and says that it can be changed in Rozetka's cabinet

#### Scenario: Rozetka takes an answer and does not say so

- **WHEN** the connection breaks after Rozetka has taken an answer, and the agent presses again
- **THEN** Rozetka has the answer once, the page says that its fate is being checked, and later shows it as in review or published

### Requirement: Public texts do not disturb chats

The page SHALL be there only for shops for which the operator of the installation has switched public texts on. Reading them SHALL leave a part of the calls of each minute to the chats of all shops, and SHALL NOT cost a shop's chats their turn. When the key may not read or answer them, chats SHALL go on, and the page SHALL name the right that is missing. While the questions and reviews of a shop do not all come in for another reason, the page SHALL name the shop and the reason, where Rozetka does not give them also since when, and only those of them that are missing; where questions and shop reviews are missing for different reasons, it SHALL name both; a shop that was stopped because it is connected already SHALL NOT be called one whose key is refused. The page SHALL promise new texts only while a shop is connected and its lists come.

#### Scenario: The key may not read reviews

- **WHEN** a shop's key may read chats but not questions and reviews
- **THEN** a buyer's chat message still comes in, and the page names the shop and the missing right

#### Scenario: Public texts are not switched on

- **WHEN** the operator has not switched public texts on, and a buyer asks a public question
- **THEN** the page is not in the menu, and Rozetka has received no request for questions or reviews
