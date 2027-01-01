// A stand-in for the AI service, for the end-to-end tests (design D10). It
// implements the helpdesk's side of docs/ai-connector.md by fixed rules, so
// every flow runs without the AI service:
//   - issues connection codes and answers the registration and removal calls,
//     and the change of a connection's inboxes (§1.4): it keeps the list it
//     was last told and takes no turn outside it. A switch under
//     /__e2e/inboxes makes that call refuse with a message, stay silent past
//     the helpdesk's time limit, answer 404 as an AI service without the
//     call, or accept only after a delay;
//   - answers a request for a voice session (§1.5) with a session on a media
//     address of its own (`ws://…/media`, which serves no media), for an
//     inbox of the connection's list; a switch under /__e2e/voice makes it
//     answer a cap (429), as an AI service without voice (404), with no
//     agent (409), with "not now" and the moment voice is back (409), also
//     after it has told the helpdesk something of its voice, or not at all
//     until the helpdesk has given up;
//   - tells the helpdesk that it can take no voice calls, or can again (§5.9),
//     when a test asks for it under /__e2e/voice-state, with the token of the
//     account's connection or of another account's;
//   - lists the personas of a connection's two agents and switches them on
//     and off (§1.6) by the AI service's rules, and logs the conversation
//     attribute inclamo_persona a delivery carries; a switch under
//     /__e2e/personas makes those calls refuse with a message or answer 404
//     as an AI service without them, and puts every persona back on;
//   - logs every turn it takes; a switch under /__e2e/turns makes the agent of
//     an account quiet: it takes its turns and does nothing in them, so a
//     conversation stays the agent's for as long as a test needs; a switch
//     under /__e2e/answers makes it answer with the texts a test gives, at
//     once or when the test calls /__e2e/release;
//   - takes the helpdesk's questions about comments under posts (§1.7), keeps
//     each until a test decides it with the bot's token (§5.6), or decides it
//     at once by the test's rules; a switch under /__e2e/comment-turns makes
//     the call answer 404 as an AI service without it, refuse, or fail;
//   - checks each delivery's signature, refuses a timestamp older than five
//     minutes, drops a delivery id it has seen, answers 200 at once and then
//     takes its turn through the helpdesk's API with the bot's token,
//     replying through the protected reply (§5.4) and ending the turn when it
//     is refused with 409 conversation_not_pending;
//   - a control API under /__e2e lets a test read what it received, make it
//     answer 503, and file a finished call with the bot's token
//     (docs/ai-connector-calls.md);
//   - it also mints bare pairing tokens for the stand-in app
//     (docs/app-agent-connection.md), which hands them to the helpdesk
//     instead of a person pasting a code. The calls that act with "the latest
//     connection" take the latest one made with a code, so a test of the
//     store app does not move them; given an `account_id` they take that
//     account's latest connection instead. A request to an address it does
//     not serve is logged, so a test can show none was sent.
// Rules on the shopper's text: "person" or "human" hands over with a note and
// inclamo_handover; "urgent" raises the priority, adds inclamo_urgent and
// hands over; "resolve" replies and resolves; "intent" adds
// inclamo_intent_test; "slow" holds its reply until a test calls
// /__e2e/release (or for 60 s, or what /__e2e/slow set), as a model that is
// still thinking; a message with files gets a reply naming the files it
// received and the shopper's files in the conversation; anything else a reply.
// A TikTok Shop conversation (custom attribute inclamo_channel "tiktok_shop",
// docs/ai-connector.md §5.5) has rules of its own, described at tiktokTurn.
//
// It never logs or answers a token or a secret. No dependencies: node >= 20.
import { createServer } from 'node:http';
import { createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { fileURLToPath } from 'node:url';

export const MAX_AGE_SECONDS = 300;
// The channel of a TikTok Shop conversation (docs/ai-connector.md §5.5).
const TIKTOK_SHOP = 'tiktok_shop';
// What it answers where no rule says otherwise.
const GREETING = 'Hello, I am the AI agent. How can I help?';
// How a decision about comments reads when a test does not say otherwise (§5.6).
const DECISION = { category: 'product_question', disposition: 'reply', urgent: false, text: null, language: 'en' };

// The personas of every connection's agents (§1.6), invented: a chat agent
// whose classifier moves the conversation between its personas, and a voice
// agent without one, whose personas cannot be switched.
const HANDOFF = 'handoff';
export const PERSONAS = [
  {
    agent_id: 'e2e-chat-agent',
    channel: 'chat',
    switching: true,
    personas: [
      { slug: 'order_status', name: 'Order status', description: 'Finds an order and says where it is.' },
      { slug: 'returns', name: 'Returns', description: 'Takes a return or an exchange.' },
      { slug: HANDOFF, name: 'Handoff', description: 'Passes the conversation to the team.' },
    ],
  },
  {
    agent_id: 'e2e-voice-agent',
    channel: 'voice',
    switching: false,
    personas: [
      { slug: 'parts_finder', name: 'Parts finder', description: 'Finds the part that fits the car.' },
      { slug: 'order_status', name: 'Order status', description: 'Finds an order and says where it is.' },
      { slug: HANDOFF, name: 'Handoff', description: '' },
    ],
  },
];

export function createStandIn({ publicUrl, fetchImpl = fetch, quiet = false } = {}) {
  const state = {
    codes: new Map(), // token -> { refuse, used, kind: 'code' | 'pairing' }
    connections: new Map(), // id -> connection
    seen: new Set(),
    log: [],
    // Whole bodies of the last deliveries, for docs/ai-connector.md's samples.
    raw: [],
    failWith: null,
    slowMs: 60_000,
    held: [],
    sequence: 0,
    queues: new Map(),
    // How the change of the inboxes is answered: null (accepted at once), or
    // { mode: 'accept' | 'refuse' | 'silent' | 'unknown', status, error,
    // message, delay_ms, account_id }; with account_id only that account's
    // connections are switched.
    inboxSwitch: null,
    // How a request for a voice session is answered: null (a session), or
    // { mode: 'capped' | 'unknown' | 'no_agent' | 'not_now' | 'silent',
    // retry_after, error, available_at, meanwhile, delay_ms }; `meanwhile` is a
    // message of §5.9 the helpdesk is told before it gets its "not now".
    voiceSwitch: null,
    // The accounts whose agent takes its turns and does nothing in them.
    quietAccounts: new Set(),
    // What an account's agent answers in place of the rules, by account id:
    // [{ asked, text, hold }]. The first whose `asked` is in the shopper's
    // message, or that has none, is for that message.
    answers: new Map(),
    // The personas switched off, by connection and agent: "<connection>:<agent>"
    // -> Set of slugs.
    personasOff: new Map(),
    // How the persona calls are answered: null (by the rules), or
    // { mode: 'refuse' | 'unknown', status, error, message }.
    personaSwitch: null,
    // The questions about comments (§1.7), by turn id: { connection_id,
    // account_id, arrivals, turn, decisions: [{ decision, status, body }] }.
    commentTurns: new Map(),
    // How an account's questions are met, by account id: { mode: 'unknown' |
    // 'refuse' | 'failing', status, decisions }. `decisions`: what to answer at
    // once, each { asked, ...decision } to the turn with a comment that says
    // `asked`; a turn that none is for is kept until the test decides it.
    commentRules: new Map(),
  };
  const say = (...args) => quiet || console.log('stand-in:', ...args);
  const record = entry => {
    state.log.push({ at: new Date().toISOString(), ...entry });
    if (state.log.length > 2000) state.log.shift();
  };
  // The latest connection of the account, or the latest made with a code.
  const latest = accountId => {
    const all = [...state.connections.values()];
    const wanted = Number(accountId);
    return accountId === undefined || accountId === null || accountId === ''
      ? all.filter(connection => connection.kind === 'code').at(-1)
      : all.filter(connection => connection.account_id === wanted).at(-1);
  };

  async function helpdesk(connection, method, path, body) {
    const url = `${connection.helpdesk_url}/api/v1/accounts/${connection.account_id}${path}`;
    const response = await fetchImpl(url, {
      method,
      headers: { 'Content-Type': 'application/json', api_access_token: connection.bot.access_token },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    let data = null;
    try {
      data = text ? JSON.parse(text) : null;
    } catch (error) {
      data = null;
    }
    return { status: response.status, body: data };
  }

  async function act(connection, conversationId, action, call) {
    const result = await call();
    record({ kind: 'action', connection_id: connection.id, conversation_id: conversationId, action, status: result.status });
    if (result.status >= 300) say(`${action} on conversation ${conversationId} answered ${result.status}`);
    return result;
  }

  // The protected reply was refused: the team has the conversation, and the
  // turn ends without another call (docs/ai-connector.md §5.4).
  class TurnEnded extends Error {}

  // Until a test calls /__e2e/release, or /__e2e/slow's time is over. The log
  // tells that the answer waits: a release before that would let nothing go.
  const heldBack = event =>
    new Promise(resolve => {
      const timer = setTimeout(resolve, state.slowMs);
      state.held.push(() => {
        clearTimeout(timer);
        resolve();
      });
      record({ kind: 'held', conversation_id: event.conversation.id, message_id: event.id });
    });

  // One turn for one shopper's message, by the rules above.
  async function turn(connection, event) {
    const id = event.conversation.id;
    const conv = `/conversations/${id}`;
    const text = String(event.content || '').toLowerCase();
    const files = (event.attachments || []).length;
    const reply = async content => {
      const result = await act(connection, id, 'reply', () => helpdesk(connection, 'POST', `/inclamo/ai/conversations/${id}/reply`, { content }));
      if (result.status === 409 && result.body?.error === 'conversation_not_pending') {
        record({ kind: 'turn_ended', conversation_id: id, reason: 'conversation_not_pending', status: result.body.status });
        throw new TurnEnded();
      }
      return result;
    };
    const note = content => act(connection, id, 'note', () => helpdesk(connection, 'POST', `${conv}/messages`, { content, private: true }));
    const label = names => act(connection, id, 'labels', () => helpdesk(connection, 'POST', `/inclamo/ai/conversations/${id}/labels`, { add: names }));
    const status = value => act(connection, id, `status_${value}`, () => helpdesk(connection, 'POST', `${conv}/toggle_status`, { status: value }));

    const given = state.answers.get(connection.account_id)?.find(({ asked }) => String(event.content || '').includes(asked ?? ''));
    if (given) {
      if (given.hold) await heldBack(event);
      return reply(given.text ?? GREETING);
    }
    if (event.conversation?.custom_attributes?.inclamo_channel === TIKTOK_SHOP) return tiktokTurn(connection, id, text, { reply, note, label, status });
    if (/\b(person|human)\b/.test(text)) {
      await note('The shopper asked for a person.');
      await label(['inclamo_handover']);
      await status('open');
    } else if (/\burgent\b/.test(text)) {
      await act(connection, id, 'priority', () => helpdesk(connection, 'POST', `${conv}/toggle_priority`, { priority: 'urgent' }));
      await label(['inclamo_urgent', 'inclamo_handover']);
      await note('Urgent request: handed to the team.');
      await status('open');
    } else if (/\bresolve\b/.test(text)) {
      await reply('Glad to help. Closing this conversation.');
      await label(['inclamo_resolved']);
      await status('resolved');
    } else if (/\bintent\b/.test(text)) {
      await label(['inclamo_intent_test']);
      await reply('Noted the type of your request.');
    } else if (/\bslow\b/.test(text)) {
      await heldBack(event);
      await reply('A slow answer, composed before anyone took the conversation.');
    } else if (files > 0) {
      const history = await act(connection, id, 'history', () => helpdesk(connection, 'GET', `/inclamo/ai/conversations/${id}/messages`));
      const shopperFiles = history.body?.shopper_files ?? 0;
      record({ kind: 'files_named', conversation_id: id, in_message: files, in_conversation: shopperFiles });
      await reply(`I received ${files} file${files === 1 ? '' : 's'} in this message, ${shopperFiles} from you in this conversation.`);
    } else {
      await reply(GREETING);
    }
  }

  // A turn in a TikTok Shop conversation (docs/ai-connector.md §5.5), by its
  // own rules: the agent reads the conversation first (and logs the channel
  // the helpdesk names), answers only from the buyer's TikTok Shop orders,
  // sends TikTok cards instead of links, writes no address or contact, and
  // introduces itself as the store's AI assistant in its first reply.
  // "person" or "human" hands over; "product <id>" sends that product's card,
  // or says it is not available when the helpdesk refuses it; a long number
  // is an order id, answered with its status and card only when the helpdesk
  // gives it; "refund" says where the buyer starts it in TikTok; "where" with
  // "order" answers from the newest order; anything else a reply.
  async function tiktokTurn(connection, id, text, { reply, note, label, status }) {
    const root = `/inclamo/ai/conversations/${id}`;
    const history = await act(connection, id, 'history', () => helpdesk(connection, 'GET', `${root}/messages`));
    record({ kind: 'tiktok_channel', connection_id: connection.id, conversation_id: id, channel: history.body?.channel ?? null });
    const answered = (history.body?.messages || []).some(message => message.role === 'agent');
    const intro = answered ? '' : 'Hi, I am the AI assistant of this shop. ';
    const card = async body => {
      const result = await act(connection, id, `tiktok_card_${body.type}`, () => helpdesk(connection, 'POST', `${root}/tiktok/cards`, body));
      if (result.status === 409 && result.body?.error === 'conversation_not_pending') {
        record({ kind: 'turn_ended', conversation_id: id, reason: 'conversation_not_pending', status: result.body.status });
        throw new TurnEnded();
      }
      return result;
    };
    const words = value => String(value || 'unknown').toLowerCase().replace(/_/g, ' ');
    const productId = text.match(/\bproduct\s+(\d{6,20})\b/)?.[1];
    const orderId = text.match(/\b(\d{12,20})\b/)?.[1];

    if (/\b(person|human)\b/.test(text)) {
      await note('The buyer asked for a person.');
      await label(['inclamo_handover']);
      await status('open');
    } else if (productId) {
      const sent = await card({ type: 'product', product_id: productId });
      if (sent.status !== 201) await reply(`${intro}That product is not available in this shop on TikTok now.`);
    } else if (orderId) {
      const found = await act(connection, id, 'tiktok_order', () => helpdesk(connection, 'GET', `${root}/tiktok/orders/${orderId}`));
      if (found.status === 200 && found.body?.order) {
        await reply(`${intro}Your order ${found.body.order.id} is ${words(found.body.order.status)}.`);
        await card({ type: 'order', order_id: found.body.order.id });
      } else {
        await reply(`${intro}I can only see the orders of this TikTok account.`);
      }
    } else if (/\brefund\b/.test(text)) {
      await reply(`${intro}A refund is asked for in TikTok: open the order in your TikTok Shop orders and choose Return or refund.`);
    } else if (/\bwhere\b/.test(text) && /\border\b/.test(text)) {
      const list = await act(connection, id, 'tiktok_orders', () => helpdesk(connection, 'GET', `${root}/tiktok/orders`));
      const latest = list.body?.orders?.[0];
      if (latest) {
        await reply(`${intro}Your order ${latest.id} is ${words(latest.status)}.`);
        await card({ type: 'order', order_id: latest.id });
      } else {
        await reply(`${intro}I see no TikTok Shop order on this account.`);
      }
    } else {
      await reply(`${intro}How can I help with your TikTok Shop order?`);
    }
  }

  // Turns of one conversation run one after another.
  function enqueue(connection, event) {
    const key = `${connection.id}:${event.conversation.id}`;
    const quietly = state.quietAccounts.has(connection.account_id);
    record({ kind: 'turn', connection_id: connection.id, account_id: connection.account_id, conversation_id: event.conversation.id, message_id: event.id, content: event.content, quiet: quietly });
    if (quietly) return undefined;
    const previous = state.queues.get(key) || Promise.resolve();
    const next = previous.then(() => turn(connection, event)).catch(error => {
      if (error instanceof TurnEnded) return;
      record({ kind: 'turn_failed', conversation_id: event.conversation.id, error: error.name });
      say(`a turn failed: ${error.name}`);
    });
    state.queues.set(key, next);
    return next;
  }

  // An incoming message is the shopper's: Chatwoot's payload of a contact
  // carries no `type` (app/models/contact.rb, webhook_data).
  const takesTurn = (connection, event) =>
    event.event === 'message_created' &&
    event.message_type === 'incoming' &&
    event.private === false &&
    event.conversation?.status === 'pending' &&
    connection.inbox_ids.includes(event.conversation?.inbox_id);

  // --- the AI service's endpoints -------------------------------------------

  function registration(request, body, response) {
    const token = bearer(request);
    const code = token && state.codes.get(token);
    if (!code) return send(response, 401, { error: 'unknown_code', message: 'This connection code is not known.' });
    if (code.refuse) {
      const refusal = () => send(response, code.refuse.status || 410, { error: code.refuse.error || 'refused', message: code.refuse.message || 'Refused.' });
      // An AI service slower than the helpdesk waits for.
      if (code.refuse.delay_ms) return void setTimeout(refusal, Number(code.refuse.delay_ms));
      return refusal();
    }
    if (code.used) return send(response, 409, { error: 'used', message: 'This connection code was used already.' });
    const data = parse(body);
    if (!data || data.contract !== 1 || !data.bot?.access_token || !data.bot?.secret) return send(response, 400, { error: 'invalid', message: 'The registration is not one of contract 1.' });
    code.used = true;
    state.sequence += 1;
    const id = `c${state.sequence}-${randomBytes(3).toString('hex')}`;
    const connection = {
      id,
      account_id: data.account.id,
      helpdesk_url: String(data.helpdesk_url || '').replace(/\/$/, ''),
      bot: { id: data.bot.id, access_token: data.bot.access_token, secret: data.bot.secret },
      inbox_ids: data.inbox_ids || [],
      phone_inbox_id: data.phone_inbox_id,
      removed: false,
      kind: code.kind || 'code',
    };
    state.connections.set(id, connection);
    record({ kind: 'registration', connection_id: id, account_id: connection.account_id, inbox_ids: connection.inbox_ids, phone_inbox_id: connection.phone_inbox_id, bot_id: connection.bot.id, via: connection.kind, helpdesk_url: connection.helpdesk_url });
    say(`registered connection ${id} for account ${connection.account_id}`);
    return send(response, 201, { connection_id: id, webhook_url: `${publicUrl}/webhooks/${id}` });
  }

  function removal(request, id, response) {
    const connection = state.connections.get(id);
    if (!connection || bearer(request) !== connection.bot.access_token) return send(response, 401, { error: 'unauthorized', message: 'Unknown connection.' });
    connection.removed = true;
    record({ kind: 'removal', connection_id: id });
    say(`removed connection ${id}`);
    return send(response, 204);
  }

  // PUT /connections/{id}/inboxes: the whole list after the change (§1.4).
  function inboxChange(request, id, raw, response) {
    const connection = state.connections.get(id);
    if (!connection || connection.removed || bearer(request) !== connection.bot.access_token) return send(response, 401, { error: 'unauthorized', message: 'Unknown connection.' });
    const data = parse(raw);
    if (!data || data.contract !== 1 || !Array.isArray(data.inbox_ids) || !data.inbox_ids.every(Number.isInteger)) {
      return send(response, 400, { error: 'invalid', message: 'The change is not one of contract 1.' });
    }
    const wanted = state.inboxSwitch;
    const setting = wanted && (wanted.account_id === undefined || wanted.account_id === null || Number(wanted.account_id) === connection.account_id) ? wanted : {};
    const entry = { kind: 'inbox_change', connection_id: id, account_id: connection.account_id, inbox_ids: data.inbox_ids };
    const answer = (status, body) => !response.destroyed && !response.writableEnded && send(response, status, body);
    if (setting.mode === 'unknown') {
      record({ ...entry, outcome: 'unknown' });
      return send(response, 404, { error: 'not_found' });
    }
    if (setting.mode === 'refuse') {
      record({ ...entry, outcome: 'refused' });
      return send(response, setting.status || 422, { error: setting.error || 'refused', message: setting.message || 'Refused.' });
    }
    // Silent: no answer before the helpdesk gives up (it waits 10 s), and the list is not taken.
    if (setting.mode === 'silent') {
      record({ ...entry, outcome: 'silent' });
      return void setTimeout(() => answer(503, { error: 'too_late' }), Number(setting.delay_ms ?? 15_000));
    }
    const accept = () => {
      connection.inbox_ids = data.inbox_ids;
      record({ ...entry, outcome: 'accepted' });
      say(`connection ${id} now answers in inboxes ${JSON.stringify(data.inbox_ids)}`);
      answer(204);
    };
    if (setting.delay_ms) return void setTimeout(accept, Number(setting.delay_ms));
    return accept();
  }

  // POST /connections/{id}/voice-sessions: a session for a website visitor
  // (§1.5). The log keeps that an address and a zone came, never the address.
  function voiceSession(request, id, raw, response) {
    const connection = state.connections.get(id);
    if (!connection || connection.removed || bearer(request) !== connection.bot.access_token) return send(response, 401, { error: 'unauthorized', message: 'Unknown connection.' });
    const data = parse(raw);
    const visitor = data?.visitor;
    if (!data || data.contract !== 1 || !Number.isInteger(data.inbox_id) || typeof visitor?.ip !== 'string' || !visitor.ip) {
      return send(response, 400, { error: 'invalid', message: 'The request is not one of contract 1.' });
    }
    const entry = { kind: 'voice_session', connection_id: id, account_id: connection.account_id, inbox_id: data.inbox_id, ip_given: true, time_zone: visitor.time_zone ?? null };
    if (!connection.inbox_ids.includes(data.inbox_id)) {
      record({ ...entry, outcome: 'inbox_not_connected' });
      return send(response, 403, { error: 'inbox_not_connected', message: 'The inbox is not one of the connection.' });
    }
    const setting = state.voiceSwitch || {};
    if (setting.mode === 'capped') {
      record({ ...entry, outcome: 'capped' });
      return send(response, 429, { error: 'merchant_capped', retry_after: setting.retry_after ?? 90 });
    }
    if (setting.mode === 'unknown') {
      record({ ...entry, outcome: 'unknown' });
      return send(response, 404, { error: 'not_found' });
    }
    if (setting.mode === 'no_agent') {
      record({ ...entry, outcome: 'no_agent' });
      return send(response, 409, { error: 'no_agent', message: 'No call agent answers for this merchant.' });
    }
    if (setting.mode === 'not_now') {
      record({ ...entry, outcome: 'not_now' });
      const refusal = { error: setting.error || 'allowance_used', message: 'No call can be taken now.', available_at: setting.available_at };
      const refuse = () => send(response, 409, refusal);
      return setting.meanwhile ? tellVoice(connection, setting.meanwhile).then(refuse) : refuse();
    }
    // Silent: no answer before the helpdesk gives up (it waits 13 s).
    if (setting.mode === 'silent') {
      record({ ...entry, outcome: 'silent' });
      return void setTimeout(() => !response.destroyed && !response.writableEnded && send(response, 503, { error: 'too_late' }), Number(setting.delay_ms ?? 16_000));
    }
    state.sequence += 1;
    const room = `e2e-voice-${state.sequence}`;
    record({ ...entry, outcome: 'session', room });
    return send(response, 201, { server_url: `${publicUrl.replace(/^http/, 'ws')}/media`, participant_token: `e2e-participant-${randomBytes(6).toString('hex')}`, room });
  }

  // PUT …/inclamo/ai/voice (§5.9) about the connection's account, with its own
  // token or with that of another connection.
  async function tellVoice(connection, message, credential = connection) {
    const result = await helpdesk({ ...connection, bot: credential.bot }, 'PUT', '/inclamo/ai/voice', { contract: 1, ...message });
    record({ kind: 'voice_state', connection_id: credential.id, account_id: connection.account_id, available: message.available ?? null, status: result.status });
    return result;
  }

  // An agent as the AI service lists it (§1.6): the first persona on besides
  // the handoff opens conversations; a switch the service would refuse is
  // marked not switchable.
  function listed(connection, agent) {
    const off = state.personasOff.get(`${connection.id}:${agent.agent_id}`) || new Set();
    const answering = agent.personas.filter(persona => persona.slug !== HANDOFF && !off.has(persona.slug));
    return {
      agent_id: agent.agent_id,
      channel: agent.channel,
      personas: agent.personas.map(persona => {
        const enabled = !off.has(persona.slug);
        return {
          ...persona,
          enabled,
          starts: persona.slug === answering[0]?.slug,
          switchable: agent.switching && persona.slug !== HANDOFF && !(enabled && answering.length <= 1),
        };
      }),
    };
  }

  // GET and PUT /connections/{id}/personas (§1.6), by the AI service's rules:
  // the handoff persona stays on, an agent without a classifier switches
  // nothing, and one persona besides the handoff stays on.
  function personas(request, id, raw, response) {
    const connection = state.connections.get(id);
    if (!connection || connection.removed || bearer(request) !== connection.bot.access_token) return send(response, 401, { error: 'invalid_token', message: 'Unknown connection.' });
    const entry = { kind: request.method === 'GET' ? 'persona_read' : 'persona_change', connection_id: id, account_id: connection.account_id };
    const setting = state.personaSwitch || {};
    if (setting.mode === 'unknown') {
      record({ ...entry, outcome: 'unknown' });
      return send(response, 404, { error: 'not_found' });
    }
    if (request.method === 'GET') {
      record({ ...entry, outcome: 'read' });
      return send(response, 200, { contract: 1, agents: PERSONAS.map(agent => listed(connection, agent)) });
    }
    const data = parse(raw);
    const enabled = data?.enabled;
    if (!data || data.contract !== 1 || typeof data.agent_id !== 'string' || !enabled || typeof enabled !== 'object' || Array.isArray(enabled) ||
        Object.keys(enabled).length === 0 || !Object.values(enabled).every(on => typeof on === 'boolean')) {
      return send(response, 400, { error: 'invalid_request', message: 'The change is not one of contract 1.' });
    }
    const change = { ...entry, agent_id: data.agent_id, enabled };
    const refuse = (error, message, status = 422) => {
      record({ ...change, outcome: 'refused', error });
      return send(response, status, { error, message });
    };
    if (setting.mode === 'refuse') return refuse(setting.error || 'refused', setting.message || 'Refused.', setting.status || 422);
    const agent = PERSONAS.find(item => item.agent_id === data.agent_id);
    if (!agent) return refuse('unknown_agent', 'The AI service has no such agent for this store.');
    const unknown = Object.keys(enabled).find(slug => !agent.personas.some(persona => persona.slug === slug));
    if (unknown) return refuse('unknown_persona', `The agent has no persona ${unknown}.`);
    const locked = Object.entries(enabled).find(([slug, on]) => !on && (slug === HANDOFF || !agent.switching));
    if (locked) {
      return refuse('persona_locked', locked[0] === HANDOFF
        ? 'The handoff persona cannot be switched off: the topics of every persona that is off go to it.'
        : `The persona ${locked[0]} cannot be switched off: this agent has no classifier and handoff persona.`);
    }
    const key = `${connection.id}:${agent.agent_id}`;
    const off = new Set(state.personasOff.get(key) || []);
    Object.entries(enabled).forEach(([slug, on]) => (on ? off.delete(slug) : off.add(slug)));
    if (agent.personas.every(persona => persona.slug === HANDOFF || off.has(persona.slug))) return refuse('no_persona_left', 'At least one persona besides handoff must stay on.');
    state.personasOff.set(key, off);
    record({ ...change, outcome: 'accepted' });
    say(`connection ${id}: personas of ${agent.agent_id} switched ${JSON.stringify(enabled)}`);
    return send(response, 200, listed(connection, agent));
  }

  // POST /connections/{id}/comment-turns: a question about a shopper's comments
  // (§1.7). The same turn may come again: it is one question all the same.
  function commentTurn(request, id, raw, response) {
    const connection = state.connections.get(id);
    if (!connection || connection.removed || bearer(request) !== connection.bot.access_token) return send(response, 401, { error: 'unauthorized', message: 'Unknown connection.' });
    const data = parse(raw);
    const entry = { kind: 'comment_turn', connection_id: id, account_id: connection.account_id, turn_id: data?.turn_id ?? null, asked_by: data?.asked_by ?? null };
    const answer = (status, outcome, body) => {
      record({ ...entry, outcome, answered: status });
      return send(response, status, body);
    };
    const wrong = problemOfCommentTurn(data);
    if (wrong) return answer(400, 'invalid', { error: 'invalid', message: `The question is not one of contract 1: ${wrong}.` });
    const rules = state.commentRules.get(connection.account_id) || {};
    if (rules.mode === 'unknown') return answer(rules.status || 404, 'unknown', { error: 'not_found' });
    if (rules.mode === 'refuse') return answer(rules.status || 403, 'refused', { error: 'refused', message: 'Refused on purpose.' });
    if (rules.mode === 'failing') return answer(rules.status || 503, 'failing', { error: 'failing_on_purpose' });
    const known = state.commentTurns.get(data.turn_id);
    if (known) {
      known.arrivals += 1;
      return answer(202, 'again');
    }
    const turn = { connection_id: id, account_id: connection.account_id, arrivals: 1, turn: data, decisions: [] };
    state.commentTurns.set(data.turn_id, turn);
    if (state.commentTurns.size > 500) state.commentTurns.delete(state.commentTurns.keys().next().value);
    answer(202, 'accepted');
    const rule = (rules.decisions || []).find(({ asked }) => data.comments.some(comment => comment.text.includes(asked)));
    if (!rule) return undefined;
    const { asked, ...decision } = rule;
    const deciding = decide(turn, decision).catch(error => say(`a decision failed: ${error.name}`));
    state.queues.set(`comment:${data.turn_id}`, deciding);
    return undefined;
  }

  // The decision about a turn (§5.6), with the token of the connection it came
  // to: about all of its comments, the reply to the last, unless said.
  async function decide(turn, given) {
    const ids = turn.turn.comments.map(comment => comment.id);
    const decision = { ...DECISION, covers: ids, target: ids.at(-1), ...given };
    const result = await helpdesk(state.connections.get(turn.connection_id), 'POST', `/inclamo/comment-turns/${turn.turn.turn_id}/decision`, decision);
    turn.decisions.push({ decision, ...result });
    record({
      kind: 'comment_decision', account_id: turn.account_id, turn_id: turn.turn.turn_id, category: decision.category,
      disposition: decision.disposition, status: result.status, answer: result.body?.state ?? result.body?.error ?? null, reason: result.body?.reason ?? null,
    });
    return result;
  }

  function delivery(request, id, raw, response) {
    const connection = state.connections.get(id);
    const deliveryId = request.headers['x-chatwoot-delivery'];
    const event = parse(raw) || {};
    const entry = {
      kind: 'delivery',
      connection_id: id,
      delivery_id: deliveryId,
      event: event.event,
      message_type: event.message_type,
      sender_type: event.sender?.type ?? null,
      private: event.private,
      content: event.content,
      attachments: (event.attachments || []).map(file => ({ file_type: file.file_type, content_type: file.content_type, file_size: file.file_size, has_url: !!file.data_url })),
      conversation_id: event.conversation?.id ?? event.id,
      conversation_status: event.conversation?.status ?? event.status,
      changed: event.changed_attributes ? event.changed_attributes.flatMap(change => Object.keys(change)) : undefined,
      // The persona a website widget's starter opened the conversation in (§2.3).
      persona: event.conversation?.custom_attributes?.inclamo_persona ?? null,
    };
    if (!connection || connection.removed) return reply(404, 'unknown_connection');
    state.raw.push({ conversation_id: entry.conversation_id, event: event.event, body: event });
    if (state.raw.length > 300) state.raw.shift();
    const verdict = verify(connection.bot.secret, request.headers, raw);
    if (verdict !== 'valid') return reply(401, verdict);
    if (state.seen.has(deliveryId)) return reply(200, 'duplicate');
    state.seen.add(deliveryId);
    if (state.failWith) return reply(state.failWith, 'failing_on_purpose');
    reply(200, 'accepted');
    if (takesTurn(connection, event)) enqueue(connection, event);
    return undefined;

    function reply(status, outcome) {
      record({ ...entry, verified: outcome !== 'bad_signature' && outcome !== 'old_timestamp' && outcome !== 'unknown_connection', outcome, answered: status });
      return send(response, status, { outcome });
    }
  }

  // --- the tests' control API -------------------------------------------------

  async function control(request, path, body, response) {
    const data = parse(body) || {};
    if (request.method === 'POST' && path === '/__e2e/codes') {
      const token = randomBytes(24).toString('base64url');
      state.codes.set(token, { refuse: data.refuse || null, used: false, kind: 'code' });
      const code = `aic1.${Buffer.from(JSON.stringify({ service_url: publicUrl, token })).toString('base64url')}`;
      return send(response, 201, { code });
    }
    // A pairing token for the store app: the code's two fields as they are,
    // which the app sends to the helpdesk (docs/app-agent-connection.md §3.1).
    if (request.method === 'POST' && path === '/__e2e/tokens') {
      const token = randomBytes(24).toString('base64url');
      state.codes.set(token, { refuse: data.refuse || null, used: false, kind: 'pairing' });
      return send(response, 201, { service_url: publicUrl, token });
    }
    if (request.method === 'GET' && path === '/__e2e/log') return send(response, 200, { log: state.log });
    if (request.method === 'GET' && path === '/__e2e/raw') {
      const wanted = Number(new URL(request.url, 'http://stand-in').searchParams.get('conversation_id'));
      return send(response, 200, { deliveries: state.raw.filter(item => item.conversation_id === wanted) });
    }
    if (request.method === 'DELETE' && path === '/__e2e/log') {
      state.log = [];
      return send(response, 204);
    }
    if (request.method === 'POST' && path === '/__e2e/slow') {
      state.slowMs = Number.isInteger(data.ms) && data.ms >= 0 ? data.ms : 60_000;
      return send(response, 200, { slow_ms: state.slowMs });
    }
    // Lets every held turn send its reply now.
    if (request.method === 'POST' && path === '/__e2e/release') {
      const held = state.held.splice(0);
      held.forEach(release => release());
      return send(response, 200, { released: held.length });
    }
    // Whether the agent of an account is quiet from now on.
    if (request.method === 'POST' && path === '/__e2e/turns') {
      if (!Number.isInteger(data.account_id)) return send(response, 400, { error: 'account_id' });
      state.quietAccounts[data.quiet ? 'add' : 'delete'](data.account_id);
      return send(response, 200, { account_id: data.account_id, quiet: !!data.quiet });
    }
    // What the agent of an account answers from now on (see answers); without
    // `answers`, by the rules again.
    if (request.method === 'POST' && path === '/__e2e/answers') {
      const { account_id: accountId, answers = [] } = data;
      const fits = one => one && typeof one === 'object' && Object.entries(one).every(([name, value]) => typeof value === { asked: 'string', text: 'string', hold: 'boolean' }[name]);
      if (!Number.isInteger(accountId) || !Array.isArray(answers) || !answers.every(fits)) return send(response, 400, { error: 'answers' });
      state.answers.set(accountId, answers);
      return send(response, 200, { account_id: accountId, answers });
    }
    // How the change of a connection's inboxes is answered from now on; an
    // empty body accepts again.
    if (request.method === 'POST' && path === '/__e2e/inboxes') {
      state.inboxSwitch = data.mode ? data : null;
      return send(response, 200, { inboxes: state.inboxSwitch });
    }
    // How a request for a voice session is answered from now on; an empty
    // body gives sessions again.
    if (request.method === 'POST' && path === '/__e2e/voice') {
      state.voiceSwitch = data.mode ? data : null;
      return send(response, 200, { voice: state.voiceSwitch });
    }
    // Tells the helpdesk now whether voice calls can be taken in an account
    // (§5.9), with the token of its latest connection or, with
    // `as_account_id`, of that account's; answers what the helpdesk said.
    if (request.method === 'POST' && path === '/__e2e/voice-state') {
      const connection = latest(data.account_id);
      const credential = data.as_account_id === undefined ? connection : latest(data.as_account_id);
      if (!connection || !credential) return send(response, 404, {});
      const result = await tellVoice(connection, data.message || {}, credential);
      return send(response, 200, { status: result.status, body: result.body });
    }
    // How the persona calls are answered from now on; an empty body answers by
    // the rules again. With `reset`, every persona of every connection is on.
    if (request.method === 'POST' && path === '/__e2e/personas') {
      state.personaSwitch = data.mode ? data : null;
      if (data.reset) state.personasOff.clear();
      return send(response, 200, { personas: state.personaSwitch });
    }
    // How the questions about an account's comments are met from now on (see
    // commentRules); without a mode and decisions they are kept for the test.
    if (request.method === 'POST' && path === '/__e2e/comment-turns') {
      const { account_id: accountId, ...rules } = data;
      if (!Number.isInteger(accountId)) return send(response, 400, { error: 'account_id' });
      state.commentRules.set(accountId, rules);
      return send(response, 200, { comment_turns: rules });
    }
    // The questions about an account's comments, the oldest first.
    if (request.method === 'GET' && path === '/__e2e/comment-turns') {
      const wanted = Number(new URL(request.url, 'http://stand-in').searchParams.get('account_id'));
      return send(response, 200, { turns: [...state.commentTurns.values()].filter(turn => turn.account_id === wanted) });
    }
    // Decides a turn now, also one that is decided or overtaken already, and
    // answers what the helpdesk said to it.
    if (request.method === 'POST' && path === '/__e2e/comment-decision') {
      const turn = state.commentTurns.get(data.turn_id);
      if (!turn) return send(response, 404, {});
      return send(response, 200, await decide(turn, data.decision || {}));
    }
    if (request.method === 'POST' && path === '/__e2e/fail') {
      state.failWith = data.status ? Number(data.status) : null;
      return send(response, 200, { fail_with: state.failWith });
    }
    if (request.method === 'GET' && path === '/__e2e/connection') {
      const connection = latest(new URL(request.url, 'http://stand-in').searchParams.get('account_id') ?? undefined);
      if (!connection) return send(response, 404, {});
      return send(response, 200, { id: connection.id, account_id: connection.account_id, inbox_ids: connection.inbox_ids, phone_inbox_id: connection.phone_inbox_id, bot_id: connection.bot.id, removed: connection.removed, via: connection.kind });
    }
    // What the agent reads of a conversation, through the helpdesk's endpoint.
    if (request.method === 'POST' && path === '/__e2e/read') {
      const connection = latest(data.account_id);
      if (!connection) return send(response, 404, {});
      const result = await helpdesk(connection, 'GET', `/inclamo/ai/conversations/${data.conversation_id}/messages${data.limit ? `?limit=${data.limit}` : ''}`);
      return send(response, 200, result);
    }
    // Deterministic order-tool calls use the registered bot token internally.
    // Only the private test stack exposes this control API; secrets never leave it.
    if (request.method === 'POST' && path === '/__e2e/order-tool') {
      const connection = latest(data.account_id);
      if (!connection) return send(response, 404, {});
      if (!Number.isInteger(data.conversation_id) || !['context', 'propose', 'execute'].includes(data.tool)) return send(response, 400, { error: 'invalid_tool' });
      const root = `/inclamo/ai/conversations/${data.conversation_id}`;
      if (data.tool === 'execute' && !Number.isInteger(data.proposal_id)) return send(response, 400, { error: 'invalid_proposal' });
      const route = data.tool === 'context' ? `${root}/orders` : data.tool === 'propose' ? `${root}/proposals` : `${root}/proposals/${data.proposal_id}/execute`;
      return send(response, 200, await helpdesk(connection, data.tool === 'context' ? 'GET' : 'POST', route, data.payload));
    }
    // Files a finished call with the latest connection's token, even after it
    // was removed (docs/ai-connector-calls.md). The log keeps the call's id
    // and the answer's status, never the call.
    if (request.method === 'POST' && path === '/__e2e/call') {
      const connection = latest(data.account_id);
      if (!connection) return send(response, 404, {});
      const result = await helpdesk(connection, 'POST', '/inclamo/calls', data.call);
      record({ kind: 'call_filed', connection_id: connection.id, call_id: typeof data.call?.call_id === 'string' ? data.call.call_id : null, status: result.status });
      return send(response, 200, { status: result.status, body: result.body });
    }
    // A reply with the latest connection's token, even after it was removed:
    // through Chatwoot's message call, or the protected reply with `protected`.
    if (request.method === 'POST' && path === '/__e2e/reply') {
      const connection = latest(data.account_id);
      if (!connection) return send(response, 404, {});
      const content = typeof data.content === 'string' ? data.content : 'A reply of the stand-in.';
      const route = data.protected ? `/inclamo/ai/conversations/${data.conversation_id}/reply` : `/conversations/${data.conversation_id}/messages`;
      const result = await helpdesk(connection, 'POST', route, { content });
      return send(response, 200, { status: result.status, body: result.body });
    }
    return send(response, 404, { error: 'not_found' });
  }

  const server = createServer((request, response) => {
    const chunks = [];
    request.on('data', chunk => chunks.push(chunk));
    request.on('end', () => {
      const raw = Buffer.concat(chunks).toString('utf8');
      const path = new URL(request.url, 'http://stand-in').pathname;
      Promise.resolve()
        .then(() => {
          if (path.startsWith('/__e2e/')) return control(request, path, raw, response);
          if (request.method === 'POST' && path === '/connections') return registration(request, raw, response);
          const removing = path.match(/^\/connections\/([^/]+)$/);
          if (request.method === 'DELETE' && removing) return removal(request, decodeURIComponent(removing[1]), response);
          const changing = path.match(/^\/connections\/([^/]+)\/inboxes$/);
          if (request.method === 'PUT' && changing) return inboxChange(request, decodeURIComponent(changing[1]), raw, response);
          const voice = path.match(/^\/connections\/([^/]+)\/voice-sessions$/);
          if (request.method === 'POST' && voice) return voiceSession(request, decodeURIComponent(voice[1]), raw, response);
          const persona = path.match(/^\/connections\/([^/]+)\/personas$/);
          if ((request.method === 'GET' || request.method === 'PUT') && persona) return personas(request, decodeURIComponent(persona[1]), raw, response);
          const comments = path.match(/^\/connections\/([^/]+)\/comment-turns$/);
          if (request.method === 'POST' && comments) return commentTurn(request, decodeURIComponent(comments[1]), raw, response);
          const hook = path.match(/^\/webhooks\/([^/]+)$/);
          if (request.method === 'POST' && hook) return delivery(request, hook[1], raw, response);
          record({ kind: 'unknown_request', method: request.method, path });
          return send(response, 404, { error: 'not_found' });
        })
        .catch(error => {
          say(`a request failed: ${error.name}`);
          if (!response.headersSent) send(response, 500, { error: 'stand_in_failed' });
        });
    });
  });
  // An idle connection is closed by the client alone. After a stall of the
  // machine the usual five seconds would be over before a request that waits
  // already is read, and its caller would get a reset connection.
  server.keepAliveTimeout = 0;

  return { server, state, idle: () => Promise.all(state.queues.values()) };
}

// 'valid', 'bad_signature' or 'old_timestamp' (docs/ai-connector.md §2.1).
export function verify(secret, headers, raw, now = Date.now()) {
  const timestamp = headers['x-chatwoot-timestamp'];
  const signature = String(headers['x-chatwoot-signature'] || '');
  const expected = `sha256=${createHmac('sha256', secret).update(`${timestamp}.${raw}`).digest('hex')}`;
  const given = Buffer.from(signature);
  const wanted = Buffer.from(expected);
  if (!timestamp || given.length !== wanted.length || !timingSafeEqual(given, wanted)) return 'bad_signature';
  if (Math.abs(now / 1000 - Number(timestamp)) > MAX_AGE_SECONDS) return 'old_timestamp';
  return 'valid';
}

// What keeps a question about comments from being one of contract 1
// (docs/ai-connector.md §1.7), or null.
export function problemOfCommentTurn(data) {
  const text = value => typeof value === 'string';
  const orNull = (value, right) => value === null || right(value);
  const said = (item, right) => right(item) && text(item.text) && text(item.written_at);
  const { source, post, comments, earlier, reply } = data || {};
  const product = post?.product;
  const checks = {
    contract: () => data?.contract === 1,
    turn_id: () => text(data.turn_id) && data.turn_id !== '',
    asked_by: () => ['comment', 'person'].includes(data.asked_by),
    source: () => ['facebook', 'instagram'].includes(source?.network) && text(source.name),
    post: () => ['post', 'reel'].includes(post?.kind) && ['caption', 'permalink', 'published_at', 'link'].every(field => orNull(post[field], text)),
    product: () => orNull(product, () => text(product?.title) && text(product.currency) && typeof product.available === 'boolean' && Array.isArray(product.options)
      && orNull(product.url, text) && orNull(product.price, text)),
    comments: () => Array.isArray(comments) && comments.length > 0 && comments.every(comment => said(comment, item => Number.isInteger(item?.id))),
    earlier: () => Array.isArray(earlier) && earlier.every(one => said(one, item => ['shopper', 'store'].includes(item?.from))),
    reply: () => Number.isInteger(reply?.max_length) && orNull(reply.language, text),
  };
  return Object.keys(checks).find(name => !checks[name]()) ?? null;
}

function bearer(request) {
  const [scheme, token] = String(request.headers.authorization || '').split(' ');
  return scheme === 'Bearer' && token ? token : null;
}

function parse(text) {
  try {
    return text ? JSON.parse(text) : null;
  } catch (error) {
    return null;
  }
}

function send(response, status, body) {
  response.writeHead(status, body === undefined ? {} : { 'Content-Type': 'application/json' });
  response.end(body === undefined ? undefined : JSON.stringify(body));
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const port = Number(process.env.PORT || 8090);
  const publicUrl = (process.env.PUBLIC_URL || `http://localhost:${port}`).replace(/\/$/, '');
  createStandIn({ publicUrl }).server.listen(port, () => console.log(`stand-in: listening on ${port} as ${publicUrl}`));
}
