// Every scenario of the specs has an end-to-end test named after it. This
// check reads the scenarios from the spec files and the test titles from
// e2e/tests, and fails when a scenario has no test or a test names a scenario
// that does not exist.
//
// Contracts ship with this source revision and do not require internal plans.
//
//   node scripts/check-e2e-coverage.mjs [directory with <capability>/spec.md]
//   E2E_COVERAGE_ROOT=<dir> overrides the repository root (used to try the check itself)
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = process.env.E2E_COVERAGE_ROOT || join(dirname(fileURLToPath(import.meta.url)), '..');
const specsDirs = [process.argv[2] || join(root, 'docs', 'behavior')];
for (const directory of specsDirs) {
  if (!existsSync(directory)) throw new Error(`Behavior contracts are missing: ${directory}`);
}

// Which test file carries which capability; a file may be flat (tests named
// after scenarios) or grouped by requirement (describe blocks).
const FILES = {
  'workspace-widgets': ['workspace-widgets.spec.mjs', 'workspace-widgets-without-store.spec.mjs'],
  'in-product-support': ['in-product-support.spec.mjs'],
  'inclamo-product-design': ['inclamo-product-design.spec.mjs'],
  'helpdesk-visual-theme': ['dashboard-theme.spec.mjs'],
  'website-widget-experience': ['website-widget-experience.spec.mjs'],
  'website-widget-settings': ['website-widget-settings.spec.mjs'],
  'widget-voice-availability': ['widget-voice-availability.spec.mjs'],
  'workspace-brand-logo': ['workspace-brand-logo.spec.mjs'],
  'shopify-connection': ['shopify-connection.spec.mjs'],
  'conversation-order-panel': ['order-panel-reading.spec.mjs', 'order-panel-actions.spec.mjs', 'order-panel-without-store.spec.mjs'],
  'reply-order-variables': ['reply-order-variables.spec.mjs'],
  'store-data-rules': ['store-data-rules.spec.mjs'],
  'order-tags-and-notes': ['order-tags-and-notes.spec.mjs'],
  'order-creation': ['order-creation.spec.mjs'],
  'macro-order-actions': ['macro-order-actions.spec.mjs'],
  'order-item-editing': ['order-item-editing.spec.mjs'],
  'reply-inserts': ['reply-inserts.spec.mjs'],
  'sla-timers': ['sla-timers.spec.mjs'],
  'sla-badge': ['sla-badge.spec.mjs'],
  'sla-urgency-widget': ['sla-urgency-widget.spec.mjs'],
  'ai-agent-connection': ['ai-agent-connection.spec.mjs'],
  'agent-inbox-selection': ['agent-inbox-selection.spec.mjs'],
  'agent-personas': ['ai-agent-personas.spec.mjs'],
  'call-conversations': ['call-conversations.spec.mjs'],
  'ai-order-authority': ['ai-order-authority.spec.mjs'],
  'ai-reply-ownership': ['ai-reply-ownership.spec.mjs'],
  'staff-action-permissions': ['staff-action-permissions.spec.mjs'],
  'helpdesk-onboarding': ['helpdesk-onboarding.spec.mjs'],
  'acceptance-ux-corrections': ['acceptance-ux-corrections.spec.mjs'],
  'team-queues': ['team-queues.spec.mjs'],
  'ready-replies': ['ready-replies.spec.mjs'],
  'instance-installation': ['instance-installation.spec.mjs'],
  'interface-language': ['interface-language.spec.mjs'],
  'app-provisioned-account': ['app-provisioned-account.spec.mjs'],
  'app-admin-entry': ['app-admin-entry.spec.mjs'],
  'google-sign-in': ['google-sign-in.spec.mjs'],
  'app-storefront-chat': ['app-storefront-chat.spec.mjs'],
  'default-website-widget': ['default-website-widget.spec.mjs'],
  'app-agent-auto-connection': ['app-agent-auto-connection.spec.mjs'],
  'app-store-access': ['app-store-access.spec.mjs'],
  'app-store-erasure': ['app-store-erasure.spec.mjs'],
  'tiktok-shop-channel': ['tiktok-shop-channel.spec.mjs'],
  'external-channels': ['external-channels.spec.mjs'],
  'marketplace-connection': ['marketplace-connection.spec.mjs'],
  'epicentr-order-comments': ['epicentr-order-comments.spec.mjs'],
  'olx-connection': ['olx-connection.spec.mjs'],
  'monomarket-support': ['monomarket-support.spec.mjs'],
  'olx-chat': ['olx-chat.spec.mjs'],
  'marketplace-inbound': ['marketplace-inbound.spec.mjs'],
  'marketplace-replies': ['marketplace-replies.spec.mjs'],
  'prom-bigl-chat': ['prom-bigl-chat.spec.mjs'],
  'rozetka-chat': ['rozetka-chat.spec.mjs'],
  'rozetka-questions-and-reviews': ['rozetka-questions-and-reviews.spec.mjs'],
  'meta-post-bindings': ['meta-post-bindings.spec.mjs'],
  'meta-comment-access': ['meta-comment-access.spec.mjs'],
  'meta-comment-intake': ['meta-comment-intake.spec.mjs'],
  'meta-comment-workspace': ['meta-comment-workspace.spec.mjs'],
  'meta-comment-actions': ['meta-comment-actions.spec.mjs'],
  'meta-comment-agent': ['meta-comment-agent.spec.mjs'],
  'meta-comment-drafts': ['meta-comment-drafts.spec.mjs'],
  'meta-comment-dispatch': ['meta-comment-dispatch.spec.mjs'],
  'meta-comment-handoff': ['meta-comment-handoff.spec.mjs'],
  'meta-human-agent': ['meta-human-agent.spec.mjs'],
  'whatsapp-cloud-support': ['whatsapp-cloud-support.spec.mjs'],
  'website-account': ['website-account.spec.mjs'],
  'account-without-store': ['account-without-store.spec.mjs'],
  'website-account-notice': ['website-account-notice.spec.mjs'],
  'website-account-agent-connection': ['website-account-agent-connection.spec.mjs'],
  'website-sign-up': ['website-sign-up.spec.mjs', 'website-sign-up-email.spec.mjs'],
  'account-invitation': ['account-invitation.spec.mjs'],
  'changed-address': ['changed-address.spec.mjs'],
};

// Scenarios that cannot run against the installation the tests drive, each
// with where it is covered instead.
const ELSEWHERE = {
  'website-widget-experience › Voice from the home screen › Visitor blocks the microphone':
    'the browser asks for the microphone only after the widget joined a media server, and the stand-in AI service answers with an address that serves no media; covered by shims/app/javascript/widget/inclamo/specs/VoicePanel.spec.js on a fake room ("asks its helpdesk for a session, joins it, and only then turns the microphone on" and "says the microphone is blocked when the browser refuses it, and leaves the call")',
  'website-widget-experience › Voice from the home screen › The agent does not join':
    'the widget waits for the agent only after it joined a media server, and the stand-in AI service answers with an address that serves no media; covered by shims/app/javascript/widget/inclamo/specs/VoicePanel.spec.js on a fake room ("says it listens only once the agent is in the room" and "leaves and says voice is not available when the agent does not join")',
  'website-widget-experience › Voice from the home screen › The browser holds the sound back':
    'needs the voice of an agent on a media server, and the stand-in AI service answers with an address that serves no media; covered by shims/app/javascript/widget/inclamo/specs/VoicePanel.spec.js on a fake room ("says when the browser holds the sound back, and turns it on with a press")',
  'website-widget-experience › Voice from the home screen › Account is not in the rollout':
    'the test installation names every account in INCLAMO_WIDGET_VOICE_ACCOUNTS, as the other voice scenarios need; covered by custom/spec/requests/api/v1/accounts/inclamo/website_widgets_spec.rb ("offers the voice button only with the switch on, the account in the rollout and the AI agent answering in the inbox"), custom/spec/requests/api/v1/widget/inclamo/voice_sessions_spec.rb (voice_off for an account the installation does not name) and shims/app/javascript/dashboard/inclamo/specs/WebsiteWidgetVoice.spec.js ("is not shown for an account outside the rollout")',
  'widget-voice-availability › The operator can follow the state › A merchant asks where the button went':
    'the log is a stream no address or page shows; covered by custom/spec/requests/api/v1/accounts/inclamo/ai_voice_spec.rb ("has a line for each change of the state, and none for a message said again", "has a line for each refused message, also when one of Chatwoot\'s own checks refused it", "has other in the place of a reason that is no short code, and never its text") and custom/spec/requests/api/v1/widget/inclamo/voice_sessions_spec.rb ("leaves a line with the AI service\'s code and the moment voice is back, and nothing about the visitor")',
  'agent-inbox-selection › A change is never left half done › The helpdesk fails after the AI service accepted':
    'needs the helpdesk to fail inside its own transaction after the AI service accepted, which nothing the tests drive can cause; covered by custom/spec/lib/inclamo/ai/change_inboxes_spec.rb ("keeps the earlier inboxes, asks the AI service to take the earlier list back and says the change was not completed") and custom/spec/requests/api/v1/accounts/inclamo/ai_connection_inboxes_spec.rb ("answers 500 when the change was not completed, and the next read says so")',
  "app-provisioned-account › A new administrator can set a password of their own › The link's time has passed":
    "the link lives for hours (Devise's reset_password_within) and the tests cannot move the installation's clock; covered by custom/spec/requests/inclamo/provisioning/account_spec.rb, which travels past that time",
  'app-provisioned-account › Requests are limited › Too many requests':
    'the limits are Rack::Attack rules and the test installation runs with ENABLE_RACK_ATTACK=false, as every other file needs; covered by custom/spec/requests/inclamo/provisioning/limits_spec.rb',
  'app-provisioned-account › Every provisioning attempt is recorded without personal data › A refused request is recorded':
    'the record is a table no address or page shows; covered by custom/spec/requests/inclamo/provisioning/events_spec.rb',
  'app-provisioned-account › An unconfirmed user is made safe before it is given anything › A request of the stranger is under way':
    'needs a request between its sign-in check and its write at the instant of another; covered by custom/spec/lib/inclamo/provisioning/claim_spec.rb ("writes no password, email, session or confirmation over it", "draws no new API key and registers no phone", "does not delete the user", "turns on no second factor and gets no backup codes", "is known by the user it read, also when it reads them anew") and custom/spec/lib/inclamo/provisioning/concurrency_spec.rb ("gives the holder of the earlier session no API key when they ask for one meanwhile", "does not let the holder of the earlier session delete the user meanwhile")',
  'app-provisioned-account › An unconfirmed user is made safe before it is given anything › A page of the stranger is under way':
    'needs a request between its sign-in check and its answer at the instant of another; covered by custom/spec/requests/inclamo/provisioning/unconfirmed_user_spec.rb ("is not answered with the profile", "is not answered with the profile read anew", "is not answered with the session", "is not answered to the API key either", "is not let in by a key that was good a moment before: /api/v1/profile") and custom/spec/channels/room_channel_spec.rb ("is refused, with no stream of the account the user has by then")',
  "app-provisioned-account › An unconfirmed user is made safe before it is given anything › The stranger's letter is opened at the same moment":
    'needs a letter opened between two steps of one request; covered by custom/spec/lib/inclamo/provisioning/concurrency_spec.rb ("gives the account to a new user when a letter moves the one there was to another email meanwhile", "lets nobody in when a letter moves the invited user to another email meanwhile")',
  'app-provisioned-account › An unconfirmed user is made safe before it is given anything › The user was about to be deleted':
    'the deletion waits in a queue the tests can neither hold nor see; covered by custom/spec/requests/api/v1/accounts/agent_removal_spec.rb ("keeps a confirmed user whom the store app made an administrator before the job ran", "keeps an unconfirmed user whom the store app made an administrator before the job ran") and custom/spec/lib/inclamo/provisioning/concurrency_spec.rb ("keeps a user whose deletion was queued before, when it runs meanwhile")',
  'app-provisioned-account › An unconfirmed user is made safe before it is given anything › Half-way failure':
    'needs the helpdesk to fail inside its own transaction, which nothing the tests drive can cause; covered by custom/spec/requests/inclamo/provisioning/unconfirmed_user_spec.rb ("keeps nothing when the account cannot be made, and does the whole when sent again")',
  'app-provisioned-account › Making a user safe is recorded without personal data › The operator looks for it':
    'the record is a table and the log is a stream no address or page shows; covered by custom/spec/requests/inclamo/provisioning/unconfirmed_user_spec.rb ("tell of the claim beside the request, once, with the accounts left by number and nothing personal")',
  'app-admin-entry › Attempts are limited › One person asks too often':
    'the limits are Rack::Attack rules and the test installation runs with ENABLE_RACK_ATTACK=false, as every other file needs; covered by custom/spec/requests/inclamo/provisioning/entry_limits_spec.rb',
  'app-admin-entry › Attempts are recorded without the email, and the address is recorded nowhere › A refusal is recorded':
    'the record is a table no address or page shows; covered by custom/spec/requests/inclamo/provisioning/entry_events_spec.rb',
  'app-admin-entry › Attempts are recorded without the email, and the address is recorded nowhere › A given address is not kept':
    'the record and the request log are seen by no address or page; covered by custom/spec/requests/inclamo/provisioning/entry_events_spec.rb ("holds no email, name, address or token in any record, and neither does the request log") and custom/spec/requests/inclamo/entry_opening_spec.rb ("never hold the token, the address or the email")',
  "google-sign-in › Sign-in with Google is closed unless the operator sets it up › The client's secret is missing":
    'needs an installation with half a client and the operator\'s command, which the tests cannot start; covered by custom/spec/lib/inclamo/google_sign_in_spec.rb (each missing setting closes it and is named by the command, without a value) and shims/app/javascript/dashboard/inclamo/specs/GoogleSignIn.spec.js (a closed page has no button)',
  'google-sign-in › Attempts are limited and recorded without personal data › An outcome is looked up':
    'the log is a stream no address or page shows; covered by custom/spec/requests/inclamo/google_sign_in/log_spec.rb',
  "app-store-access › The key is a secret › An installation without the app's address":
    "needs an installation with the shared secret and no address of the store app, and the test installation has both for the other scenarios; covered by custom/spec/requests/inclamo/provisioning/store_access_spec.rb (no request for a key without the app's address, or without an HTTPS one)",
  'app-store-access › Requests for a key are recorded without the key › A refusal is recorded':
    'the record is a table no address or page shows; covered by custom/spec/lib/inclamo/shopify/app_key_spec.rb ("records each outcome with the time, the account and the store, without a key or a signature")',
  "app-storefront-chat › The storefront inbox carries the store's real address › The team saves another address at the same moment":
    'needs an administrator\'s save between two statements of one transaction; covered by custom/spec/lib/inclamo/provisioning/storefront_address_spec.rb ("leaves the address an administrator saves at the same moment")',
  "app-storefront-chat › The helpdesk finds the store's address by itself › An inbox made before this change":
    'the reading runs once a day or by the operator\'s command, and the tests can start neither; covered by custom/spec/lib/inclamo/provisioning/storefront_reading_spec.rb ("gives the inbox the store\'s own domain, without a request from the app") and custom/spec/jobs/inclamo/storefront_address_job_spec.rb',
  "app-storefront-chat › The helpdesk finds the store's address by itself › The team's address is met by the reading":
    'the reading runs once a day or by the operator\'s command, and the tests can start neither; covered by custom/spec/lib/inclamo/provisioning/storefront_report_spec.rb, which runs the command and reads its lines',
  "app-storefront-chat › The helpdesk finds the store's address by itself › One store does not answer":
    'the reading runs once a day or by the operator\'s command, and the tests can start neither; covered by custom/spec/lib/inclamo/provisioning/storefront_reading_spec.rb (each way a store is not read, with its reason) and custom/spec/lib/inclamo/provisioning/storefront_report_spec.rb (the other stores are read)',
  "app-storefront-chat › The helpdesk finds the store's address by itself › The answer is about another store":
    'the reading runs once a day or by the operator\'s command, and the tests can start neither; covered by custom/spec/lib/inclamo/provisioning/storefront_reading_spec.rb ("when the answer is about another store")',
  "default-website-widget › A new hosted account's website inbox starts ready › The settings cannot be saved":
    'needs the helpdesk to fail inside its own transaction, which nothing the tests drive can cause; covered by custom/spec/requests/inclamo/provisioning/storefront_chat_account_spec.rb ("leaves nothing behind when the widget\'s settings cannot be saved, and the app\'s retry makes all of it")',
  'website-account › A website account is made whole › Something fails half-way':
    'needs the helpdesk to fail inside its own transaction, which nothing the tests drive can cause; covered by custom/spec/requests/inclamo/provisioning/website_account_spec.rb ("leaves nothing without the inbox, and the next attempt makes all", and the same for every other part)',
  'website-account › A person has one account of their own › Two attempts at once':
    'needs the second attempt to arrive while the first is not committed, which two runs of the command cannot be timed to do; covered by custom/spec/lib/inclamo/provisioning/website_account_for_proved_email_concurrency_spec.rb (for a new person and for a known one)',
  'website-account › An account has so many letters a day › The visitor has read the answer in the chat':
    'no letter goes, and no page or address shows how many the account has left; covered by custom/spec/requests/inclamo/account_letters_spec.rb ("costs nothing when the visitor has read it there")',
  'in-product-support › Letters that verify an address are limited › One mailbox is asked for again and again':
    'the mailbox would get no code for the other tests until the hour is over, and the tests cannot move the installation\'s clock; covered by custom/spec/requests/inclamo_support_intake_spec.rb ("are three an hour for one mailbox, whoever asks for it and however it is spelled")',
  'in-product-support › Letters that verify an address are limited › A new installation sends its people':
    'needs a hundred people of one installation and the next day of its clock; covered by custom/spec/requests/inclamo_support_intake_spec.rb ("reach each of a hundred people an installation sends on its first day, and then no more of its own")',
  'website-account-notice › Every website account is told to the store app › The app is down during sign-up':
    'needs two hours of the installation\'s clock, which the tests cannot move; covered by custom/spec/lib/inclamo/website_account_notices/run_spec.rb ("is made while the app is down, works, and is told without anybody\'s help when the app answers again")',
  'website-account-notice › Every website account is told to the store app › Accounts made before the app was told of any':
    'every account of the test installation is made after this behaviour was installed; covered by custom/spec/lib/inclamo/website_account_notices/run_spec.rb ("is told of whenever it was made, also long before there were notices")',
  "website-account-notice › The app is told the site's address, and when it changes › The app does not read the address yet":
    'the address is sent again after a day, and the tests cannot move the installation\'s clock; covered by custom/spec/lib/inclamo/website_account_notices/run_spec.rb ("is told once a day to an app that does not read it, until it does; the state counts as told")',
  "website-account-notice › The operator sees what the app was not told › The app's address is not set":
    "needs an installation with website accounts and no address of the store app, and the test installation has both for the other scenarios; covered by custom/spec/lib/inclamo/website_account_notices/alarms_spec.rb (\"says once a day that the address or the secret is missing, by the name of the setting, while there are website accounts\") and custom/spec/lib/inclamo/website_account_notices/status_spec.rb (\"names the settings that are missing, and never what they hold\")",
  'website-account-notice › Both sides agree again after a restore from a backup › The app holds an account in another state than the backup':
    'needs the database of the installation the tests drive to be restored from a backup; covered by custom/spec/lib/inclamo/website_account_notices/after_restore_spec.rb ("has the app told again of accounts it holds in another state than the backup says"), which brings back the rows a backup taken before the change holds and runs the command',
  'website-account-notice › Both sides agree again after a restore from a backup › A person signs up after a restore':
    'needs the database of the installation the tests drive to be restored from a backup; covered by custom/spec/lib/inclamo/website_account_notices/after_restore_spec.rb ("gives no new account a number the app may hold, and says from which number on they are")',
  "website-account-agent-connection › The published articles of the account are the agent's only source › The app does not take articles yet":
    'the articles are sent again after a day, and the tests cannot move the installation\'s clock; covered by custom/spec/lib/inclamo/website_account_notices/articles_spec.rb ("has no word for them: the state counts as told, and they are sent again the next day, or when they change")',
  'website-sign-up › Website sign-up is closed unless the operator opens it › A captcha key is missing':
    'needs an installation with one of its settings missing and the operator\'s command for its status, which the tests cannot start; covered by custom/spec/requests/inclamo/website_sign_up/page_spec.rb (both addresses are unknown without each of the settings, and nothing is made) and custom/spec/lib/inclamo/website_sign_up_spec.rb (each missing setting closes it and is named by the command, without a value)',
  'website-sign-up › One sign-up makes one account › Something fails half-way':
    'needs the helpdesk to fail inside its own transaction, which nothing the tests drive can cause; covered by custom/spec/requests/inclamo/website_sign_up/account_spec.rb ("meets a failure half-way: nothing is left, and the next attempt makes all")',
  'website-sign-up › Attempts are recorded without personal data › An outcome is looked up':
    'the log is a stream no address or page shows; covered by custom/spec/requests/inclamo/website_sign_up/log_spec.rb (one line for every outcome, and nothing personal or secret in any line)',
  'website-sign-up › Sign-up by e-mail opens apart from Google › Mail is not set':
    'needs an installation with one of its settings missing and the operator\'s command for its status, which the tests cannot start; covered by custom/spec/requests/inclamo/website_sign_up/email_spec.rb ("offers Google alone without a mail server or a sender, and a request sent straight there is one to an unknown address") and custom/spec/lib/inclamo/website_sign_up_spec.rb ("is closed without SMTP_ADDRESS, which the command names, and the one with Google stays open", and the same for the sender)',
  'website-sign-up › Sign-up by e-mail opens apart from Google › Only e-mail is open':
    'the one process of the test installation with sign-up open has a Google client, as the other scenarios need; covered by custom/spec/requests/inclamo/website_sign_up/email_spec.rb ("offers the e-mail alone without Google\'s client, and an account can be made")',
  'website-sign-up › Nothing exists before the e-mail is proved › The link is too old':
    'the link lives for 24 hours and the tests cannot move the installation\'s clock; covered by custom/spec/requests/inclamo/website_sign_up/confirmation_spec.rb ("leads back to the sign-up page when it is a day old, forged or cut off")',
  'website-sign-up › Letters are limited and their failure is seen › The mail server is down':
    'a letter is tried again for an hour before the operator is told, and the tests cannot move the installation\'s clock; covered by custom/spec/jobs/inclamo/website_sign_up/letter_job_spec.rb ("goes again for an hour, then alarms the operator and gives up", "alarms once in an hour, whichever way it failed and for whom")',
  'website-sign-up › The link and the e-mail stay out of the logs › The link is opened':
    'the log is a stream no address or page shows; covered by custom/spec/requests/inclamo/website_sign_up/email_log_spec.rb ("follows a new person from the request to the account")',
  'app-agent-auto-connection › Every attempt is recorded without secrets › A refused connection is recorded':
    'the record is a table no address or page shows; covered by custom/spec/requests/inclamo/provisioning/agent_events_spec.rb',
  'team-queues › Ready queues exist for every account › A new account has the ready queues':
    'needs a new account; covered by custom/spec/lib/inclamo/presets_spec.rb (an account gets the eight queues when it is created)',
  'team-queues › Ready queues exist for every account › An existing account gets the ready queues on upgrade':
    'needs an upgrade of an installation with accounts; covered by custom/spec/lib/inclamo/presets_spec.rb, which runs the install migration itself on an account without queues',
  "sla-urgency-widget › The widget counts each queue's conversations by SLA urgency › Conversation in two queues":
    'the totals of the test installation move with every other file; covered by custom/spec/requests/api/v1/accounts/inclamo/team_queue_sla_overview_spec.rb ("totals each conversation once") and, for the header showing the totals, by the end-to-end test "Mixed queue"',
  'team-queues › Queues work without the AI subscription › Account without an AI agent':
    'the test installation keeps its AI agent connected for other files; covered by custom/spec/requests/api/v1/accounts/inclamo/team_queues_spec.rb ("an account with no AI agent connected")',
  'team-queues › Installing the ready queues is repeatable › Second installation changes nothing':
    'needs the installer to run again at a chosen moment (it runs again on upgrade and whenever the repair job finds an account incomplete); covered by custom/spec/lib/inclamo/presets_spec.rb',
  'ready-replies › Ready saved replies exist for the support categories › Agent inserts the delivery reply':
    'the browser path of a saved reply with order variables is shown by reply-order-variables; the ready text itself is covered by custom/spec/requests/api/v1/accounts/inclamo/ready_replies_spec.rb on a tied, shipped order',
  'ready-replies › Installing the ready replies is repeatable › Edited reply is kept':
    'needs the installer to run again at a chosen moment (it runs again on upgrade and whenever the repair job finds an account incomplete); covered by custom/spec/lib/inclamo/presets_spec.rb',
  'ready-replies › Installing the ready replies is repeatable › Deleted reply stays deleted':
    'needs the installer to run again at a chosen moment (it runs again on upgrade and whenever the repair job finds an account incomplete); covered by custom/spec/lib/inclamo/presets_spec.rb',
  'ready-replies › Installing the ready replies is repeatable › Short code already taken':
    'needs the installer to run again at a chosen moment (it runs again on upgrade and whenever the repair job finds an account incomplete); covered by custom/spec/lib/inclamo/presets_spec.rb',
  "ai-reply-ownership › The agent's protected reply is posted only while the conversation is the agent's › Take-over and reply at the same moment":
    'needs two database transactions at the same instant; covered by custom/spec/lib/inclamo/ai/protected_reply_ordering_spec.rb on two connections',
  "call-conversations › The call lands on the caller's contact › Two contacts share the number":
    "Chatwoot's API refuses a second contact with a number another holds, so the tests cannot make two; covered by custom/spec/requests/api/v1/accounts/inclamo/ai_calls_spec.rb on rows written past that check",
  'meta-page-connection › Page connection requests Instagram messaging permissions › First-time client connects a Page with a linked Instagram account':
    'the permission set requested is covered by shims/app/javascript/dashboard/inclamo/specs/MetaPageConnectScopes.spec.js; receiving and answering Instagram direct messages needs a real Meta login, which the tests cannot perform; no automated test covers it, and it is checked by hand on a live instance before release',
  'meta-page-connection › Page connection requests Instagram messaging permissions › Connection from the onboarding form':
    "after the login the form goes on through Chatwoot's own calls to graph.facebook.com, which the test installation does not reach; covered by shims/app/javascript/dashboard/inclamo/specs/MetaPageConnectScopes.spec.js (the settings screen and the onboarding form take the login from one flow, and that flow requests the Page and Instagram permissions)",
  'meta-page-connection › Messenger works without Instagram › Administrator declines the Instagram permissions':
    "declining permissions in Meta's dialog and Messenger delivery need a real Meta login, which the tests cannot perform; no automated test covers them, and they are checked by hand on a live instance before release",
  'meta-page-connection › Messenger works without Instagram › Page without Instagram':
    'connecting a real Page and Messenger delivery need a real Meta login, which the tests cannot perform; no automated test covers them, and they are checked by hand on a live instance before release',
  'meta-page-connection › Reauthorization requests the same permissions as connection › Instagram added after the first connection':
    'the permission set requested is covered by shims/app/javascript/dashboard/inclamo/specs/MetaPageConnectScopes.spec.js (reauthorizing requests the same set as connecting, with or without a stored Instagram account); Instagram messages arriving afterwards need a real Meta login, which the tests cannot perform; no automated test covers them, and they are checked by hand on a live instance before release',
  'instance-installation › Health is visible from outside and failures reach the operator › Alarm after three failures':
    'the monitor is a service outside the machine and outside this repository; covered by the checklist for each new machine in docs/install.md (the health page is failed on purpose and the alarm is awaited in the operator\'s chat)',
  'instance-installation › The machine is closed except for the web and ssh › Password login refused':
    'needs a machine whose ssh daemon deploy/harden.sh has configured, which the tests may not do to the machine they run on; covered by the checklist for each new machine in docs/install.md',
  'interface-language › A missing wording is shown in English › Single missing text':
    'the string check refuses a build whose Ukrainian dictionary lacks a text, so no installation has one to show; covered by shims/app/javascript/dashboard/inclamo/specs/language.spec.js ("gives the English text where the chosen language has none, never the key")',
  'interface-language › Own screens are complete in Ukrainian › Identifier kept':
    'needs a store whose app lacks an access scope; scope names reach the sentence through a placeholder, and scripts/check-ui-strings.mjs refuses a Ukrainian text that drops or adds a placeholder (scripts/ui-strings-language.test.mjs)',
  'interface-language › Ukrainian counts take the right form › Two-form text of Chatwoot is unchanged':
    "needs a text of Chatwoot with a chosen number of forms on a screen; covered by shims/app/javascript/dashboard/inclamo/specs/language.spec.js against the translation library itself (\"leave a Ukrainian text with two forms reading as before\")",
  'interface-language › Ukrainian counts take the right form › Other languages are untouched':
    'every other end-to-end file runs in English and reads its counts as before; the rule itself is covered by shims/app/javascript/dashboard/inclamo/specs/language.spec.js ("leave English untouched")',
  'interface-language › Dates, times and money follow the interface language › Date in Ukrainian':
    "needs an order of the store placed on a known day; covered by shims/app/javascript/dashboard/inclamo/specs/language.spec.js, where the interface is Ukrainian and the environment's own language is English",
  'interface-language › Dates, times and money follow the interface language › Amount in Ukrainian':
    "needs an order of the store with a known total; covered by shims/app/javascript/dashboard/inclamo/specs/language.spec.js, where the interface is Ukrainian and the environment's own language is English",
  'interface-language › One word for one thing › Conversation has one name':
    'a property of the dictionary, not of a screen; covered by scripts/check-ui-strings.mjs, which refuses the words locale/uk.rules.json rules out',
  'account-invitation › An invitation works once, for a while, and only while it stands › Seven days have passed':
    'needs seven days of the installation\'s clock, which the tests cannot move; covered by custom/spec/requests/inclamo/invitation_spec.rb ("is one of seven days ago")',
  'account-invitation › An invitation works once, for a while, and only while it stands › The same person is invited again':
    'needs an hour of the installation\'s clock, which the tests cannot move; covered by custom/spec/requests/inclamo/invitation_spec.rb ("is one that a newer took the place of, which works")',
  'account-invitation › One mailbox gets few invitations › The turn comes':
    'needs an hour of the installation\'s clock, which the tests cannot move; covered by custom/spec/jobs/inclamo/invitation/letter_job_spec.rb ("keep their turn, whatever other accounts ask meanwhile")',
  'account-invitation › The administrator sees who has not answered › An administrator sends an invitation again':
    'needs an hour of the installation\'s clock, which the tests cannot move; covered by custom/spec/requests/api/v1/accounts/inclamo/invitations_spec.rb ("sends one again, with a new link, for another week and by whoever sent it") and shims/app/javascript/dashboard/inclamo/specs/WaitingInvitations.spec.js',
  'account-invitation › Letters that do not go are seen, and nothing personal is recorded › The mail server takes no letters':
    'needs an hour without the mail server the other tests read their letters from; covered by custom/spec/jobs/inclamo/invitation/letter_job_spec.rb ("goes again with the same link, and tells the operator after an hour")',
  'account-invitation › Letters that do not go are seen, and nothing personal is recorded › No mail can leave the helpdesk':
    'needs a hosted installation without a mail server, which the tests read every letter from; covered by custom/spec/requests/api/v1/accounts/agent_invitation_spec.rb ("where no mail can leave the helpdesk") and shims/app/javascript/dashboard/inclamo/specs/AgentInvitation.spec.js',
  'account-invitation › Letters that do not go are seen, and nothing personal is recorded › The link is opened and accepted':
    'the log is a stream no address or page shows; covered by custom/spec/requests/inclamo/invitation_spec.rb ("leaves a line for each press, with numbers and nothing personal or secret")',
  'shopify-connection › The credentials are a secret › Installation without encryption keys':
    'needs an installation without encryption keys; covered by the request spec and the component test',
  'app-store-erasure › Erasures hold after a restore from backup › A restore brings an erased store back':
    'needs the database of the installation the tests drive to be restored from a backup; covered by custom/spec/lib/inclamo/erasure/reapply_spec.rb, which brings back the state a backup taken before the erasure holds and runs the re-apply routine and its task with the journal',
  'app-store-erasure › Erasures hold after a restore from backup › A restore brings an erased shopper back':
    "needs the database of the installation the tests drive to be restored from a backup; covered by custom/spec/lib/inclamo/erasure/reapply_shoppers_spec.rb, which brings back the shopper and the waiting ticket a backup taken before the deletion holds and runs the re-apply routine and its task with the journal",
  'app-store-erasure › Without a decision the helpdesk deletes after the waiting time › A reminder before the date':
    'the reminders come 7 days and 1 day before the date of automatic deletion and the tests cannot move the installation\'s clock by days; covered by custom/spec/jobs/inclamo/erasure_check_job_shoppers_spec.rb ("reminds a waiting erasure 7 days and 1 day before its date, each once")',
  "app-store-erasure › The app learns the state of requests without shopper data › Counting a store's requests":
    'needs a data request received 31 days ago, and the tests cannot move the installation\'s clock; covered by custom/spec/requests/inclamo/provisioning/shopper_requests_spec.rb ("counts waiting, held and overdue requests of the store"); the end-to-end test "A hold with a reason" reads the counts of a store with held requests',
  'app-store-erasure › Requests are recorded, and readable shopper data is kept only while a ticket is open › Reading the record of a done request':
    'the record is a table no address or page shows; covered by custom/spec/jobs/inclamo/erasure_check_job_shoppers_spec.rb ("keeps the email and phone encrypted while the ticket is open, and only keyed digests afterwards, in the record and the journal")',
};

const scenarios = [];
for (const dir of specsDirs) {
  for (const capability of readdirSync(dir)) {
    const file = join(dir, capability, 'spec.md');
    if (!existsSync(file)) continue;
    let requirement = null;
    for (const line of readFileSync(file, 'utf8').split('\n')) {
      const req = line.match(/^### Requirement: (.+)$/);
      const scenario = line.match(/^#### Scenario: (.+)$/);
      if (req) requirement = req[1].trim();
      if (scenario) scenarios.push({ capability, requirement, scenario: scenario[1].trim() });
    }
  }
}

if (scenarios.length === 0) throw new Error('No behavior scenarios found');

const tests = {};
// A mapped file that does not exist is a problem of its capability only: its
// scenarios are then reported without a test, and the other capabilities are
// still checked.
const missingFiles = [];
for (const [capability, files] of Object.entries(FILES)) {
  tests[capability] = [];
  for (const name of files) {
    const path = join(root, 'e2e', 'tests', name);
    if (!existsSync(path)) {
      missingFiles.push(`${capability}: the end-to-end file e2e/tests/${name} does not exist`);
      continue;
    }
    let requirement = null;
    for (const line of readFileSync(path, 'utf8').split('\n')) {
      const describe = line.match(/^test\.describe\((['"`])(.+)\1,/);
      const test = line.match(/^\s*test\((['"`])(.+?)\1,/);
      if (describe) requirement = describe[2];
      else if (/^\}\);/.test(line)) requirement = null;
      if (test) tests[capability].push({ requirement, scenario: test[2], file: name });
    }
  }
}

const problems = [...missingFiles];
const key = entry => `${entry.capability} › ${entry.requirement} › ${entry.scenario}`;
for (const entry of scenarios) {
  if (ELSEWHERE[key(entry)]) continue;
  const found = (tests[entry.capability] || []).filter(test => test.scenario === entry.scenario && (test.requirement === null || test.requirement === entry.requirement));
  if (found.length === 0) problems.push(`no end-to-end test for: ${key(entry)}`);
  if (found.length > 1) problems.push(`more than one end-to-end test for: ${key(entry)}`);
}
for (const [capability, list] of Object.entries(tests)) {
  for (const test of list) {
    const known = scenarios.some(entry => entry.capability === capability && entry.scenario === test.scenario && (test.requirement === null || test.requirement === entry.requirement));
    if (!known) problems.push(`${test.file}: test "${test.requirement ? `${test.requirement} › ` : ''}${test.scenario}" names no scenario of ${capability}`);
  }
}
for (const name of Object.keys(ELSEWHERE)) {
  if (!scenarios.some(entry => key(entry) === name)) problems.push(`the exception "${name}" names no scenario`);
}

if (problems.length > 0) {
  console.error(problems.join('\n'));
  process.exit(1);
}
const covered = scenarios.length - Object.keys(ELSEWHERE).length;
console.log(`${covered} of ${scenarios.length} scenarios have an end-to-end test; ${Object.keys(ELSEWHERE).length} covered elsewhere, with the reason on record`);
