// Google's side of the end-to-end tests: the stand-in for Google of
// e2e/stand-in-google/server.mjs, which offers the accounts a test gives it on
// the page the helpdesk sends a browser to, and the helpdesk that signs people
// in with it. That one is a process of its own (dev/docker-compose.e2e.yaml):
// the others have no Google client and no request limits, except the one where
// people can make an account too (signUp.mjs).
import { expect } from '@playwright/test';
import { totp } from './authenticator.mjs';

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
  // The next code alone is refused with this error, such as 'invalid_client'.
  refuseNext: error => control('POST', 'next', { error }),
  // What the page was asked for, oldest first: [{ client_id, redirect_uri,
  // response_type, scope, prompt, refused }].
  attempts: async () => (await control('GET', 'attempts')).attempts,
};

// Whether an address the browser asked for is one of Google's own.
export const isGoogles = url => /(^|\.)(google|googleapis|gstatic|googleusercontent|googletagmanager)\.[a-z.]+$/.test(new URL(url).hostname);

// From the login page of a helpdesk to Google's.
export async function pressTheButton(page, helpdesk = googleHelpdeskUrl()) {
  await page.goto(`${helpdesk}/app/login`);
  await page.getByRole('link', { name: 'Sign in with Google' }).click();
  await expect(page.getByRole('heading', { name: 'Choose an account' })).toBeVisible();
}

// The whole way: Google knows the account and the person chooses it.
export async function comeWithGoogle(page, email, account = {}, helpdesk = googleHelpdeskUrl()) {
  await google.account(email, account);
  await pressTheButton(page, helpdesk);
  await page.getByRole('link', { name: email, exact: true }).click();
}

// The dashboard's session in the browser, as its script reads it; null when none.
export async function sessionOf(page, helpdesk = googleHelpdeskUrl()) {
  const cookie = (await page.context().cookies(helpdesk)).find(entry => entry.name === 'cw_d_session_info');
  if (!cookie) return null;
  const all = JSON.parse(decodeURIComponent(cookie.value));
  return Object.fromEntries(['access-token', 'token-type', 'client', 'expiry', 'uid'].map(name => [name, all[name]]));
}

export async function profileOf(session, helpdesk = googleHelpdeskUrl()) {
  const response = await fetch(`${helpdesk}/api/v1/profile`, { headers: session });
  return response.ok ? response.json() : null;
}

// The dashboard of the account, and the person's profile as their session reads it.
export async function signedIn(page, accountId, helpdesk = googleHelpdeskUrl()) {
  await expect(page).toHaveURL(new RegExp(`/app/accounts/${accountId}(/|$)`), { timeout: 45_000 });
  const session = await sessionOf(page, helpdesk);
  expect(session).not.toBeNull();
  const profile = await profileOf(session, helpdesk);
  expect(profile).not.toBeNull();
  return profile;
}

// The login page of a helpdesk with its message, when it has one, and nobody
// signed in. `carries` is what its address has besides: the language, and the
// page that opens after the sign-in.
export async function turnedAway(page, message, helpdesk = googleHelpdeskUrl(), carries = {}) {
  if (message) await expect(page.getByText(message).first()).toBeVisible({ timeout: 45_000 });
  await expect(page.locator('input[name="password"]')).toBeVisible({ timeout: 45_000 });
  await expect.poll(() => {
    const { origin, pathname, searchParams } = new URL(page.url());
    return [origin + pathname, Object.fromEntries(searchParams)];
  }).toEqual([`${helpdesk}/app/login`, carries]);
  expect(await sessionOf(page, helpdesk)).toBeNull();
}

export const roles = profile => profile.accounts.map(account => [account.id, account.role]);

// What a person without a password does when an account of theirs requires a
// second factor: from the page to set a password that they were sent to, over
// the login page, to the account. `between` is asked after each step.
export async function setPasswordAndFactor(page, email, password, between = async () => {}) {
  await expect(page).toHaveURL(/\/app\/auth\/password\/edit\?reset_password_token=/, { timeout: 45_000 });
  await between();
  await page.locator('input[name="password"]').fill(password);
  await page.locator('input[name="confirm_password"]').fill(password);
  await page.getByTestId('submit_button').click();
  await expect(page.locator('input[name="email_address"]')).toBeVisible({ timeout: 45_000 });
  await between();

  // Then the second factor, which the login page sets up.
  await page.locator('input[name="email_address"]').fill(email);
  await page.locator('input[name="password"]').fill(password);
  const answered = page.waitForResponse(response => new URL(response.url()).pathname === '/auth/sign_in');
  await page.getByTestId('submit_button').click();
  const { secret } = await (await answered).json();
  await expect(page.getByRole('heading', { name: 'Set up two-factor authentication' })).toBeVisible();
  await between();
  await page.locator('input[maxlength="6"]').fill(totp(secret));
  await page.getByRole('button', { name: 'Verify & Continue' }).click();
  await page.locator('input[type="checkbox"]').check();
  await page.getByRole('button', { name: 'Complete Setup' }).click();
}
