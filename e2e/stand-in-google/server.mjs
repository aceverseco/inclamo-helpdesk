// A stand-in for Google's sign-in, for the end-to-end tests of coming in with
// Google (docs/behavior/google-sign-in). It plays Google's side of the
// authorization code flow, as Google's OpenID Connect pages describe it, so
// that nobody needs a Google account and no test reaches Google:
//
//   - the page to choose an account: GET /o/oauth2/v2/auth refuses a client or
//     a redirect address it does not know, as Google does before it asks the
//     person anything, and otherwise lists the accounts a test gave it, with a
//     link each, and a link to decline. The link sends the browser back to the
//     helpdesk with a code, or with error=access_denied, and with the state;
//   - the token address: POST /token checks the client's id and secret, the
//     redirect address and the code, which holds for ten minutes and is taken
//     once, and answers with an identity token (RS256, with a key made at the
//     start) whose claims are those of the account chosen.
//
// A test drives it through a control API under /__e2e (JSON in, JSON out):
//
//   GET  /__e2e/status     { configured }: whether it holds the client's id and secret
//   POST /__e2e/accounts   { email, email_verified?, hd?, name?, claims? }: an account the
//                          page offers from now on. Without `email_verified` the email is
//                          verified; `hd` is the Workspace the account belongs to; `claims`
//                          is laid over the token's claims, for an answer nobody should
//                          take. The same email again replaces the account
//   POST /__e2e/next       { error }: the next code alone is refused with this error, such
//                          as `invalid_client`, whoever asks
//   GET  /__e2e/attempts   the visits to the page, oldest first: { client_id, redirect_uri,
//                          response_type, scope, prompt, refused }, never a state or a nonce
//
// It never logs or answers the client's secret. No dependencies: node >= 20.
import { createServer } from 'node:http';
import { createHash, createSign, generateKeyPairSync, randomBytes, timingSafeEqual } from 'node:crypto';
import { fileURLToPath } from 'node:url';

export const AUTHORIZE_PATH = '/o/oauth2/v2/auth';
export const TOKEN_PATH = '/token';
const CHOOSE_PATH = '/choose';

const ISSUER = 'https://accounts.google.com';
const CODE_LIFETIME_MS = 10 * 60_000;
const TOKEN_LIFETIME_S = 3600;
const BODY_LIMIT = 64 * 1024;

export function createStandIn({ clientId, clientSecret, redirectUris = [], quiet = false }) {
  const configured = Boolean(clientId && clientSecret);
  const { publicKey, privateKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
  const keyId = randomBytes(20).toString('hex');
  const accounts = new Map(); // email => the account
  const visits = new Map(); // id => the request the page was opened with
  const codes = new Map(); // code => { account, redirectUri, nonce, expiresAt }
  const attempts = [];
  let next = null;
  const log = line => { if (!quiet) console.log(`stand-in google: ${line}`); };

  // Google's page. What it refuses it says on the page itself: the browser is
  // not sent to an address the client did not name.
  function authorize(query, response) {
    const asked = Object.fromEntries(['client_id', 'redirect_uri', 'response_type', 'scope', 'prompt'].map(name => [name, query.get(name)]));
    let refused = null;
    if (!configured || asked.client_id !== clientId) refused = 'invalid_client';
    else if (!redirectUris.includes(asked.redirect_uri)) refused = 'redirect_uri_mismatch';
    else if (asked.response_type !== 'code') refused = 'unsupported_response_type';
    else if (!(asked.scope || '').split(' ').includes('openid')) refused = 'invalid_scope';
    attempts.push({ ...asked, refused });
    log(`the page was opened${refused ? `: ${refused}` : ''}`);
    if (refused) return html(response, 400, `<h1>Access blocked</h1><p>Error 400: ${refused}</p>`);

    const id = randomBytes(16).toString('hex');
    visits.set(id, { redirectUri: asked.redirect_uri, state: query.get('state'), nonce: query.get('nonce') });
    const link = (choice, text) => `<a href="${CHOOSE_PATH}?${escape(new URLSearchParams({ visit: id, ...choice }).toString())}">${escape(text)}</a>`;
    const choices = [...accounts.keys()].map(email => `<li>${link({ account: email }, email)}</li>`).join('');
    return html(response, 200, `<h1>Choose an account</h1><ul>${choices}</ul><p>${link({}, 'Cancel')}</p>`);
  }

  // A link of the page was followed: back to the helpdesk.
  function choose(query, response) {
    const visit = visits.get(query.get('visit'));
    const account = accounts.get(query.get('account'));
    if (!visit || (query.has('account') && !account)) return html(response, 400, '<h1>Something went wrong</h1>');

    const answer = { state: visit.state ?? '' };
    if (account) {
      answer.code = `4/${randomBytes(32).toString('base64url')}`;
      answer.scope = 'email profile openid';
      if (account.hd) answer.hd = account.hd;
      codes.set(answer.code, { account, redirectUri: visit.redirectUri, nonce: visit.nonce, expiresAt: Date.now() + CODE_LIFETIME_MS });
    } else {
      answer.error = 'access_denied';
    }
    log(account ? 'an account was chosen' : 'the person declined');
    response.writeHead(302, { Location: `${visit.redirectUri}?${new URLSearchParams(answer)}` });
    return response.end();
  }

  function token(form, response) {
    const planned = next;
    next = null;
    if (planned) return refuse(response, planned === 'invalid_client' ? 401 : 400, planned);
    if (!configured || form.get('client_id') !== clientId || !same(form.get('client_secret'), clientSecret)) return refuse(response, 401, 'invalid_client');
    if (form.get('grant_type') !== 'authorization_code') return refuse(response, 400, 'unsupported_grant_type');

    const code = codes.get(form.get('code'));
    codes.delete(form.get('code'));
    if (!code || code.expiresAt < Date.now()) return refuse(response, 400, 'invalid_grant');
    if (form.get('redirect_uri') !== code.redirectUri) return refuse(response, 400, 'redirect_uri_mismatch');

    log('a code was exchanged');
    return send(response, 200, {
      access_token: `ya29.${randomBytes(32).toString('base64url')}`,
      expires_in: TOKEN_LIFETIME_S - 1,
      scope: 'openid https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/userinfo.profile',
      token_type: 'Bearer',
      id_token: identityToken(code),
    });
  }

  function refuse(response, status, error) {
    log(`a code was refused: ${error}`);
    send(response, status, { error, error_description: 'Refused by the stand-in.' });
  }

  function identityToken({ account, nonce }) {
    const now = Math.floor(Date.now() / 1000);
    const claims = {
      iss: ISSUER,
      azp: clientId,
      aud: clientId,
      sub: account.sub,
      ...(account.hd ? { hd: account.hd } : {}),
      email: account.email,
      email_verified: account.emailVerified,
      ...(nonce ? { nonce } : {}),
      name: account.name,
      iat: now,
      exp: now + TOKEN_LIFETIME_S,
      ...account.claims,
    };
    const signed = [{ alg: 'RS256', kid: keyId, typ: 'JWT' }, claims].map(part => Buffer.from(JSON.stringify(part)).toString('base64url')).join('.');
    return `${signed}.${createSign('RSA-SHA256').update(signed).sign(privateKey).toString('base64url')}`;
  }

  function plan(body, response) {
    if (typeof body?.error !== 'string' || !body.error) return send(response, 400, { error: 'error is missing' });

    next = body.error;
    return send(response, 204);
  }

  function addAccount(body, response) {
    if (typeof body?.email !== 'string' || !body.email.includes('@')) return send(response, 400, { error: 'email is missing' });

    accounts.set(body.email, {
      email: body.email,
      emailVerified: body.email_verified ?? true,
      hd: body.hd,
      name: body.name ?? 'Somebody',
      // Google's number for the account: the same each time.
      sub: BigInt(`0x${createHash('sha256').update(body.email).digest('hex').slice(0, 16)}`).toString().padStart(21, '1'),
      claims: body.claims ?? {},
    });
    return send(response, 204);
  }

  const server = createServer(async (request, response) => {
    const url = new URL(request.url, 'http://stand-in-google');
    const route = `${request.method} ${url.pathname}`;
    try {
      if (route === `GET ${AUTHORIZE_PATH}`) return authorize(url.searchParams, response);
      if (route === `GET ${CHOOSE_PATH}`) return choose(url.searchParams, response);
      if (route === `POST ${TOKEN_PATH}`) return token(new URLSearchParams(await read(request)), response);
      if (route === 'GET /__e2e/status') return send(response, 200, { configured });
      if (route === 'GET /__e2e/attempts') return send(response, 200, { attempts });
      if (route === 'POST /__e2e/next') return plan(JSON.parse(await read(request)), response);
      if (route === 'POST /__e2e/accounts') return addAccount(JSON.parse(await read(request)), response);
      return send(response, 404, { error: 'not found' });
    } catch (error) {
      return send(response, 400, { error: 'the request could not be read' });
    }
  });

  return { server, publicKey };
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

const escape = text => text.replace(/[&<>"']/g, character => `&#${character.charCodeAt(0)};`);

function html(response, status, body) {
  response.writeHead(status, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
  response.end(`<!doctype html><html lang="en"><head><title>Stand-in for Google</title></head><body>${body}</body></html>`);
}

function send(response, status, body) {
  response.writeHead(status, body === undefined ? {} : { 'Content-Type': 'application/json' });
  response.end(body === undefined ? undefined : JSON.stringify(body));
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const port = Number(process.env.PORT || 8094);
  const standIn = createStandIn({
    clientId: process.env.INCLAMO_GOOGLE_CLIENT_ID,
    clientSecret: process.env.INCLAMO_GOOGLE_CLIENT_SECRET,
    redirectUris: (process.env.REDIRECT_URIS || 'http://rails-google:3000/inclamo/google/callback').split(','),
  });
  if (!process.env.INCLAMO_GOOGLE_CLIENT_SECRET) console.log('stand-in google: no client secret: every attempt is refused');
  standIn.server.listen(port, () => console.log(`stand-in google: listening on ${port}`));
}
