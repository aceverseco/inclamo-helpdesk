// A stand-in for the marketplaces, for the end-to-end tests of the shops
// connected on them (docs/behavior/marketplace-connection/spec.md). It plays
// the platforms' side of every call the helpdesk makes, so that the channel
// runs without a marketplace and without a store.
//
// The first part of the path names the platform: /prom/... is Prom, /olx/...
// is OLX, /rozetka/... is Rozetka, /epicentr/... is Epicentr, /monomarket/... is monomarket. What a platform answers, its paths,
// authorization, field names and errors, is in platforms/<key>.mjs, with the
// helpers of common.mjs; this file has the control API, the answers a test asks
// for in place of the usual ones, and the two lists of what the helpdesk did.
//
// A test drives it through /__e2e (JSON in, JSON out). <key> is a platform:
//
//   GET    /__e2e/status            { platforms }: the platforms it plays
//   POST   /__e2e/<key>/shops       a shop, and a key that opens it with the rights given
//   POST   /__e2e/<key>/threads     a dialog of a shop, with its messages so far
//   POST   /__e2e/<key>/messages    { thread, author, text, files, written_at }: a message in it;
//                                   { messages: [...] }: several, in any dialogs, all at
//                                   once, so that no reading comes between them
//   PATCH  /__e2e/<key>/messages    { id, text }: its author corrected it
//   GET    /__e2e/<key>/messages?thread=   the dialog as it stands on the platform
//   POST   /__e2e/<key>/settings    how the platform behaves where its documents
//                                   leave room; each platform names its own
//   POST   /__e2e/<key>/behaviour   { next: [{ call, answer, times }] }: how the next
//                                   calls are met, see RULE below. A new list takes the
//                                   place of the earlier one and lets go of what is held
//   DELETE /__e2e/<key>/behaviour   as usual again: no rules, and the settings of a start
//   GET    /__e2e/<key>/sent        what the helpdesk sent, the oldest first
//   GET    /__e2e/<key>/requests    the calls received, the oldest first
//   DELETE /__e2e/log               forgets both lists of every platform
//   POST   /__e2e/<key>/<other>     what only this platform has, such as signing in
//
// The outcome of a request: asked, held, sending (a file that comes slowly),
// answered, dropped (we broke the connection) or given_up (the helpdesk did,
// before it had the whole answer). `more` marks a full page, after which the
// next one is asked for.
// `sent` and `requests` take ?shop=, ?thread= and ?call=. A key or a token is
// named there only by the shop it belongs to (`shop` is null for one no shop
// has), and none is ever logged. No dependencies: node >= 20.
import { createServer } from 'node:http';
import { fileURLToPath } from 'node:url';
import { setTimeout as wait } from 'node:timers/promises';
import { ControlError, allow, parse } from './common.mjs';
import { epicentr } from './platforms/epicentr.mjs';
import { monomarket } from './platforms/monomarket.mjs';
import { olx } from './platforms/olx.mjs';
import { prom } from './platforms/prom.mjs';
import { rozetka } from './platforms/rozetka.mjs';

// What a platform module gives:
//   key                 its name in the path;
//   calls               the names of the calls it answers;
//   refusals            the names a rule may give its `error`, where there are any;
//   create({ publicUrl, now, env })   the platform with nobody on it yet:
//     identify(asked)   what a request is: { call, shop, thread, site, query, sending },
//                       `call` null for a path the platform does not have and
//                       `sending` { text, files } for a call that sends a message;
//     perform(asked, named)      carries it out: { status, body, headers, takes_ms, more,
//                       message_id, told_id, reason }, `reason` when a message was not
//                       taken, `told_id` where the answer may name it by another number,
//                       `takes_ms` when the bytes of `body` come slowly and `more` for a
//                       page as long as was asked for, which may have another behind it;
//     refusal(rule, named), throttled(rule)   the platform's own way to say either;
//     control           { shops, threads, messages, settings }, each a function of
//                       the test's body, edit(body), dialog(query), usual(), which gives
//                       the settings of a start back, and `own`, the functions only
//                       this platform has, where there are any.
export const PLATFORMS = [epicentr, monomarket, olx, prom, rozetka];

// One rule of `behaviour.next`. The first rule that fits a call and has times
// left meets it: `call` is one of the platform's calls or '*', and `shop`,
// `thread` and `site` narrow it, `thread: null` to the calls that name no
// dialog, such as the reading of a whole list. `times` is a number (1) or 'always'.
//   refuse       the platform's own refusal, or `status`, with `message`, or
//                `error`, one of the platform's `refusals`;
//   throttle     too many requests, wait `retry_after` seconds (on Prom 5; null names no time);
//   drop_answer  the call is carried out and the connection breaks before the
//                answer: the helpdesk cannot know whether it was taken;
//   hold         the call is carried out and its answer comes after `ms`
//                (60000), or as soon as a new list is given.
// With `perform: false` the last two do not carry the call out: it was lost on
// its way, and the connection breaks. With `perform: 'late'` they carry it out
// only after `ms`: for drop_answer that is a message that turns up in its dialog
// a while after the connection broke. And with `perform: true` a refusal is said
// of a call that was carried out, as when a gateway in between gave up on it.
// One dialog the platform does not give is a rule for the call that reads it
// with its `thread`; a shop that is out altogether is one for '*' with its `shop`.
const RULE = ['call', 'answer', 'times', 'shop', 'thread', 'site', 'status', 'error', 'message', 'retry_after', 'ms', 'perform'];
const ANSWERS = ['refuse', 'throttle', 'drop_answer', 'hold'];
const PERFORM = [true, false, 'late'];
const LIST_LIMIT = 5_000;
// The pieces a slow file comes in are so far apart, or closer.
const PIECE_MS = 500;

export function createStandIn({ publicUrl, platforms = PLATFORMS, quiet = false, now = () => Date.now(), env = process.env } = {}) {
  const say = (...args) => quiet || console.log('stand-in marketplaces:', ...args);
  const state = new Map(
    platforms.map(platform => [platform.key, { platform, plays: platform.create({ publicUrl, now, env }), rules: [], held: new Set(), sent: [], requests: [] }])
  );
  const keep = (list, entry) => {
    list.push(entry);
    if (list.length > LIST_LIMIT) list.shift();
    return entry;
  };

  // --- the platforms -----------------------------------------------------------

  function ruleFor(place, named) {
    const fits = (wanted, given) => wanted === undefined || String(wanted) === String(given ?? null);
    const rule = place.rules.find(
      one => one.left > 0 && (one.call === '*' || one.call === named.call) && ['shop', 'thread', 'site'].every(name => fits(one[name], named[name]))
    );
    if (rule) rule.left -= 1;
    return rule;
  }

  const heldBack = (place, ms) =>
    new Promise(resolve => {
      const letGo = () => {
        clearTimeout(timer);
        place.held.delete(letGo);
        resolve();
      };
      const timer = setTimeout(letGo, ms);
      place.held.add(letGo);
    });

  async function platformCall(place, asked, request, response) {
    const { plays } = place;
    const named = await plays.identify(asked);
    const { call, shop = null, thread = null, site = null, query = {}, sending = null } = named;
    const rule = call && ruleFor(place, named);
    const at = new Date(now()).toISOString();
    // Written down as it comes in: a test waits for a call that is still held.
    const entry = keep(place.requests, { at, call, method: asked.method, path: asked.path, query, shop, thread, site, behaviour: rule?.answer ?? null, status: null, more: false, outcome: 'asked' });
    const message = sending && keep(place.sent, { at, call, shop, thread, site, ...sending, outcome: 'asked', message_id: null, reason: null, answered: false, answered_at: null });
    const settle = answer => {
      if (!message) return;
      if (!answer) message.outcome = 'lost';
      else Object.assign(message, answer.message_id ? { outcome: 'accepted', message_id: answer.message_id } : { outcome: 'refused', reason: answer.reason ?? null });
      if (answer?.told_id !== undefined) message.told_id = answer.told_id;
    };
    const carryOut = async () => {
      const answer = await plays.perform(asked, named);
      settle(answer);
      return answer;
    };
    response.on('close', () => {
      if (!response.writableFinished && entry.outcome !== 'dropped') entry.outcome = 'given_up';
    });
    const finish = async answer => {
      Object.assign(entry, { status: answer.status, more: !!answer.more, outcome: answer.takes_ms ? 'sending' : 'answered' });
      if (message) Object.assign(message, { answered: true, answered_at: new Date(now()).toISOString() });
      say(`${place.platform.key} ${call ?? `${asked.method} an unknown path`}: ${answer.status}, shop ${shop ?? 'none'}`);
      if (!answer.takes_ms) return send(response, answer.status, answer.body, answer.headers);
      await sendSlowly(response, answer);
      if (!response.destroyed) entry.outcome = 'answered';
      return undefined;
    };

    if (rule?.answer === 'throttle' || rule?.answer === 'refuse') {
      const answer = rule.answer === 'throttle' ? plays.throttled(rule) : plays.refusal(rule, named);
      if (rule.perform === true) await carryOut();
      else settle(answer);
      return finish(answer);
    }
    const drop = () => {
      entry.outcome = 'dropped';
      say(`${place.platform.key} ${call}: the connection broke, shop ${shop ?? 'none'}`);
      request.socket.destroy();
    };
    const late = rule?.perform === 'late';
    let answer = null;
    if (rule?.perform === false) settle(null);
    else if (!late) answer = await carryOut();
    if (rule?.answer === 'drop_answer') drop();
    if (rule?.answer === 'hold') entry.outcome = 'held';
    if (rule?.answer === 'hold' || late) await heldBack(place, rule.ms);
    if (late) answer = await carryOut();
    if (response.destroyed || request.socket.destroyed) return undefined;
    return answer ? finish(answer) : drop();
  }

  // --- the tests' control API --------------------------------------------------

  function behaviour(place, data) {
    if (!Array.isArray(data.next)) throw new ControlError('next is a list of rules');
    const rules = data.next.map(rule => {
      const unknown = Object.keys(rule).find(name => !RULE.includes(name));
      if (unknown) throw new ControlError(`a rule has no field ${unknown}`);
      if (rule.call !== '*' && !place.platform.calls.includes(rule.call)) throw new ControlError(`call is * or one of ${place.platform.calls.join(', ')}`);
      if (!ANSWERS.includes(rule.answer)) throw new ControlError(`answer is one of ${ANSWERS.join(', ')}`);
      if (rule.error !== undefined && !place.platform.refusals?.includes(rule.error)) {
        throw new ControlError(`error is one of ${place.platform.refusals?.join(', ') ?? 'none on this platform'}`);
      }
      const times = rule.times ?? 1;
      if (rule.perform !== undefined && !PERFORM.includes(rule.perform)) throw new ControlError(`perform is one of ${PERFORM.join(', ')}`);
      if (times !== 'always' && !(Number.isInteger(times) && times > 0)) throw new ControlError("times is a whole number from 1, or 'always'");
      return { ...rule, ms: rule.ms ?? 60_000, left: times === 'always' ? Infinity : times };
    });
    place.rules = rules;
    [...place.held].forEach(letGo => letGo());
    return { next: rules.length };
  }

  const filtered = (list, query) => list.filter(entry => ['shop', 'thread', 'call'].every(name => !query.has(name) || String(entry[name]) === query.get(name)));

  function control(method, path, query, data) {
    const [name, action] = path.split('/').filter(Boolean).slice(1);
    if (method === 'GET' && name === 'status') return [200, { platforms: [...state.keys()] }];
    if (method === 'DELETE' && name === 'log') {
      state.forEach(place => Object.assign(place, { sent: [], requests: [] }));
      return [204];
    }
    const place = state.get(name);
    if (!place) return [404, { error: 'not_found', message: 'no such platform' }];
    const { plays } = place;
    if (method === 'GET' && action === 'sent') return [200, { sent: filtered(place.sent, query) }];
    if (method === 'GET' && action === 'requests') return [200, { requests: filtered(place.requests, query) }];
    if (method === 'GET' && action === 'messages') return [200, { messages: plays.control.dialog(Object.fromEntries(query)) }];
    if (method === 'PATCH' && action === 'messages') return [200, plays.control.edit(data)];
    if (method === 'POST' && action === 'behaviour') return [200, behaviour(place, data)];
    if (method === 'DELETE' && action === 'behaviour') {
      behaviour(place, { next: [] });
      plays.control.usual();
      return [204];
    }
    if (method === 'POST' && action === 'messages' && Array.isArray(data.messages)) {
      allow(data, ['messages']);
      return [201, { messages: data.messages.map(one => plays.control.messages(one)) }];
    }
    if (method === 'POST' && ['shops', 'threads', 'messages'].includes(action)) return [201, plays.control[action](data)];
    if (method === 'POST' && action === 'settings') return [200, plays.control.settings(data)];
    if (method === 'POST' && Object.hasOwn(plays.control.own ?? {}, action ?? '')) return [200, plays.control.own[action](data)];
    return [404, { error: 'not_found' }];
  }

  // --- one door for both -------------------------------------------------------

  async function answer(request, raw, response) {
    const url = new URL(request.url, 'http://stand-in');
    const [first] = url.pathname.split('/').filter(Boolean);
    if (first === '__e2e') {
      const data = raw.length ? parse(raw.toString('utf8')) : {};
      if (!data || typeof data !== 'object') return send(response, 400, { error: 'invalid', message: 'the body is not a JSON object' });
      return send(response, ...control(request.method, url.pathname, url.searchParams, data));
    }
    const place = state.get(first);
    if (!place) return send(response, 404, { error: 'not_found' });
    return platformCall(place, { method: request.method, path: url.pathname.slice(first.length + 1), query: url.searchParams, headers: request.headers, raw }, request, response);
  }

  const server = createServer((request, response) => {
    const chunks = [];
    request.on('data', chunk => chunks.push(chunk));
    request.on('end', () => {
      answer(request, Buffer.concat(chunks), response).catch(error => {
        if (error instanceof ControlError) return send(response, 400, { error: 'invalid', message: error.message });
        // By name alone: a message could quote what the request held.
        say(`a request failed: ${error.name}`);
        return response.headersSent ? response.destroy() : send(response, 500, { error: 'Internal Server Error' });
      });
    });
  });
  // An idle connection is closed by the client alone. After a stall of the
  // machine the usual five seconds would be over before a request that waits
  // already is read, and its caller would get a reset connection.
  server.keepAliveTimeout = 0;

  return { server };
}

// `body` is an object, sent as JSON, or the bytes of a file.
function send(response, status, body, headers = {}) {
  if (body === undefined) return response.writeHead(status, headers).end();
  const isFile = Buffer.isBuffer(body);
  response.writeHead(status, { 'Content-Type': 'application/json', ...headers });
  return response.end(isFile ? body : JSON.stringify(body));
}

// The bytes a few at a time, evenly over `takes_ms`, until the other side has
// them or has had enough.
async function sendSlowly(response, { status, body, headers = {}, takes_ms: takesMs }) {
  response.writeHead(status, { ...headers, 'Content-Length': body.length });
  response.flushHeaders();
  const pieces = Math.max(1, Math.min(body.length, Math.ceil(takesMs / PIECE_MS)));
  for (let piece = 0; piece < pieces; piece += 1) {
    await wait(takesMs / pieces);
    if (response.destroyed) return;
    response.write(body.subarray(Math.floor((piece * body.length) / pieces), Math.floor(((piece + 1) * body.length) / pieces)));
  }
  response.end();
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const port = Number(process.env.PORT || 8094);
  const publicUrl = (process.env.PUBLIC_URL || `http://localhost:${port}`).replace(/\/$/, '');
  createStandIn({ publicUrl }).server.listen(port, () => console.log(`stand-in marketplaces: listening on ${port}`));
}
