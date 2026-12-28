// What the operator of the stack does by hand: the command that makes a
// website account, run in the helpdesk's own image (e2e/operator/server.mjs),
// and a deletion in Chatwoot's console.
import { expect } from '@playwright/test';
import { personApi, setPassword } from './app.mjs';
import { users } from './helpdesk.mjs';

const operatorUrl = () => process.env.E2E_OPERATOR_URL || 'http://operator:8094';
const helpdeskUrl = () => process.env.HELPDESK_URL || 'http://localhost:3000';

// Runs `inclamo:website_accounts:make`. `hosted: false` runs it as on an
// installation without the store app's secret. Answers the exit status, what
// was printed, and out of it the account's number and the link to set a
// password, null when there is none.
export async function makeWebsiteAccount({ email, website, language = 'uk', hosted = true }) {
  const response = await fetch(`${operatorUrl()}/website-account`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, website, language, hosted }),
  });
  if (!response.ok) throw new Error(`the operator's server answered ${response.status}`);
  const { status, stdout, stderr } = await response.json();
  return {
    status,
    stdout,
    stderr,
    accountId: Number(stdout.match(/^(?:Account|Nothing was made: .* account) (\d+)\b/m)?.[1]) || null,
    link: stdout.match(/^https?:\/\/\S+$/m)?.[0] ?? null,
  };
}

const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
// Unique per worker as well: a worker started again after a failure makes people of its own.
const once = Date.now().toString(36);

// A website account of an invented person who has set a password with the link:
// { email, password } to sign in with, the account, its website and its website
// inbox as the API lists it, and that API as its administrator. Its dashboard is
// in `language`. Each run of the command takes a while: up to a minute or so.
export async function newWebsiteAccount(name, { language = 'en' } = {}) {
  const email = `e2e-${run}-${once}-${name}@example.test`;
  const host = `e2e-${run}-${once}-${name}.example`;
  const password = `Own-${once}-Passw0rd!`;
  const answer = await makeWebsiteAccount({ email, website: host, language });
  expect(answer.status, answer.stderr).toBe(0);
  expect(await setPassword(answer.link, password)).toBe(200);
  const account = (await personApi(email, password)).within(answer.accountId);
  const [inbox] = (await account.get('/inboxes')).body.payload;
  return { email, password, language, accountId: answer.accountId, website: `https://${host}`, account, inbox };
}

// The stack's agent (`users.agent`) joins a website account as an agent, in
// every inbox it has. Answers the agent's id, which `agentLeaves` takes.
export async function agentJoins(site) {
  const joined = await site.account.post('/agents', { name: 'E2E Agent', email: users.agent.email, role: 'agent' });
  expect(joined.status, JSON.stringify(joined.body)).toBe(200);
  for (const inbox of (await site.account.get('/inboxes')).body.payload) {
    expect((await site.account.post('/inbox_members', { inbox_id: inbox.id, user_ids: [joined.body.id] })).status).toBe(200);
  }
  return joined.body.id;
}
export const agentLeaves = (site, id) => site.account.delete(`/agents/${id}`);

// Deletes an account or a user in the console's list, as the operator does:
// `kind` is `accounts` or `users`, `search` finds the row in the list.
export async function deleteInConsole(browser, kind, id, search) {
  const context = await browser.newContext({ baseURL: helpdeskUrl(), viewport: { width: 1440, height: 900 } });
  try {
    const office = await context.newPage();
    await office.goto('/super_admin/sign_in');
    await office.locator('input[name="email_address"], input[type="email"]').first().fill(users.superAdmin.email);
    await office.locator('input[type="password"]').first().fill(users.superAdmin.password);
    await office.locator('button[type="submit"]').click();
    await expect(office).toHaveURL(/\/super_admin(?!\/sign_in)/);
    await office.goto(`/super_admin/${kind}?search=${encodeURIComponent(search)}`);
    const path = `/super_admin/${kind}/${id}`;
    office.on('dialog', dialog => dialog.accept());
    const deleted = office.waitForResponse(response => response.request().method() === 'POST' && new URL(response.url()).pathname === path);
    await office.locator(`a[data-method="delete"][href$="${path}"]`).click();
    expect([302, 303]).toContain((await deleted).status());
  } finally {
    await context.close();
  }
}
