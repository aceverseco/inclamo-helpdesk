# website-widget-experience

Behavior contract for this source revision.

### Requirement: Configurable launcher and merchant identity

Administrators SHALL be able to choose a supplied launcher icon or upload a valid PNG, JPEG, WebP or sanitized SVG image up to 1 MB, independently of the logo inside the chat. The widget SHALL support the existing color, greeting, round/expanded launcher and label options plus left/right placement, bounded horizontal/bottom offsets and light/dark/automatic appearance. Removing a custom icon or failure to load it SHALL restore a usable default icon. Merchant identity SHALL remain independent of the staff workspace logo.

#### Scenario: Merchant publishes a custom launcher

- **WHEN** the administrator saves a valid custom icon and a new visitor page loads
- **THEN** the launcher uses that image, retains its open/close/unread behavior and leaves the separately configured header logo intact

#### Scenario: Launcher image is unavailable

- **WHEN** the configured launcher image cannot be loaded
- **THEN** the visitor sees a usable default launcher and can open the chat

### Requirement: Ordered suggested intents

Administrators SHALL be able to add, edit, enable, disable, remove and reorder up to three enabled suggested-intent buttons with stable identities, labels up to 60 characters and plain-text starter messages up to 500 characters. Visitors SHALL see only enabled entries in the saved order. Settings saved earlier with more enabled entries SHALL keep working: visitors see the first three enabled in the saved order, and the editor asks to switch the rest off before the next save. These buttons SHALL request assistance through ordinary messages and SHALL NOT imply completion of a business operation.

#### Scenario: Visitor chooses an intent

- **WHEN** a visitor with no required pre-chat form selects “Where is my order?”
- **THEN** its configured message is submitted through the normal conversation flow and appears to the receiving operator or connected bot

#### Scenario: No intents are configured

- **WHEN** a website inbox has no enabled suggested intents
- **THEN** its home screen retains the standard option to start a conversation without an empty intent section

#### Scenario: A fourth intent is enabled

- **WHEN** an administrator with three enabled intents tries to enable a fourth
- **THEN** the editor offers no way to enable it or to add one, the helpdesk refuses a fourth enabled intent sent to it, and visitors see the three

### Requirement: A starter opens the conversation in a persona of the AI agent

While the account's AI agent answers in the inbox, the editor SHALL offer for each suggested intent the AI chat agent's personas that are on, other than the handoff persona, read from the AI service (`docs/ai-connector.md` §1.6), and "The agent decides" for none. A saved persona that is later switched off SHALL be shown as switched off. Only the persona's shape SHALL be checked on save, without a call to the AI service. When a visitor's intent with a persona creates the conversation, directly or after the pre-chat form, the widget SHALL set the conversation attribute `inclamo_persona` to the persona's slug with the conversation, so that the AI service gets it with the first message. In an existing conversation the widget SHALL set nothing.

#### Scenario: Administrator gives an intent a persona

- **WHEN** an administrator of an inbox the AI agent answers in chooses a persona for an intent and saves
- **THEN** the editor offers the chat agent's personas that are on and not the handoff persona, and the saved settings and the website's configuration carry the persona of that intent

#### Scenario: Visitor chooses an intent with a persona

- **WHEN** a visitor with no conversation selects an intent with a persona
- **THEN** the conversation is created with the attribute `inclamo_persona` set to it, and the AI service gets the first message with the attribute

#### Scenario: Intent with a persona behind the pre-chat form

- **WHEN** a new visitor selects an intent with a persona while required pre-chat fields are enabled, and submits the form
- **THEN** the conversation the form creates carries the attribute `inclamo_persona` set to the intent's persona

#### Scenario: The intent's persona is switched off

- **WHEN** the persona of a saved intent is switched off on the "AI agent" page and the administrator opens the editor
- **THEN** the intent still names the persona, marked as switched off, and the persona is not offered for the other intents

### Requirement: Starters preserve native conversation rules

Intent selection SHALL obey pre-chat validation, conversation resolution restrictions, single-conversation behavior and bot/human routing. A pending submission SHALL prevent duplicate rapid clicks. Failed or uncertain submission SHALL show a recoverable state without silently creating another conversation.

#### Scenario: Pre-chat form is required

- **WHEN** a new visitor selects an intent while required pre-chat fields are enabled
- **THEN** the normal form appears with the starter message available for editing, no message is sent until valid submission, and submission creates one initial message

#### Scenario: Visitor cancels the form

- **WHEN** the visitor cancels after selecting an intent
- **THEN** no starter message is sent

#### Scenario: Existing conversation or bot is present

- **WHEN** a starter is selected for an existing conversation or an inbox with a connected bot
- **THEN** native continuation, resolved-conversation and handoff rules apply rather than an independent conversation lifecycle

### Requirement: Quick help links and knowledge access

Administrators SHALL be able to manage and order up to six enabled quick links to published articles in the connected account Help Center or HTTPS resources, with labels up to 60 characters. Article links SHALL use the existing article-view experience and external links SHALL open safely. Unpublished or unavailable article entries SHALL not be presented as working links. Following a help link SHALL NOT create a conversation.

#### Scenario: Visitor reads a help article

- **WHEN** the visitor selects a configured published article
- **THEN** the article opens with a route back to the widget and no ticket is created by that action

#### Scenario: Invalid link is configured

- **WHEN** an administrator tries to publish a script URL, non-HTTPS external URL or inaccessible article reference
- **THEN** the editor rejects the link with a useful validation error

### Requirement: Page visibility with SPA continuity

The editor SHALL support all-pages, include-paths and exclude-paths modes with up to 20 exact/prefix pathname rules, ignoring query strings and fragments. Visibility SHALL update on client-side navigation without resetting visitor history. Excluded pages SHALL suppress the launcher and automatic campaign/unread opening; an explicit site-owned programmatic open SHALL remain available. Domain restrictions SHALL continue to apply independently.

#### Scenario: Visitor navigates to an excluded page

- **WHEN** a visitor navigates from an included page to an excluded pathname without a full reload
- **THEN** the widget closes and its launcher and automatic prompts are hidden while conversation state is retained for a later included page

### Requirement: Native language and theme behavior

The editor SHALL expose a supported fixed locale or browser-language mode with fallback to the account's supported locale. Built-in widget strings SHALL use existing translations. Merchant-authored labels and messages SHALL remain as entered, and the editor SHALL explain that they are not automatically translated. Appearance SHALL respect the saved light/dark/automatic setting unless explicitly overridden by the site.

#### Scenario: Browser language is unsupported

- **WHEN** browser-language mode encounters an unsupported locale
- **THEN** native widget text falls back to the account locale and merchant-authored messages remain unchanged

### Requirement: Accessible and responsive interaction

Launcher, starters, quick links and close controls SHALL have accessible names and work with keyboard navigation and visible focus. Closing the widget SHALL return focus to the launcher where present. At viewport widths down to 320 CSS pixels, including RTL, the launcher and close controls SHALL remain reachable and the chat SHALL not require horizontal scrolling. Offsets SHALL respect available viewport and safe-area space.

#### Scenario: Mobile viewport with large offsets

- **WHEN** the widget opens at 320 CSS pixels with the largest supported offsets
- **THEN** the visitor can read, send and close the conversation without an off-screen control or horizontal scrolling

### Requirement: Native transport and bounded visitor overhead

The widget SHALL retain native message delivery, uploads, session continuity and operator/bot handoff. Configuration customization SHALL add no polling, duplicate widget connection or configuration request on each UI render. Added compressed JavaScript across the visitor SDK and initial widget load SHALL be at most 20 KiB relative to the recorded baseline, excluding separately fetched merchant images.

#### Scenario: Customized widget is idle

- **WHEN** an installed customized widget remains idle and its UI rerenders
- **THEN** it introduces no additional periodic configuration requests or duplicate messaging connection compared with the unchanged native widget

#### Scenario: Visitor returns to the site

- **WHEN** an identified or anonymous visitor reloads the website after a conversation
- **THEN** native history and identity handling continue working with the configured home screen

### Requirement: Online while the AI agent answers

In an inbox the account's AI agent answers in, the widget SHALL look at any hour as it does while the team is there: "We are online" (or the site's own words for it) with the inbox's reply time, also while nobody of the team is online. While the agent holds a conversation, the inbox's unavailable message SHALL NOT be sent in it. All of this SHALL hold only while the AI service takes what it is sent: while the connection is failing (`ai-agent-connection`), the widget SHALL show the team's presence and hours, and the native rule SHALL decide on the unavailable message. When a conversation goes from the agent to the team outside business hours, because the agent hands it over, the AI service did not take what the visitor wrote, a rule gives it to somebody or the agent answers in the inbox no more, the visitor SHALL get the unavailable message at that moment, at any point of the chat and whatever other automatic messages it had: once a day in a conversation, and not when their latest message has a public answer after it or is more than a day old, nor when a person of the team takes the conversation. In a conversation the team holds, the native rule SHALL decide. In the other channels the agent answers in, the native rule alone SHALL decide on the unavailable message. Business hours SHALL stay the team's hours: a campaign limited to them SHALL wait for them, and SLA timers SHALL count by them, whether or not the agent answers. In an inbox the agent does not answer in, the widget SHALL show the team's presence and hours as the native widget does.

#### Scenario: Closed, and the AI agent answers

- **WHEN** a visitor opens the widget outside the business hours of an inbox the AI agent answers in
- **THEN** it says "We are online" and the inbox's reply time, and not when the team is back

#### Scenario: Closed, and no AI agent answers

- **WHEN** a visitor opens the widget outside the business hours of an inbox the AI agent does not answer in
- **THEN** it says "We are away at the moment"

#### Scenario: The unavailable message waits for the hand-over

- **WHEN** a visitor writes outside business hours in an inbox the AI agent answers in, whose team set an unavailable message and which asks for an email, the agent answers, and the visitor then asks for a person
- **THEN** the message is not sent while the agent holds the conversation, and is sent once when the agent hands it over, also when the visitor writes again

#### Scenario: The service goes down after the agent's answer

- **WHEN** the agent has answered a visitor of such an inbox outside business hours, and the AI service does not take the visitor's next message
- **THEN** the conversation goes to the team and the visitor gets the message once, also when they write again

#### Scenario: The AI service is down outside business hours

- **WHEN** the AI service takes nothing it is sent, and a visitor writes outside business hours in an inbox the AI agent answers in, whose team set an unavailable message
- **THEN** the conversation goes to the team and the visitor gets the message once, also when they write again; and the widget says "We are away at the moment" to whoever opens it, until the AI service takes a message again

### Requirement: Voice from the home screen

The editor SHALL offer a "Show the “Talk to us” button" switch on the home screen settings, off by default except where a new account's inbox starts with it on (`default-website-widget`), only for an account listed in `INCLAMO_WIDGET_VOICE_ACCOUNTS` (a comma-separated list of account ids, or `*` for all). While the AI agent does not answer in the inbox, the editor SHALL say that visitors do not see the button. The widget SHALL show the button above the suggested intents, marked as a voice call (a microphone, the words “Voice call with our AI agent” under its title, or “Voice call with our automated assistant” for an account without a store, and a moving sound wave), only when the switch is on, the account is listed, the account's live AI agent connection answers in the inbox and the AI service has not said that voice is off (capability `widget-voice-availability`), and only in a page that frames the chat. The voice part of the widget SHALL be fetched only when the visitor presses the button, and nothing SHALL be requested for voice before the press. On the press the helpdesk SHALL ask the AI service for a session (`docs/ai-connector.md` §1.5) with the visitor's address and browser time zone and nothing else of the visitor; the widget SHALL join the session and only then ask the browser for the microphone. From the press on, before the browser asks for the microphone and while the call lasts, the widget SHALL say that the visitor is talking to an AI agent, or, for an account without a store, to an automated assistant. During the call the panel SHALL show an animated orb in the widget's colour (the Inclamo blue when that colour is grey or dark) that moves with the agent's voice; the orb SHALL be the call's button: pressing it ends the call, and pressing it after the call starts a new one. Ending the call, at any moment from the press on, SHALL turn the microphone off and leave the session, a session still being joined included, so that one visitor's panel never holds two calls. The panel SHALL say that it listens only while the agent is in the session; when the agent does not join within 20 seconds, the widget SHALL leave the session and say that voice is not available, and an agent that drops out of a call SHALL be waited for as long before the call ends. When the browser does not let the agent's voice play, the panel SHALL say that the sound is off, with a button that turns it on. The helpdesk SHALL take at most `INCLAMO_WIDGET_VOICE_SESSION_LIMIT` requests for a session (6 by default) from one address for one website in 10 minutes, an IPv6 address counted by its network (/64), and SHALL answer the rest as a cap without asking the AI service. Every refusal SHALL be said to the visitor in words, the chat SHALL keep working, and no line the helpdesk logs about a session SHALL hold the visitor's address, time zone or a token.

#### Scenario: Visitor talks to the agent by voice

- **WHEN** voice is on for an inbox whose AI agent answers in it, and a visitor on the inbox's website presses “Talk to us”
- **THEN** the voice part is fetched only then, the AI service is asked for a session for that inbox with the visitor's time zone, and the widget joins the session's media server

#### Scenario: Voice is not offered

- **WHEN** the switch is off, or the switch is on and the AI agent does not answer in the inbox
- **THEN** the widget shows no “Talk to us” button and fetches no voice part

#### Scenario: Visitor presses on another website

- **WHEN** the widget of an inbox runs on a page whose origin is neither the inbox's website (with or without `www.`) nor one of its allowed domains, nor the Shopify address of the store whose storefront inbox it is (capability `app-storefront-chat`), and the visitor presses “Talk to us”
- **THEN** the helpdesk refuses with `foreign_site`, the AI service is not called and the widget says voice is not available

#### Scenario: Too many calls

- **WHEN** the AI service answers the request for a session with a cap and `retry_after` 90
- **THEN** the widget says there are too many calls and to try again in 90 seconds, and the chat keeps working

#### Scenario: The AI service has no voice

- **WHEN** the AI service answers the request for a session with 404
- **THEN** the widget says voice is not available and the visitor can still write in the chat

#### Scenario: Visitor blocks the microphone

- **WHEN** the browser asks for the microphone after the widget joined the session and the visitor refuses it
- **THEN** the widget says the microphone is blocked, leaves the session and the visitor can still write in the chat

#### Scenario: Visitor ends a call being set up and calls again

- **WHEN** the visitor ends a call before it is joined and calls again at once
- **THEN** only the second call is joined, and ending it leaves no session joined and the microphone off

#### Scenario: The agent does not join

- **WHEN** the widget joined the session and the agent is not in it within 20 seconds
- **THEN** the widget never says that it listens, turns the microphone off, leaves the session and says voice is not available

#### Scenario: The browser holds the sound back

- **WHEN** the browser refuses to play the agent's voice
- **THEN** the panel shows a button that says the sound is off, and pressing it turns the sound on without ending the call

#### Scenario: Administrator turns voice on

- **WHEN** an administrator of a listed account turns the switch on for an inbox and saves
- **THEN** the next page load of that inbox's widget shows “Talk to us” where the AI agent answers in the inbox, and the editor of an inbox the AI agent does not answer in says that visitors do not see the button

#### Scenario: Account is not in the rollout

- **WHEN** an account is not listed in `INCLAMO_WIDGET_VOICE_ACCOUNTS`
- **THEN** its editor shows no voice switch, its widgets show no “Talk to us” button even with the setting saved on, and the helpdesk refuses a request for a session with `voice_off`
