// The AI agent's side of the end-to-end tests: the stand-in for the AI service
// (e2e/stand-in-agent/server.mjs), the shopper in the widget, and the inboxes
// the tests use. With E2E_AI_CODE set the tests connect with a code the AI
// service issued instead, and skip what only the stand-in can show
// (docs/ai-connector.md §8).
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
export const photos = {
  front: join(here, '..', 'fixtures', 'photos', 'box-front.png'),
  side: join(here, '..', 'fixtures', 'photos', 'box-side.png'),
};
export const photoBytes = name => readFileSync(photos[name]);

// Codes from the AI service: one that connects, and optionally one it refuses.
export const aiService = {
  code: process.env.E2E_AI_CODE || null,
  refusedCode: process.env.E2E_AI_REFUSED_CODE || null,
};
export const againstAiService = !!aiService.code;

const agentUrl = () => process.env.E2E_AGENT_URL || 'http://stand-in-agent:8090';
async function control(method, path, body) {
  const response = await fetch(`${agentUrl()}/__e2e/${path}`, {
    method,
    headers: { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!response.ok && response.status !== 404) throw new Error(`the stand-in agent answered ${response.status} to ${path}`);
  return response.status === 204 ? null : response.json();
}

export const standIn = {
  raw: async conversationId => (await control('GET', `raw?conversation_id=${conversationId}`)).deliveries,
  code: async (refuse = null) => (await control('POST', 'codes', { refuse })).code,
  // A connection code made of a pairing token: it connects like any code, but
  // its connection is not the one the calls without an account act with, so a
  // test of another account leaves the other files' connection in place.
  pairingCode: async (refuse = null) => {
    const { service_url: serviceUrl, token } = await control('POST', 'tokens', { refuse });
    return `aic1.${Buffer.from(JSON.stringify({ service_url: serviceUrl, token })).toString('base64url')}`;
  },
  log: async () => (await control('GET', 'log')).log,
  clear: () => control('DELETE', 'log'),
  failWith: status => control('POST', 'fail', { status }),
  // The latest connection made with a code, or with `accountId` that account's
  // latest (the store app's connections are made with pairing tokens).
  connection: accountId => control('GET', accountId ? `connection?account_id=${accountId}` : 'connection'),
  // A store order call as the agent makes it; with `accountId`, as that
  // account's latest connection.
  orderTool: (conversationId, tool, payload, proposalId, accountId) =>
    control('POST', 'order-tool', { conversation_id: Number(conversationId), tool, payload, proposal_id: proposalId, account_id: accountId }),
  // What the agent reads of a conversation, through the helpdesk's endpoint;
  // with `accountId`, as that account's latest connection.
  read: (conversationId, limit, accountId) => control('POST', 'read', { conversation_id: conversationId, limit, account_id: accountId }),
  // Whether the agent of an account is quiet from now on: it takes its turns
  // and does nothing in them, so its conversations stay Pending.
  quiet: (accountId, quiet = true) => control('POST', 'turns', { account_id: Number(accountId), quiet }),
  // The turns it took in a conversation, the oldest first, one for each message
  // it answers (or, being quiet, would answer): [{ message_id, content, quiet }].
  turns: async conversationId => (await standIn.log()).filter(entry => entry.kind === 'turn' && entry.conversation_id === conversationId),
  // What the agent of an account answers from now on in place of its rules:
  // { text }, or { text, hold: true } to say it only at `release`. With `asked`
  // a rule is for the shopper's messages that have these words in them; the
  // first that fits is used. None: by its rules again.
  answers: (accountId, ...rules) => control('POST', 'answers', { account_id: Number(accountId), answers: rules }),
  // The answers of a conversation that waited, or wait, for `release`, the
  // oldest first: [{ message_id }], the shopper's message each is for.
  held: async conversationId => (await standIn.log()).filter(entry => entry.kind === 'held' && entry.conversation_id === conversationId),
  // What the helpdesk said to each reply of the agent in a conversation, the
  // oldest first: [201, 409], a 409 when the team had it by then.
  replied: async conversationId =>
    (await standIn.log()).filter(entry => entry.kind === 'action' && entry.action === 'reply' && entry.conversation_id === conversationId).map(entry => entry.status),
  // How the change of a connection's inboxes is answered from now on
  // (docs/ai-connector.md §1.4): { mode: 'refuse' | 'silent' | 'unknown' |
  // 'accept', status, error, message, delay_ms, account_id }; null accepts again.
  inboxSwitch: setting => control('POST', 'inboxes', setting || {}),
  // The changes of the inboxes the stand-in was asked for, of one account.
  inboxChanges: async accountId => (await standIn.log()).filter(entry => entry.kind === 'inbox_change' && entry.account_id === accountId),
  // How a request for a voice session is answered from now on
  // (docs/ai-connector.md §1.5): { mode: 'capped' | 'unknown' | 'no_agent' |
  // 'not_now' | 'silent', retry_after, error, available_at, meanwhile };
  // `meanwhile` is a message of §5.9 the helpdesk is told before it is refused
  // with "not now". Null gives sessions again.
  voiceSwitch: setting => control('POST', 'voice', setting || {}),
  // Tells the helpdesk whether voice calls can be taken in the account (§5.9),
  // with the token of its latest connection or, with `as`, of that account's;
  // answers the helpdesk's { status, body }.
  voiceState: (accountId, message, { as } = {}) => control('POST', 'voice-state', { account_id: accountId, as_account_id: as, message }),
  // The requests for a voice session the stand-in received, of one inbox.
  voiceSessions: async inboxId => (await standIn.log()).filter(entry => entry.kind === 'voice_session' && entry.inbox_id === inboxId),
  // How the persona calls are answered from now on (docs/ai-connector.md
  // §1.6): { mode: 'refuse' | 'unknown', status, error, message }; null
  // answers by the rules again. `resetPersonas` also puts every persona back on.
  personaSwitch: setting => control('POST', 'personas', setting || {}),
  resetPersonas: () => control('POST', 'personas', { reset: true }),
  // The changes of the personas the stand-in was asked for, of one account.
  personaChanges: async accountId => (await standIn.log()).filter(entry => entry.kind === 'persona_change' && entry.account_id === accountId),
  // How the questions about an account's comments are met from now on
  // (docs/ai-connector.md §1.7): { mode: 'unknown' | 'refuse' | 'failing',
  // status, decisions: [{ asked, ...decision }] }, the decisions made at once
  // about a comment that says `asked`. With neither, every question is kept
  // until the test decides it.
  commentRules: (accountId, rules = {}) => control('POST', 'comment-turns', { ...rules, account_id: accountId }),
  // Those the stand-in has taken, the oldest first: [{ arrivals, turn, decisions }].
  commentTurns: async accountId => (await control('GET', `comment-turns?account_id=${accountId}`)).turns,
  // Decides one (§5.6), and answers the helpdesk's { status, body }: a reply to
  // the last of its comments about all of them, unless `decision` says otherwise.
  decide: (turnId, decision) => control('POST', 'comment-decision', { turn_id: turnId, decision }),
  // A reply with the credentials the stand-in holds, even after a disconnection:
  // through Chatwoot's message call, or the protected reply with `protected`.
  reply: (conversationId, { content, protected: isProtected = false, accountId } = {}) =>
    control('POST', 'reply', { conversation_id: conversationId, content, protected: isProtected, account_id: accountId }),
  // Files a finished call with the bot's token the stand-in holds; answers the
  // helpdesk's { status, body } (docs/ai-connector-calls.md).
  call: (call, accountId) => control('POST', 'call', { call, account_id: accountId }),
  // How long a held turn keeps its reply at most (60 s), and releasing all of
  // them now: { released }.
  slow: ms => control('POST', 'slow', { ms }),
  release: () => control('POST', 'release', {}),
  deliveries: async (conversationId, filter = () => true) =>
    (await standIn.log()).filter(entry => entry.kind === 'delivery' && entry.conversation_id === conversationId && filter(entry)),
};

// The website inbox the agent answers in, with the given users as members.
export async function websiteInbox(api, memberIds = []) {
  const name = 'E2E Website';
  const existing = ((await api.get('/inboxes')).body.payload || []).find(inbox => inbox.name === name);
  const inbox =
    existing || (await api.post('/inboxes', { name, channel: { type: 'web_widget', website_url: 'https://shop.example.test', widget_color: '#1f93ff' } })).body;
  if (memberIds.length) await api.post('/inbox_members', { inbox_id: inbox.id, user_ids: memberIds });
  return inbox;
}

// An email inbox that already has a bot of its own.
export async function emailInboxWithBot(api) {
  const name = 'E2E Email';
  let inbox = ((await api.get('/inboxes')).body.payload || []).find(entry => entry.name === name);
  if (!inbox) inbox = (await api.post('/inboxes', { name, channel: { type: 'email', email: `support-${Date.now()}@shop.example.test` } })).body;
  let bot = ((await api.get('/agent_bots')).body || []).find(entry => entry.name === 'E2E Other bot');
  if (!bot) bot = (await api.post('/agent_bots', { name: 'E2E Other bot', outgoing_url: '' })).body;
  await api.post(`/inboxes/${inbox.id}/set_agent_bot`, { agent_bot: bot.id });
  return { inbox, bot };
}

// The conversation whose messages hold `text`, once the helpdesk has it.
export async function conversationWith(api, text, { timeout = 30_000 } = {}) {
  const deadline = Date.now() + timeout;
  for (;;) {
    const found = ((await api.get(`/conversations/search?q=${encodeURIComponent(text)}`)).body?.payload || [])[0];
    if (found) return found;
    if (Date.now() > deadline) throw new Error(`no conversation holds "${text}" after ${timeout} ms`);
    await new Promise(resolve => setTimeout(resolve, 1_000));
  }
}

// The conversation's messages as the team's API gives them.
export const messagesOf = async (api, conversationId) => (await api.get(`/conversations/${conversationId}/messages`)).body.payload || [];
export const fromAgent = message => message.sender?.type === 'agent_bot' || message.sender_type === 'AgentBot';

// A shopper on the store's site: the widget of `inbox` in a browser context of its own.
export async function shopperOn(browser, inbox) {
  const context = await browser.newContext({ baseURL: process.env.HELPDESK_URL, viewport: { width: 420, height: 760 } });
  const page = await context.newPage();
  await page.goto(`/widget?website_token=${inbox.website_token}`);
  const input = page.locator('#chat-input');
  const start = page.getByRole('button', { name: /start conversation/i });
  await Promise.race([input.waitFor({ timeout: 45_000 }), start.waitFor({ timeout: 45_000 })]);
  if (await start.isVisible()) await start.click();
  await input.waitFor({ timeout: 30_000 });
  const own = page.locator('.user-message-wrap, .chat-bubble.user');
  return {
    page,
    async write(text) {
      await input.fill(text);
      await input.press('Enter');
      await page.getByText(text, { exact: true }).first().waitFor({ timeout: 20_000 });
    },
    // One file per message, as the widget sends them.
    async send(file) {
      const before = await page.locator('img').count();
      await page.locator('input[type="file"]').first().setInputFiles(file);
      await page.waitForFunction(count => document.querySelectorAll('img').length > count, before, { timeout: 30_000 });
    },
    agentBubble: text => page.locator('.agent-message-wrap .chat-bubble.agent').filter({ hasText: text }),
    own,
    close: () => context.close(),
  };
}

// A shopper's conversation in the website chat of `inbox`, begun with `text`: its id.
export async function writtenOnWebsite(browser, api, inbox, text) {
  const shopper = await shopperOn(browser, inbox);
  try {
    await shopper.write(text);
    return (await conversationWith(api, text)).id;
  } finally {
    await shopper.close();
  }
}

// Keeps the whole deliveries of a conversation in the run's output, as samples
// for docs/ai-connector.md (task 3.6). The output is not published by CI.
export async function keepPayloads(name, conversationId) {
  if (againstAiService) return;
  const dir = join(process.env.E2E_OUTPUT || './output', 'ai-payloads');
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, `${name}.json`), JSON.stringify(await standIn.raw(conversationId), null, 2));
}

// An invented finished call of e2e/fixtures/calls, with a call id, numbers and
// texts of this run laid over it.
export const callFixture = (name, overrides = {}) => ({
  ...JSON.parse(readFileSync(join(here, '..', 'fixtures', 'calls', `${name}.json`), 'utf8')),
  ...overrides,
});
