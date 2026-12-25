# agent-personas

Behavior contract for this source revision.

An AI agent may answer in several personas, each a role with its own topics,
and move a conversation between them. The AI service holds the personas and
decides which exist; on the "AI agent" page an administrator sees them and
switches them on and off. The calls are §1.6 of `docs/ai-connector.md`; the
addresses the page uses are `GET` and `PUT
/api/v1/accounts/{account_id}/inclamo/ai/connection/personas`. The helpdesk
reads the personas from the AI service each time and keeps nothing of them.

### Requirement: An administrator sees and switches the agent's personas on the AI agent page

While the account is connected to the AI agent, the "AI agent" page SHALL show a Personas block with each agent of the AI service (chat, voice) and its personas: the name, the one-line description, whether it is on, which persona opens conversations, and a switch. A switch the AI service would refuse (the handoff persona, the last persona on besides it, an agent that cannot hand topics over) SHALL be shown locked with its reason. A switch SHALL be saved at once with the AI service, naming only that persona, and the page SHALL show the agent as the AI service answered. A refusal of the AI service SHALL be shown in its own words and the switch SHALL stay as it was. Nothing of the personas SHALL be stored by the helpdesk.

#### Scenario: An administrator opens the AI agent page

- **WHEN** an administrator of a connected account opens the "AI agent" page
- **THEN** the Personas block shows the chat agent and the voice agent with each persona's name and description, marks the persona that opens conversations, and shows the handoff persona's switch locked with its reason

#### Scenario: A persona is switched off and on again

- **WHEN** an administrator switches a persona of the chat agent off and, after a reload, on again
- **THEN** the AI service is told each change for that persona alone, the page shows it off after the reload, and on again after the second change

#### Scenario: The AI service refuses a switch

- **WHEN** the AI service refuses a switch with a message
- **THEN** the page shows that message and the persona's switch stays on

### Requirement: An AI service without personas keeps working

An AI service that does not implement the persona calls SHALL keep working with the helpdesk: the "AI agent" page SHALL say that the agent does not support personas, and the rest of the page SHALL work as before. An AI service that has the calls and answers that it does not have the connection SHALL NOT be taken for one without personas: the page SHALL say that the agent is not connected.

#### Scenario: The AI service has no persona calls

- **WHEN** the AI service answers the persona calls with 404 and an administrator opens the "AI agent" page
- **THEN** the page says the agent does not support personas and still shows the connection and its inboxes

#### Scenario: The AI service does not have the connection

- **WHEN** the AI service answers the persona calls with 404 `unknown_connection` and an administrator opens the "AI agent" page
- **THEN** the Personas block says the agent is not connected, not that it does not support personas

### Requirement: Only administrators manage personas

Only an administrator of the account SHALL read or switch the agent's personas; the helpdesk SHALL refuse anyone else without calling the AI service.

#### Scenario: An agent of the team tries to switch a persona

- **WHEN** a user who is not an administrator reads the personas or sends a switch
- **THEN** both are refused and the AI service is not told anything
