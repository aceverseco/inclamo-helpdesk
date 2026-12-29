// A stand-in for hCaptcha, for the end-to-end tests of making an account on the
// website (docs/behavior/website-sign-up). It plays both sides of hCaptcha a
// site meets, as its developer guide describes them, so that no test reaches
// hCaptcha and nobody has to prove they are a person:
//
//   - the script the page loads: GET /1/api.js draws a box to tick in each
//     `.h-captcha` of the page. Ticked, it asks the stand-in for an answer to
//     the site key the page names, and puts it in the page's form as
//     `h-captcha-response`, and as `g-recaptcha-response`, as hCaptcha does;
//   - the check the site's server makes: POST /siteverify takes the secret, the
//     answer and the site key as a form, and says { success }, with hCaptcha's
//     `error-codes` when not. An answer holds for two minutes and for one check.
//
// A test drives it through a control API under /__e2e (JSON in, JSON out):
//
//   GET  /__e2e/status   { configured }: whether it holds the site key and the secret
//   POST /__e2e/next     { answer }: how the next check alone goes: `silence` gives no
//                        answer at all, `refuse` does not confirm a good one,
//                        `wrong-secret` says that the site's secret is not one
//   GET  /__e2e/checks   the checks, oldest first: { outcome, visitor }, where `visitor`
//                        says whether the site named the visitor's network address;
//                        never a secret or an answer
//
// It never logs or answers the secret. No dependencies: node >= 20.
import { createServer } from 'node:http';
import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import { fileURLToPath } from 'node:url';

export const SCRIPT_PATH = '/1/api.js';
export const ANSWER_PATH = '/answer';
export const VERIFY_PATH = '/siteverify';

const ANSWER_LIFETIME_MS = 2 * 60_000;
const BODY_LIMIT = 64 * 1024;
// What a check that a test planned to be refused says, in hCaptcha's words.
const PLANNED_ERRORS = { refuse: 'invalid-input-response', 'wrong-secret': 'invalid-input-secret' };

// Runs in the page. hCaptcha draws a frame of its own; a box in the page is
// enough for a test to tick.
const WIDGET = `(() => {
  const home = new URL(document.currentScript.src).origin;
  document.querySelectorAll('.h-captcha').forEach(widget => {
    const answers = ['g-recaptcha-response', 'h-captcha-response'].map(name => Object.assign(document.createElement('textarea'), { name, hidden: true }));
    const box = Object.assign(document.createElement('input'), { type: 'checkbox' });
    const label = document.createElement('label');
    label.append(box, ' I am human');
    box.addEventListener('change', async () => {
      const response = await fetch(home + '${ANSWER_PATH}', { method: 'POST', body: widget.dataset.sitekey });
      const answer = response.ok ? await response.text() : '';
      answers.forEach(field => { field.value = answer; });
    });
    widget.append(label, ...answers);
  });
})();
`;

export function createStandIn({ siteKey, secret, quiet = false }) {
  const configured = Boolean(siteKey && secret);
  const answers = new Map(); // answer => { expiresAt, seen }
  const checks = [];
  let next = null;
  const log = line => { if (!quiet) console.log(`stand-in captcha: ${line}`); };

  function answer(asked, response) {
    if (!configured || asked !== siteKey) return send(response, 400, { error: 'invalid sitekey' });

    const given = `P1_${randomBytes(48).toString('base64url')}`;
    answers.set(given, { expiresAt: Date.now() + ANSWER_LIFETIME_MS, seen: false });
    log('an answer was given');
    response.writeHead(200, { 'Content-Type': 'text/plain' });
    return response.end(given);
  }

  // What is wrong with a check, in hCaptcha's words, or null.
  function wrongWith(form) {
    if (!form.get('secret')) return 'missing-input-secret';
    if (!configured || !same(form.get('secret'), secret)) return 'invalid-input-secret';
    if (!form.get('response')) return 'missing-input-response';

    const given = answers.get(form.get('response'));
    if (!given) return 'invalid-input-response';
    if (given.seen) return 'already-seen-response';
    if (given.expiresAt < Date.now()) return 'expired-input-response';
    if (form.has('sitekey') && form.get('sitekey') !== siteKey) return 'sitekey-secret-mismatch';
    return null;
  }

  function verify(form, response) {
    const planned = next;
    next = null;
    const given = answers.get(form.get('response'));
    const error = wrongWith(form) || PLANNED_ERRORS[planned];
    if (given) given.seen = true;
    const outcome = planned === 'silence' ? 'silence' : error || 'success';
    checks.push({ outcome, visitor: form.has('remoteip') });
    log(`a check: ${outcome}`);
    // Whoever asked waits until they give up.
    if (planned === 'silence') return undefined;
    if (error) return send(response, 200, { success: false, 'error-codes': [error] });
    return send(response, 200, { success: true, challenge_ts: new Date().toISOString(), hostname: 'helpdesk.example.test' });
  }

  function plan(body, response) {
    if (body?.answer !== 'silence' && !Object.hasOwn(PLANNED_ERRORS, body?.answer)) {
      return send(response, 400, { error: 'answer is silence, refuse or wrong-secret' });
    }

    next = body.answer;
    return send(response, 204);
  }

  const server = createServer(async (request, response) => {
    const url = new URL(request.url, 'http://stand-in-captcha');
    const route = `${request.method} ${url.pathname}`;
    try {
      if (route === `GET ${SCRIPT_PATH}`) {
        response.writeHead(200, { 'Content-Type': 'application/javascript', 'Cache-Control': 'no-store' });
        return response.end(WIDGET);
      }
      if (url.pathname === ANSWER_PATH) response.setHeader('Access-Control-Allow-Origin', '*');
      // The browser asks first when a test sends a header of its own along.
      if (route === `OPTIONS ${ANSWER_PATH}`) {
        response.writeHead(204, { 'Access-Control-Allow-Headers': '*' });
        return response.end();
      }
      if (route === `POST ${ANSWER_PATH}`) return answer(await read(request), response);
      if (route === `POST ${VERIFY_PATH}`) return verify(new URLSearchParams(await read(request)), response);
      if (route === 'GET /__e2e/status') return send(response, 200, { configured });
      if (route === 'GET /__e2e/checks') return send(response, 200, { checks });
      if (route === 'POST /__e2e/next') return plan(JSON.parse(await read(request)), response);
      return send(response, 404, { error: 'not found' });
    } catch (error) {
      return send(response, 400, { error: 'the request could not be read' });
    }
  });

  return { server };
}

async function read(request) {
  const chunks = [];
  let size = 0;
  for await (const chunk of request) {
    size += chunk.length;
    if (size > BODY_LIMIT) throw new Error('too long');
    chunks.push(chunk);
  }
  return Buffer.concat(chunks).toString('utf8');
}

function same(given, expected) {
  const digest = value => createHash('sha256').update(String(value ?? '')).digest();
  return timingSafeEqual(digest(given), digest(expected));
}

function send(response, status, body) {
  response.writeHead(status, body === undefined ? {} : { 'Content-Type': 'application/json' });
  response.end(body === undefined ? undefined : JSON.stringify(body));
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const port = Number(process.env.PORT || 8095);
  const standIn = createStandIn({ siteKey: process.env.INCLAMO_SIGNUP_CAPTCHA_SITE_KEY, secret: process.env.INCLAMO_SIGNUP_CAPTCHA_SECRET });
  if (!process.env.INCLAMO_SIGNUP_CAPTCHA_SECRET) console.log('stand-in captcha: no secret: every check is refused');
  standIn.server.listen(port, () => console.log(`stand-in captcha: listening on ${port}`));
}
