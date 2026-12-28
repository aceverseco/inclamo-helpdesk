// Google's side of the end-to-end tests: the stand-in for Google of
// e2e/stand-in-google/server.mjs, which offers the accounts a test gives it on
// the page the helpdesk sends a browser to, and the helpdesk that signs people
// in with it. That one is a process of its own (dev/docker-compose.e2e.yaml):
// the others have no Google client and no request limits.
const googleUrl = () => process.env.E2E_GOOGLE_URL || 'http://stand-in-google:8094';

export const googleHelpdeskUrl = () => (process.env.E2E_GOOGLE_HELPDESK_URL || 'http://rails-google:3000').replace(/\/$/, '');

async function control(method, path, body) {
  const response = await fetch(`${googleUrl()}/__e2e/${path}`, {
    method,
    headers: { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!response.ok) throw new Error(`the stand-in for Google answered ${response.status} to ${path}: ${await response.text()}`);
  return response.status === 204 ? null : response.json();
}

export const google = {
  // { configured }: whether the stand-in holds the stack's client.
  status: () => control('GET', 'status'),
  // An account the page offers from now on. Options: email_verified (true
  // unless said), hd (the Workspace it belongs to), name, claims (laid over
  // the token's).
  account: (email, options = {}) => control('POST', 'accounts', { email, ...options }),
  // What the page was asked for, oldest first: [{ client_id, redirect_uri,
  // response_type, scope, prompt, refused }].
  attempts: async () => (await control('GET', 'attempts')).attempts,
};

// Whether an address the browser asked for is one of Google's own.
export const isGoogles = url => /(^|\.)(google|googleapis|gstatic|googleusercontent|googletagmanager)\.[a-z.]+$/.test(new URL(url).hostname);
