// What the operator of the stack does by hand: the commands about website
// accounts, run in the helpdesk's own image (e2e/operator/server.mjs), and a
// deletion, a suspension or a setting in Chatwoot's console. And what they read:
// the lines the helpdesk posted to their chat.
import { expect } from '@playwright/test';
import { personApi, setPassword } from './app.mjs';
import { users } from './helpdesk.mjs';
import { joinAccount } from './invitation.mjs';

const operatorUrl = () => process.env.E2E_OPERATOR_URL || 'http://operator:8094';
const helpdeskUrl = () => process.env.HELPDESK_URL || 'http://localhost:3000';

// Runs `inclamo:website_accounts:make`; an empty `name` runs it without one.
// `hosted: false` runs it as on an installation without the store app's secret.
// Answers the exit status, what was printed, and out of it the account's number
// and the link to set a password, null when there is none.
export async function makeWebsiteAccount({ email, website, language = 'uk', name = 'E2E Site Owner', hosted = true }) {
  const response = await fetch(`${operatorUrl()}/website-account`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, website, language, name, hosted }),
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
// in `language`, and an empty `host` makes it for a person without a website.
// Each run of the command takes a while: up to a minute or so.
export async function newWebsiteAccount(name, { language = 'en', host = `e2e-${run}-${once}-${name}.example` } = {}) {
  const email = `e2e-${run}-${once}-${name}@example.test`;
  const password = `Own-${once}-Passw0rd!`;
  const answer = await makeWebsiteAccount({ email, website: host, language });
  expect(answer.status, answer.stderr).toBe(0);
  expect(await setPassword(answer.link, password)).toBe(200);
  const account = (await personApi(email, password)).within(answer.accountId);
  const [inbox] = (await account.get('/inboxes')).body.payload;
  return { email, password, language, accountId: answer.accountId, website: host && `https://${host}`, account, inbox };
}

// The stack's agent (`users.agent`) joins a website account as an agent, in
// every inbox it has. Answers the agent's id, which `agentLeaves` takes.
export async function agentJoins(site) {
  const { id } = await joinAccount(site.account, { name: 'E2E Agent', email: users.agent.email });
  for (const inbox of (await site.account.get('/inboxes')).body.payload) {
    expect((await site.account.post('/inbox_members', { inbox_id: inbox.id, user_ids: [id] })).status).toBe(200);
  }
  return id;
}
export const agentLeaves = (site, id) => site.account.delete(`/agents/${id}`);

// Runs one of the operator's other commands: the exit status and what was
// printed.
async function runCommand(path, body) {
  const response = await fetch(`${operatorUrl()}/${path}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
  if (!response.ok) throw new Error(`the operator's server answered ${response.status}`);
  return response.json();
}
export const websiteAccountsStatus = () => runCommand('website-accounts-status', {});
export const retryWebsiteAccount = accountId => runCommand('website-account-retry', { account_id: accountId });
// Runs `inclamo:sign_in:status`: the last lines are what Google or hCaptcha
// refused of the installation's settings.
export const signInStatus = () => runCommand('sign-in-status', {});

// The lines of the operator's chat, oldest first.
export async function operatorsChat() {
  const response = await fetch(`${operatorUrl()}/chat`);
  if (!response.ok) throw new Error(`the operator's server answered ${response.status}`);
  return (await response.json()).lines;
}

// The console with the super administrator signed in, for what `work` does there.
async function inConsole(browser, work) {
  const context = await browser.newContext({ baseURL: helpdeskUrl(), viewport: { width: 1440, height: 900 } });
  try {
    const office = await context.newPage();
    await office.goto('/super_admin/sign_in');
    await office.locator('input[name="email_address"], input[type="email"]').first().fill(users.superAdmin.email);
    await office.locator('input[type="password"]').first().fill(users.superAdmin.password);
    await office.locator('button[type="submit"]').click();
    await expect(office).toHaveURL(/\/super_admin(?!\/sign_in)/);
    await work(office);
  } finally {
    await context.close();
  }
}

// What the console answered to a form or a deletion that was sent to `path`.
const answered = (office, path) =>
  office.waitForResponse(response => response.request().method() === 'POST' && new URL(response.url()).pathname === path);

// Deletes an account or a user in the console's list, as the operator does:
// `kind` is `accounts` or `users`, `search` finds the row in the list.
export const deleteInConsole = (browser, kind, id, search) =>
  inConsole(browser, async office => {
    await office.goto(`/super_admin/${kind}?search=${encodeURIComponent(search)}`);
    const path = `/super_admin/${kind}/${id}`;
    office.on('dialog', dialog => dialog.accept());
    const deleted = answered(office, path);
    await office.locator(`a[data-method="delete"][href$="${path}"]`).click();
    expect([302, 303]).toContain((await deleted).status());
  });

// Suspends an account, or restores it (`status` is `suspended` or `active`), on
// its page of the console. A suspension there needs a category and a reason.
export const setAccountStatusInConsole = (browser, accountId, status) =>
  inConsole(browser, async office => {
    const path = `/super_admin/accounts/${accountId}`;
    await office.goto(`${path}/edit`);
    const form = office.locator('form').filter({ has: office.locator('[data-account-suspension-form]') });
    await form.locator('select[name="account[status]"]').selectOption(status);
    if (status === 'suspended') {
      await form.locator('select[name="account[suspension_category]"]').selectOption('other');
      await form.locator('textarea[name="account[suspension_reason]"]').fill('An end-to-end test');
    }
    const saved = answered(office, path);
    await form.locator('[data-form-actions] [type="submit"]').click();
    expect([302, 303]).toContain((await saved).status());
  });

// Gives a setting of the installation another value in the console, where the
// stored one wins over the environment's.
export const setInConsole = (browser, name, value) =>
  inConsole(browser, async office => {
    await office.goto(`/super_admin/installation_configs?search=${encodeURIComponent(name)}`);
    const row = office.locator('tbody tr', { hasText: name });
    await expect(row).toHaveCount(1);
    const page = new URL(await row.locator('a[href$="/edit"]').getAttribute('href'), helpdeskUrl()).pathname;
    await office.goto(page);
    const saved = answered(office, page.replace(/\/edit$/, ''));
    await office.locator('input[name="installation_config[value]"]').fill(value);
    await office.locator('[data-form-actions] [type="submit"]').click();
    expect([302, 303]).toContain((await saved).status());
  });
