# Website widget customization

Implemented on the pinned Chatwoot CE v4.19.1. Source lives in `custom/`, `shims/` and `patches/0006-website-widget.patch` (and the stand-ins recorded in `custom/CHATWOOT_FILES`); `build/website-widget-workspace/chatwoot` is a disposable assembled checkout.

## Administration

Administrators open **Workspace tools → Website widget**, or the **Website widget** entry in account settings. The native website inbox page also links to it. The selected website remains in the URL: `/app/accounts/:accountId/settings/website-widget?inbox=:inboxId`. Accounts without a website channel link to `/settings/inboxes/new/website`.

| Section | What is saved here |
| --- | --- |
| Appearance | Native header logo/color; launcher choice or upload, icon/expanded button, label, position, offsets and theme |
| Home screen | Native chat name, greeting and connected Help Center; the voice button (see Voice); ordered suggested intents and help links |
| Behavior | Fixed/browser language, expected reply time and pathname visibility |
| Installation | Stable embed code and migration/custom-launcher guidance |

Behavior links to native inbox **business-hours**, **pre-chat-form**, **csat**, **bot-configuration**, **configuration**, and the main inbox settings tab for feature flags and email continuity. Those pages save their own changes. Existing URLs, permissions, domain/identity checks, conversations and messaging APIs remain authoritative.

Save publishes native and extension values in one transaction. A failing save retains the draft and leaves the previous publication intact. A concurrent publication or native settings edit returns HTTP 409; the editor keeps the unsaved input and offers a reload. Unsaved settings are neither stored in administrator localStorage nor shared with other administrators.

## Online while the AI agent answers

In an inbox the account's AI agent answers in, the widget says "We are online" with the expected reply time at any hour and with nobody of the team online. The business hours stay the team's: campaigns limited to them and SLA timers go by them as before. An inbox without the agent shows the team's presence and hours as Chatwoot does.

The agent counts as here only while the AI service takes what the helpdesk sends it. While the **AI agent** page shows the connection as failing, a widget that is opened shows the team's presence and hours.

The inbox's unavailable message is not sent while the agent holds the conversation and the AI service takes its messages. A visitor who waits for an answer when the conversation goes to the team gets it at that moment, outside business hours and at any point of the chat: when the agent hands over, when the AI service does not take what the visitor wrote, when a rule gives the conversation to somebody, or when the agent stops answering in the inbox. It is sent once a day (UTC) in a conversation, whatever other automatic messages the chat had (the greeting, the request for an email). It is not sent when the visitor's latest message has a public answer after it or is more than a day old, nor when a person of the team takes the conversation, for then somebody is here.

In a conversation the team holds, and while the connection is failing, Chatwoot's own rule decides: outside business hours, on the visitor's message, not within five minutes after a reply (the agent's included), and only on a day no other automatic message was sent in the conversation.

This is the website chat's alone. In WhatsApp, Messenger, Instagram and every other channel the agent answers in, the unavailable message goes by Chatwoot's own rule, whether or not the agent holds the conversation.

## Supported settings

- Three enabled starters and six enabled help links, at most 30 stored entries of each kind; stable ids survive reordering. Settings saved earlier with more enabled starters are not rewritten: the website gets the first three in the saved order, and the editor asks to switch the rest off before the next save. Labels: 60 characters; starter messages: 500. Welcome heading: 120; tagline: 255.
- Starters send an ordinary message. They do not look up an order, issue a refund, invoke Builder or complete a business operation. Required pre-chat fields remain required; the starter message can be edited or abandoned before submission. Existing/resolved conversations and native bot handoff keep their normal rules. An uncertain failed send is never automatically retried.
- A starter may name a persona of the AI chat agent (`persona`, a slug; `docs/ai-connector.md` §1.6). The editor offers the chat agent's personas that are on, other than the handoff persona, while the AI agent answers in the inbox; a saved persona that is later switched off or gone is shown so. Only the slug's shape is checked on save, and the AI service is not asked. The widget sets the conversation attribute `inclamo_persona` when the starter creates the conversation, also after the pre-chat form; in an existing conversation it sets nothing. A persona that is off or gone opens the conversation as any other.
- Links open published articles from the connected account portal in the native article viewer, or HTTPS URLs without embedded credentials. Disabled/unavailable articles are omitted. A link click does not create a conversation.
- Launcher uploads: PNG, JPEG, WebP or an allowlisted static SVG, at most 1 MiB. The native header logo accepts PNG, JPEG and WebP through this editor (also capped at 1 MiB). Raster files must actually decode and fit within 4096 × 4096 pixels. SVG rejects scripts, events, embedded HTML, external references, DTD/entities and unsupported attributes. Gradients/references using `url(...)` are outside the accepted subset.
- SVG is stored in Active Storage. Only a validated SVG receives the purpose-bound signed inline image URL; the normal Chatwoot SVG download policy is unchanged. The image response has a restrictive CSP, `nosniff` and immutable caching. Replacing an image produces a new URL. Other uploads use ordinary Active Storage delivery.
- Side/bottom offsets: integer 0–160 px, clamped to the available viewport/safe area. Long expanded labels truncate visually while retaining the full accessible name. A failed custom image restores the default icon.
- Visibility: all pages, include or exclude; up to 20 exact/prefix pathname rules. Query strings/fragments do not participate. Uses the native SDK location-change integration, including SPA DOM updates. Excluded pages close automatic display and retain session/history; an explicit custom-launcher open is allowed.
- Fixed locale or browser locale with account-language fallback; native translations/RTL are reused. Merchant-written labels/messages are not translated. Light/dark/auto uses native widget theme behavior.
- Voice: `voice`, true or false, off by default, on in the inbox a new hosted account starts with. See Voice.

The staff sidebar logo is independent: the original full `inclamo_logo_text_500.jpg` is copied unchanged to `/brand-assets/inclamo-logo-combined.jpg`, SHA-256 `6ee5a4ea5d51dd0a417475c56b99968d6eeba52d502b8eb6fddc2c33deb3f541`. Since the 2026-11-11 refinement it is displayed at 64 × 64 px in the expanded sidebar and 96 × 96 px above the native login form. The compact symbol and favicon are unchanged. The login-only template seam is the overlay's stand-in for the sign-in page (`v3/views/login/Index.vue`, carried whole).

## Voice

A visitor may talk to the account's AI agent by voice in the browser, from a "Talk to us" button above the suggested intents.

- The operator names the accounts that may offer it in `INCLAMO_WIDGET_VOICE_ACCOUNTS`: account ids separated by commas, or `*` for all. Unset or empty, no account offers it, and the editor shows no switch.
- For a named account the Home screen section shows **Show the “Talk to us” button**. The widget shows the button only while the switch is on and the account's AI agent (`docs/ai-connector.md`) answers in that website; otherwise the editor says visitors do not see it. It shows none where no page frames the chat ([its own link](#the-chats-own-link)), and none for an account [without a website](app-provisioning-setup.md#an-account-without-a-website).
- While the AI service can take no calls, no page of the account shows the button (`docs/behavior/widget-voice-availability/spec.md`; `docs/ai-connector.md` §1.5 and §5.9). While the switch is on, the editor says why under it: that the month's voice minutes are used up, with the day in UTC on which the button is back, or that voice is not available now.
- The voice part of the widget (the call panel, its orb in the widget's colour and the `livekit-client` library) is a chunk fetched on the press only. The first load carries the button and its words and asks nothing for voice.
- The words of the button and the panel are added to the widget's own dictionary (vue-i18n) from `shims/app/javascript/widget/inclamo/locale/`, in English and Ukrainian. A widget in another language shows them in English, as it shows any text its language lacks (`docs/interface-languages.md`).
- On the press the widget posts `{page_origin, time_zone}` to `POST /api/v1/widget/inclamo/voice_sessions?website_token=…` with the visitor's widget token (`custom/swagger/inclamo.yml`). The helpdesk answers 403 `voice_off` while voice is not offered and 403 `foreign_site` for a page whose host is neither the website's (with or without `www.`) nor one of its allowed domains, before calling anything. Otherwise it asks the AI service for a session (`docs/ai-connector.md` §1.5) with the visitor's address and the time zone, waits at most 13 s (the AI service waits 12 s for its own voice gateway), and answers `201 {server_url, participant_token, room}`, 429 `rate_limited` with `retry_after`, or 503 `voice_unavailable`.
- A store's storefront inbox (`docs/behavior/app-storefront-chat/spec.md`) follows the store's own domain. While it carries that domain, a page on the store's permanent `myshopify.com` address is served too; once the team sets an address of its own, only that address and the allowed domains are.
- `page_origin` is what the widget reports. `foreign_site` keeps the widget from offering voice when it is embedded on another site; it is not a protection against abuse, since a direct request can name the inbox's own website.
- What bounds direct requests is the helpdesk's own limit: at most `INCLAMO_WIDGET_VOICE_SESSION_LIMIT` requests (6 by default) from one address for one website token in 10 minutes, counted by a Rack::Attack rule whatever their answer. An IPv6 address counts by its network (/64), which one visitor has to themselves. A request over it gets 429 `rate_limited` with `retry_after` before anything else, the AI service included, and the widget says when to try again. The default is a first guess, to be checked against real traffic. The rule follows `ENABLE_RACK_ATTACK` and `RACK_ATTACK_ALLOWED_IPS` like Chatwoot's own; the limits per merchant and the overall ones stay with the AI service.
- On the press, before the browser asks for the microphone, the panel says the visitor is talking to an AI agent, and keeps saying it during the call. For an account without a store (`Inclamo::WithoutStore`; the page carries `withoutStore`) the button and the panel name an automated assistant, as the agent's replies there are signed. The widget joins the session and only then turns the microphone on, so the browser asks for it after the press. A blocked microphone, a cap and any other refusal are said in words; the chat keeps working.
- One panel holds one call. Ending it stops the microphone at once and leaves the media server; a call ended while it was still being set up closes whatever its setup opens later, so calling again at once does not leave two. The panel says "Listening…" only when the agent is in the room, waits for it at most 20 s, and then leaves and says voice is not available. An agent that drops out of a call is waited for as long, with "Connecting…" again, and then the call ends. When the browser refuses to play the agent's voice, a button in the panel says the sound is off and turns it on.
- The helpdesk's own lines about a session name the inbox, the account and the outcome, never the visitor's address, time zone or a token. `page_origin` and `time_zone` are filtered out of the request's `Parameters:` line. Rails' line that starts a request names the address, as for every request, and so does Chatwoot's Rack::Attack line for a request over the limit.

## What a new hosted account starts with

The website inbox the helpdesk makes for a new account (the storefront chat of a store the operator's app provisioned, or the inbox of an account that belongs to a website, both in `docs/app-provisioning-setup.md`) starts ready to use. The contract is `docs/behavior/default-website-widget/spec.md`. One class makes it, `Inclamo::Provisioning::WebsiteInbox`; any other way of making hosted accounts is to call the same one.

| Value | Start |
| --- | --- |
| Header colour | `#1F2937`. The voice button and its orb are blue beside it, as beside any grey or dark colour |
| Launcher | Right, round, the chat icon, no label, 20 px from the side and the bottom |
| Theme, language, pages, help links | Light, the account's language, all pages, none |
| Header logo, Help Center, pre-chat form, satisfaction survey | None, off |
| Greeting and starters | The approved words in the account's language, or none |
| Voice | On |
| Reply time, business hours, the button that ends a conversation | As every storefront inbox (`docs/app-provisioning-setup.md`) |

These are first values. The account's administrators change or switch off each of them in the editor and in the inbox's settings, and nothing sets them again: not a request of the app, not an upgrade, not the operator's command for older chats. Inboxes that exist, inboxes added in the dashboard and self-hosted installations are not touched: they have Chatwoot's colour, no starters and voice off until somebody changes that.

**The words.** They are in `custom/config/website_inbox_texts.yml`, by language: a heading, the line under it, up to three buttons for an account with a store and up to three for one without. There are words in English and in Ukrainian: in English the chat of a new account greets visitors with "Hello! What can we help you with?" and offers "Where is my order?", "Returns and exchanges" and "Question about a product" where there is a store, and "Ask a question" and "Talk to the team" where there is none. An inbox in any other language starts without a greeting and without buttons, never with another language's words, and the log names the inbox and the language. They are written into the inbox when it is made; an administrator who later changes the account's language edits them. `custom/spec/lib/inclamo/provisioning/website_inbox_texts_spec.rb` fails on words the editor would not save and on words that name a company, a time of reply, voice or AI.

**Voice on is a wish, not a button.** Visitors see "Talk to us" only when `INCLAMO_WIDGET_VOICE_ACCOUNTS` names the account and its AI agent answers in the inbox:

| State | Visitor | Editor |
| --- | --- | --- |
| The account is not on the list | No button | No switch |
| On the list, no connected agent in the inbox | No button | The switch, and the note that the agent does not answer in this website |
| On the list, the agent answers in the inbox | The button | The switch |
| The same, while the AI service says that voice is off | No button | The switch, and the note why |

New accounts are saved with voice on whatever the list says. Naming one later shows the button on the next page load without a step by the merchant, also when its administrators never saw the switch. The list is read when the helpdesk starts: change it in the environment and restart the web process.

### Before voice opens

The list opens voice, not an upgrade. What the operator makes sure of before each step:

1. **Any account beyond your own, by its id.** The version you run limits calls by itself, for one visitor, for one account and to one call at a time, and tells the visitor that an AI answers (the section Voice says what it does; a version that does not do all of it is not ready). The storefront inboxes carry their stores' own domains (`docs/app-provisioning-setup.md`), or visitors there are refused. Your privacy policy and the store app's listing speak of voice and of the AI. Somebody made a real call in your own account's widget.
2. **One test store on its own domain, by its id.** A real call from a computer and one from a phone, each filed in the account's Phone inbox.
3. **Accounts with a limited allowance of minutes, by their ids.** Voice stops at the allowance and the merchant is told. The AI service says so to this helpdesk (`docs/ai-connector.md` §5.9), and no page shows the button until the minutes are there again: see it go on a test account first.
4. **`*`, every account.** All of the above, and what the AI service allows for all accounts together is enough for them.

To close voice for everyone at once, empty the list and restart. The inboxes keep their setting.

## Preview and installation

Preview renders the same native widget application, components and launcher helpers in an authenticated iframe with synthetic in-memory store actions and memory routing. It does not import the public widget entrypoint, create a visitor, open a messaging connection or send widget API requests. Its HTTP adapter cannot deliver messages, links remain local, its voice button only shows a note, and parent/frame messages require matching origin and source. Desktop/mobile, home/conversation and online/offline controls exercise the presentation before publication.

The new installation snippet contains only the normal base URL and website token. Publication takes effect on the next widget page load; active conversations are not forcibly reloaded. Presentation precedence is **valid explicit `window.chatwootSettings` option → saved inbox setting → native default**. Existing snippets, `hideMessageBubble`, identity integration and programmatic open continue working.

For a legacy installation, remove only the explicit presentation options you want the editor to control (for example `position`, `type`, `launcherTitle`, `darkMode`, `locale`, `useBrowserLanguage`). Do this once on the website. Keep the website token, identity/HMAC integration and any intentional behavior options. An explicit `useBrowserLanguage: false` also remains authoritative; remove that option if the editor should control browser-language selection. The editor cannot inspect a remote site's old snippet and does not silently publish browser-local builder values.

A custom site button may call `window.$chatwoot.toggle('open')` after `chatwoot:ready`. To hide the built-in launcher, set `window.chatwootSettings = { hideMessageBubble: true }` before loading the SDK.

### The chat's own link

The chat of an account that belongs to a website and has no store opens on a page of its own too, at `{FRONTEND_URL}/widget?website_token=…`. The link is in **Installation** beside the code, and in setup: an account [without a website](app-provisioning-setup.md#an-account-without-a-website) has it in place of the code and puts it in a profile, a message or a QR code.

On a site the widget's script keeps the visitor's token in a cookie of the site. Opened by its link the chat has no site around it, so the helpdesk keeps the token in a cookie of its own (`inclamo_chat_<website token>`, for `/widget` alone, not readable by scripts, over https only where the helpdesk has it), for as long as the token lives: who opens the link again in the same browser finds their conversation and the team's answer. The browser says itself that it opens a page and not a frame (`Sec-Fetch-Dest: document`, sent over https and on localhost). In a frame the cookie is neither set nor read, and neither is it when the browser says nothing (Safari before 16.4): each opening is another visitor there. Only accounts that belong to a website have it.

Opened by its link the chat offers no voice: the AI service is asked for a session only from a page of the inbox's own site.

On a site the business says beside the chat what its visitors should know. On this page it has no place to, so the page says it, in a line or two above the chat and in the chat's language (English and Ukrainian; any other language gets the English words):

| What it says | When |
| --- | --- |
| An AI answers in this chat | The AI agent is connected to this inbox, also while its service does not answer for a time |
| The installation, by its name (`INSTALLATION_NAME`), processes the messages for the business | Always. A new installation is called Inclamo: an operator with another name [sets it](install.md#the-name-of-the-instance) |
| A cookie lets this browser find the conversation again | The page keeps its visitor in the cookie above |
| A link to the privacy policy, to `INCLAMO_SIGNUP_PRIVACY_URL_UK` in a Ukrainian chat where that is set | `INCLAMO_SIGNUP_PRIVACY_URL` has its address, whether or not [sign-up](app-provisioning-setup.md#sign-up-on-the-website) is open |

The chat takes the rest of the page, and its composer stays in sight. The words are not in a frame, so neither on a site nor in the editor's preview. They are there when a visitor moves the chat from a site into a window of its own, which is a page of the helpdesk too, and in an app that opens this page, a business's own app among them: the page cannot tell whose app it is. The helpdesk gives the facts (`Inclamo::WebsiteWidget::LinkNotice`), and the widget has the words (`shims/app/javascript/widget/inclamo/LinkNotice.vue`). They do not take the place of the business's own notice to its customers.

### The mark under the chat

"Powered by" and the installation's name stand under every chat and under a satisfaction survey, and lead to the address in `WIDGET_BRAND_URL`, a setting in the database. A new installation starts with the helpdesk's own address there. The name is the one the words above a chat opened by its link have; an installation without a name, or with Chatwoot's default one, is called Inclamo in both. How the operator sets [the name](install.md#the-name-of-the-instance) and [the address](install.md#the-mark-under-the-chat) is in install.md.

### Setup without a store

An account that belongs to a website and has no store ([account-without-store](behavior/account-without-store/spec.md)) starts at **Settings → Helpdesk setup** with the step **Website**: the code of its website chat, the same as under **Installation**, the address the chat is for and a link to change it. Channels and the team follow, then a check by hand: open the website, write in the chat, reply, and see the reply arrive. Setup can be finished with one channel; the AI's Phone inbox is not one. The helpdesk does not look at the website, so finishing setup does not say that the chat is there, and the page tells that. An account without a website gets [the chat's link](#the-chats-own-link) in place of the code and the address; the code is under **Installation** as for everybody.

With several website inboxes the step shows the oldest; the widget's settings page has the code of each. When the browser does not let the page copy, the code is selected and the button does not say "Copied"; such an account is also told so in words.

An account that gets a store later is asked for the store and the two reviews of order rights, and setup is open again until they are done.

## Implementation seams

Owned backend: `Inclamo::WebsiteWidget`, `Settings`, `Configuration`, `Image`, the account-scoped configuration/preview controller and signed image controller. Additive migrations create `inclamo_website_widgets` and its publication counter; native channel tables and message schema remain unchanged. The revision fingerprints shared native values, attached blob ids and the publication counter. Separate native edits conflict; background thumbnail/metadata processing does not create false conflicts.

The small upstream patch covers:

- `widgets/show.html.erb`: safely serialized public settings and safe greeting/name/header-image serialization.
- SDK `IFrameHelper.js`: ready-time presentation resolution, launcher decoration, pathname visibility and suppression of automatic unread opening.
- Widget `App.vue`: preview bootstrap guard, page-visibility signal and the words above a chat opened by its link.
- Widget `Home.vue`: owned optional home actions.
- `PreChat/Form.vue` and `views/PreChatForm.vue`: transient editable starter prefill, the starter's persona as the conversation attribute `inclamo_persona`, and visible submission failure.
- Conversation store actions: return success/failure to the caller while retaining native requests and failed-message handling.
- Widget router: memory history only for the isolated preview.
- `HeaderActions.vue`: accessible close name using a native translation.
- Native inbox `Settings.vue`: editor link.

No Enterprise source, alternate messaging client, Builder runtime, extra polling or duplicate WebSocket is introduced. Public initial-load budget is measured across the SDK plus every loaded widget JS dependency, not just the entry file. The additional editor and preview entry are not loaded by visitors.

## Verification and rollback

Reproducible synthetic scenarios live in `e2e/website-widget/`. Run them only against an isolated fixture stack, never a merchant account. `compose.yaml` is an override for `e2e/theme/compose.yaml`; its private-network allowance is required only for the local synthetic bot and must not be copied into production. Use `seed.rb` after the theme seed. Fixture assertions run local Docker commands by default. For a remote synthetic stack, set `WIDGET_FIXTURE_SSH` to its SSH host and optionally `WIDGET_SSH_COMMAND` to your SSH wrapper. Container names can be overridden with `WIDGET_POSTGRES_CONTAINER` and `WIDGET_BOT_CONTAINER`. Install the browser scripts' pinned Playwright dependency with `npm install --prefix e2e`; the scripts use Chrome.

```sh
WIDGET_BASE=http://localhost:3197 node e2e/website-widget/acceptance.mjs
WIDGET_BASE=http://localhost:3197 node e2e/website-widget/native-flows.mjs
WIDGET_BASE=http://localhost:3197 node e2e/website-widget/editor-checks.mjs
WIDGET_BASE=http://localhost:3197 node e2e/website-widget/visibility.mjs
WIDGET_BASE=http://localhost:3197 node e2e/website-widget/presentation.mjs
WIDGET_BASE=http://localhost:3197 node e2e/website-widget/delivery.mjs
WIDGET_BASE=http://localhost:3197 node e2e/website-widget/measure.mjs
```

Request tests: `custom/spec/requests/api/v1/accounts/inclamo/website_widgets_spec.rb` and, for voice, `custom/spec/requests/api/v1/widget/inclamo/voice_sessions_spec.rb`. Focused frontend tests: SDK settings/cookies, owned home actions, the voice panel and native pre-chat submission. Build both Vite application assets and `pnpm run build:sdk`. Run `scripts/assemble.sh` against a fresh pinned checkout to verify the entire patch chain.

Browser runs save review output under ignored `build/evidence/website-widget/`. Synthetic message/contact identities are test fixtures. Review the output separately from the source tree.

Rollback restores the previous backend/frontend image together and leaves the additive table/assets in place. Existing native settings, conversations and history remain valid. Older assets ignore widget-only options. Do not run a destructive database down-migration or mix old/new asset manifests. The original staff logo asset remains available independently.

## SuperAdmin branding

The overlay's SuperAdmin templates (`custom/app/views/super_admin/`) apply the combined image to SuperAdmin navigation (56 px inside its native 56 px header) and the standalone sign-in page (96 px). The image links to the product; the SuperAdmin label, release link and update indicator remain. The templates reuse existing asset and sizing styles.
