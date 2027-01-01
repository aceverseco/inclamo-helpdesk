// The store app's side of the end-to-end tests: the stand-in app of
// e2e/stand-in-app/server.mjs, which signs the provisioning calls of
// docs/app-provisioning.md, the storefront chat's calls of
// docs/app-storefront-chat.md, the agent's calls of
// docs/app-agent-connection.md and the erasure calls of
// docs/app-store-erasure.md and serves the storefront page with the chat,
// answers the helpdesk's key requests of docs/app-store-access.md and is told
// of website accounts by docs/app-website-account.md; and a person of a
// provisioned account, who has no place among the users e2e/setup.rb prepares.
const appUrl = () => process.env.E2E_APP_URL || 'http://stand-in-app:8091';
const helpdeskUrl = () => process.env.HELPDESK_URL || 'http://localhost:3000';

async function control(name, body) {
  const response = await fetch(`${appUrl()}/__e2e/${name}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
  if (!response.ok) throw new Error(`the stand-in app answered ${response.status} to ${name}`);
  const answer = await response.json();
  if (answer.status === 503 && answer.body?.error === 'stand_in_has_no_secret') throw new Error('the stand-in app was started without the provisioning secret');
  return answer;
}

// Each answers { status, body, retry_after, provisioning, request_id } as the
// helpdesk gave it; `provisioning` is the X-Inclamo-Provisioning header, null
// when the answer has none. Switches: wrong_signature, stale, request_id,
// helpdesk_url. `provision` also takes `store_access_url`.
export const storeApp = {
  provision: (domain, options = {}) => control('provision', { domain, ...options }),
  status: (domain, switches = {}) => control('status', { domain, ...switches }),
  removal: (domain, switches = {}) => control('removal', { domain, ...switches }),
  // The store has its storefront inbox; options: storefront_url, body, switches.
  storefrontChat: (domain, options = {}) => control('storefront-chat', { domain, ...options }),
  storefrontChatStatus: (domain, switches = {}) => control('storefront-chat-status', { domain, ...switches }),
  // The store's AI agent (docs/app-agent-connection.md). Options of `agent`:
  // service_url, token (without one the app takes a new pairing token from
  // the stand-in agent), refuse (passed to the stand-in agent with the
  // token), extra (laid over the body), body, switches.
  agent: (domain, options = {}) => control('agent', { domain, ...options }),
  agentStatus: (domain, switches = {}) => control('agent-status', { domain, ...switches }),
  agentDisconnect: (domain, switches = {}) => control('agent-disconnect', { domain, ...switches }),
  // A staff member comes in without a password (docs/app-admin-entry.md);
  // options: staff (laid over { email, email_verified: true }), body, switches
  // (and timestamp, which with request_id sends an earlier request unchanged).
  entry: (domain, options = {}) => control('entry', { domain, ...options }),
  // Shopify's compliance requests (docs/app-store-erasure.md). `erasure`
  // takes body and switches; the two calls about one shopper take shopper
  // ({ email, phone }), order_ids, body and switches.
  erasure: (domain, options = {}) => control('erasure', { domain, ...options }),
  shopperErasure: (domain, options = {}) => control('shopper-erasure', { domain, ...options }),
  dataRequest: (domain, options = {}) => control('data-request', { domain, ...options }),
  shopperRequests: (domain, switches = {}) => control('shopper-requests', { domain, ...switches }),
};

// How the stand-in app answers the helpdesk's key requests for a store from
// now on (docs/app-store-access.md; the settings are those of
// e2e/stand-in-app/server.mjs: answer, access_token, scopes, expires_in,
// shop_domain, account_id, retry_after), and what it was asked.
export const storeKeys = {
  set: async (domain, setting) => {
    const response = await fetch(`${appUrl()}/__e2e/store-key`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ domain, ...setting }) });
    if (response.status !== 204) throw new Error(`the stand-in app refused a key setting: HTTP ${response.status}`);
  },
  // [{ at, domain, path, account_id, scopes, signed, status }]
  requests: async domain => {
    const { requests } = await (await fetch(`${appUrl()}/__e2e/store-keys`)).json();
    return domain ? requests.filter(entry => entry.domain === domain) : requests;
  },
  clear: () => fetch(`${appUrl()}/__e2e/store-keys`, { method: 'DELETE' }),
};

// How the stand-in app answers from now on when the helpdesk tells it of
// website accounts (docs/app-website-account.md; the settings are those of
// e2e/stand-in-app/server.mjs: answer, retry_after, user_limit, site_url,
// articles, move_site, agent, allowance), what it was told, and the accounts it holds. `accounts`
// is a list of ids, or '*' for every account without a setting of its own.
export const websiteAccounts = {
  set: async (accounts, setting = {}) => {
    const response = await fetch(`${appUrl()}/__e2e/website-account`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ accounts, ...setting }) });
    if (response.status !== 204) throw new Error(`the stand-in app refused a setting of website accounts: HTTP ${response.status}`);
  },
  // [{ at, account_id, path, request_id, timestamp, fields, state, created_at, site_url, language, move_site, articles,
  //    signed, status, outcome }]
  told: async accountId => {
    const { requests } = await (await fetch(`${appUrl()}/__e2e/website-accounts`)).json();
    return requests.filter(entry => entry.account_id === accountId);
  },
  // { [account id]: 'active' | 'suspended' | 'erased' }
  held: async () => (await (await fetch(`${appUrl()}/__e2e/website-accounts`)).json()).held,
  // What the app read of the account's site, for the last wish it was told of:
  // { pages, left_out } or { reason, leads_to }, and the switches.
  sitePages: (accountId, options = {}) => control('site-pages', { account_id: accountId, ...options }),
  // The account's AI agent, with the options of `storeApp.agent`.
  agent: (accountId, options = {}) => control('agent', { account_id: accountId, ...options }),
  agentStatus: (accountId, switches = {}) => control('agent-status', { account_id: accountId, ...switches }),
  agentDisconnect: (accountId, switches = {}) => control('agent-disconnect', { account_id: accountId, ...switches }),
};

// The store's storefront page of the stand-in app: it loads the widget with
// the two values the helpdesk last answered for the store.
export const storefrontUrl = domain => `${appUrl()}/storefront/${domain}`;

// The helpdesk that was given no provisioning secret (dev/docker-compose.e2e.yaml).
export const unprovisionedUrl = () => process.env.E2E_UNPROVISIONED_URL || 'http://rails-unprovisioned:3000';

const json = async response => {
  const text = await response.text();
  try {
    return text ? JSON.parse(text) : null;
  } catch (error) {
    return text;
  }
};

// Signing in on the login page's own call; `headers` is the session when it worked.
export async function signInWith(email, password) {
  const response = await fetch(`${helpdeskUrl()}/auth/sign_in`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email, password }) });
  const headers = Object.fromEntries(['access-token', 'client', 'uid', 'expiry', 'token-type'].map(name => [name, response.headers.get(name)]));
  return { status: response.status, headers: response.ok ? headers : null };
}

// Setting a password with the link of an answer, as the password page does.
export async function setPassword(link, password) {
  const token = new URL(link).searchParams.get('reset_password_token');
  const response = await fetch(`${helpdeskUrl()}/auth/password`, {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ reset_password_token: token, password, password_confirmation: password }),
  });
  return response.status;
}

// An email a stranger registered and never confirmed, and what the stranger
// has of it (e2e/setup.rb makes these users under the same names): the
// password, the headers of a session and of the API key, and the token of the
// confirmation letter. `google` and `signup` are the ones at gmail.com.
export const registered = name => {
  const password = process.env.STAND_REGISTERED_PASSWORD;
  const email = `e2e-registered-${name}@${['google', 'signup'].includes(name) ? 'gmail.com' : 'example.test'}`;
  return {
    email,
    password,
    session: { 'access-token': password, 'token-type': 'Bearer', client: 'e2e-registered', uid: email },
    key: { api_access_token: `${name}-${password}` },
    letter: `letter-${name}`,
  };
};

// Opening the link of a confirmation letter, as its page does.
export async function openLetter(token) {
  const response = await fetch(`${helpdeskUrl()}/auth/confirmation`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ confirmation_token: token }),
  });
  return response.status;
}

// The helpdesk's API as a signed-in person: paths are whole ("/api/v1/...").
export async function personApi(email, password) {
  const session = await signInWith(email, password);
  if (!session.headers) throw new Error(`could not sign in as ${email}: HTTP ${session.status}`);
  return sessionApi(session.headers);
}

// The same for a person whose session a test has already, by its headers.
export function sessionApi(headers) {
  const call = async (method, path, data) => {
    const response = await fetch(`${helpdeskUrl()}${path}`, {
      method,
      headers: { ...headers, 'Content-Type': 'application/json' },
      body: data === undefined ? undefined : JSON.stringify(data),
    });
    return { status: response.status, body: await json(response) };
  };
  const api = {
    get: path => call('GET', path),
    post: (path, data) => call('POST', path, data),
    patch: (path, data) => call('PATCH', path, data),
    delete: path => call('DELETE', path),
    // The same person with paths inside one account ("/inboxes"), which is
    // what the helpers of e2e/lib/website.mjs take.
    within: accountId => {
      const base = `/api/v1/accounts/${accountId}`;
      return {
        accountId,
        get: path => call('GET', `${base}${path}`),
        post: (path, data) => call('POST', `${base}${path}`, data),
        patch: (path, data) => call('PATCH', `${base}${path}`, data),
        delete: path => call('DELETE', `${base}${path}`),
      };
    },
    profile: async () => (await api.get('/api/v1/profile')).body,
    // The person's accounts as their profile lists them: [{ id, name, role, ... }].
    accounts: async () => (await api.profile()).accounts || [],
    // Whether the account opens for them: the status of its conversation list.
    opens: async accountId => (await api.get(`/api/v1/accounts/${accountId}/conversations?status=all&assignee_type=all`)).status,
    conversationCount: async accountId =>
      (await api.get(`/api/v1/accounts/${accountId}/conversations?status=all&assignee_type=all`)).body?.data?.meta?.all_count,
    members: async accountId => ((await api.get(`/api/v1/accounts/${accountId}/agents`)).body || []).map(member => ({ email: member.email, role: member.role })),
    // `count` conversations of invented shoppers in an API inbox of the account.
    async fill(accountId, count, tag) {
      const base = `/api/v1/accounts/${accountId}`;
      const inbox = (await api.post(`${base}/inboxes`, { name: 'Store chat', channel: { type: 'api', webhook_url: '' } })).body;
      for (let index = 1; index <= count; index += 1) {
        const made = (await api.post(`${base}/contacts`, { inbox_id: inbox.id, name: `Shopper ${index}`, email: `shopper-${tag}-${index}@example.test` })).body.payload;
        const created = await api.post(`${base}/conversations`, {
          source_id: made.contact_inbox.source_id,
          inbox_id: inbox.id,
          contact_id: made.contact.id,
          message: { content: `Question ${index} of ${tag}`, message_type: 'incoming' },
        });
        if (created.status !== 200) throw new Error(`conversation ${index} was not created: HTTP ${created.status}`);
      }
      return inbox;
    },
  };
  return api;
}
