// Scenarios of behavior contract `google-sign-in`, grouped by requirement.
// Each test is named after its scenario; scripts/check-e2e-coverage.mjs
// relies on that.
//
// Google is the stand-in of e2e/stand-in-google: its page offers the accounts
// a test gives it, and the browser is sent there and back as Google would. The
// helpdesk is the stack's process with a Google client and with request limits
// on (dev/docker-compose.e2e.yaml); the people are made, and their passwords
// tried, through the one every other file uses, on the same database. The
// stores and people are of this run; one email a stranger registered and never
// confirmed (e2e/setup.rb). The gmail.com addresses can be nobody's: Google
// gives out none with a hyphen.
//
// All attempts here come from one network address, which may start 30 in five
// minutes: a test starts one or two, and "Too many attempts" names addresses
// of its own.
//
// Two scenarios are not here, each named with its reason in the checker: the
// status command of a half-set client, and the operator's look in the log.
import { test, expect } from '@playwright/test';
import { storeApp, unprovisionedUrl, setPassword, personApi, signInWith, registered } from '../lib/app.mjs';
import { totp, nextStep } from '../lib/authenticator.mjs';
import { google, googleHelpdeskUrl, isGoogles } from '../lib/google.mjs';

const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
const person = (name, at = 'gmail.com') => ({ email: `e2e-${run}-google-${name}@${at}`, name: `Google ${name[0].toUpperCase()}${name.slice(1)}` });
const password = name => `Own-${name}-Passw0rd!`;
const helpdesk = googleHelpdeskUrl();
const START = '/inclamo/sign-in/google';
const CALLBACK = '/inclamo/google/callback';
const SAYS = {
  noAccount: 'There is no account with this e-mail.',
  otherMailbox: 'Google does not run the mailbox of this address. Please sign in with your password.',
  tryAgain: 'That did not work. Please try again.',
};

// The stores of the run, made once.
const made = {};

// A store with its account, and its merchant, who set a password.
async function storeOf(name, merchant = person(name)) {
  if (made[name]) return made[name];
  const answer = await storeApp.provision(`e2e-${run}-google-${name}.myshopify.com`, { shop: { name: `Google ${name} ${run}` }, admin: merchant });
  expect(answer.status).toBe(201);
  expect(await setPassword(answer.body.password_setup_url, password(name))).toBe(200);
  made[name] = { accountId: answer.body.account_id, merchant, api: await personApi(merchant.email, password(name)) };
  return made[name];
}

async function invite(store, { email, name }) {
  const invited = await store.api.post(`/api/v1/accounts/${store.accountId}/agents`, { name, email, role: 'agent' });
  expect(invited.status).toBe(200);
  return invited.body;
}

// From the login page to Google's.
async function pressTheButton(page) {
  await page.goto(`${helpdesk}/app/login`);
  await page.getByRole('link', { name: 'Sign in with Google' }).click();
  await expect(page.getByRole('heading', { name: 'Choose an account' })).toBeVisible();
}

// The whole way: Google knows the account and the person chooses it.
async function comeWithGoogle(page, email, account = {}) {
  await google.account(email, account);
  await pressTheButton(page);
  await page.getByRole('link', { name: email, exact: true }).click();
}

// The way as far as the address Google sends the browser back to, not opened.
async function answerOfGoogle(page, email) {
  await google.account(email);
  await pressTheButton(page);
  const choice = await page.getByRole('link', { name: email, exact: true }).getAttribute('href');
  const answer = await fetch(new URL(choice, page.url()), { redirect: 'manual' });
  expect(answer.status).toBe(302);
  const address = answer.headers.get('location');
  expect(address.startsWith(`${helpdesk}${CALLBACK}?`)).toBe(true);
  return address;
}

// The dashboard's session in the browser, as its script reads it; null when none.
async function sessionOf(page) {
  const cookie = (await page.context().cookies(helpdesk)).find(entry => entry.name === 'cw_d_session_info');
  if (!cookie) return null;
  const all = JSON.parse(decodeURIComponent(cookie.value));
  return Object.fromEntries(['access-token', 'token-type', 'client', 'expiry', 'uid'].map(name => [name, all[name]]));
}

async function profileOf(session) {
  const response = await fetch(`${helpdesk}/api/v1/profile`, { headers: session });
  return response.ok ? response.json() : null;
}

// The dashboard of the account, and the person's profile as their session reads it.
async function signedIn(page, accountId) {
  await expect(page).toHaveURL(new RegExp(`/app/accounts/${accountId}(/|$)`), { timeout: 45_000 });
  const session = await sessionOf(page);
  expect(session).not.toBeNull();
  const profile = await profileOf(session);
  expect(profile).not.toBeNull();
  return profile;
}

// The login page with its message, when it has one, and nobody signed in.
async function turnedAway(page, message) {
  if (message) await expect(page.getByText(message).first()).toBeVisible({ timeout: 45_000 });
  await expect(page.locator('input[name="password"]')).toBeVisible({ timeout: 45_000 });
  await expect(page).toHaveURL(`${helpdesk}/app/login`);
  expect(await sessionOf(page)).toBeNull();
}

const roles = profile => profile.accounts.map(account => [account.id, account.role]);

test.describe.configure({ mode: 'serial' });

test.beforeAll(async () => {
  expect((await google.status()).configured, 'the stand-in for Google holds the client of the stack').toBe(true);
});

test.describe('The login page offers Google and creates nothing', () => {
  test('A merchant from Shopify comes back', async ({ page }) => {
    const store = await storeOf('merchant');

    await comeWithGoogle(page, store.merchant.email, { name: 'Another Name' });

    const profile = await signedIn(page, store.accountId);
    expect(profile).toMatchObject({ email: store.merchant.email, name: store.merchant.name });
    expect(roles(profile)).toEqual([[store.accountId, 'administrator']]);
    expect((await signInWith(store.merchant.email, password('merchant'))).status).toBe(200);
    // Google was asked who the person is and for nothing else, and Chatwoot's
    // own setting, which offers to connect a Google mailbox, stays empty.
    expect((await google.attempts()).at(-1)).toMatchObject({ redirect_uri: `${helpdesk}${CALLBACK}`, response_type: 'code', scope: 'openid email profile', refused: null });
    expect(await page.evaluate(() => window.chatwootConfig.googleOAuthClientId)).toBe('');
  });

  test('An unknown e-mail on the login page', async ({ page }) => {
    const store = await storeOf('merchant');
    const stranger = person('stranger');

    await comeWithGoogle(page, stranger.email, { name: 'Named by Google' });
    await turnedAway(page, SAYS.noAccount);

    // Nothing came of it: an invitation makes the user, unconfirmed and with
    // the name it gives, and the account it is for is their only one.
    expect(await invite(store, stranger)).toMatchObject({ confirmed: false, name: stranger.name });
    await comeWithGoogle(page, stranger.email);
    expect(roles(await signedIn(page, store.accountId))).toEqual([[store.accountId, 'agent']]);
  });
});

test.describe('Sign-in with Google is closed unless the operator sets it up', () => {
  test('Nothing is set', async ({ browser }) => {
    // A hosted installation without a Google client, and a self-hosted one.
    for (const installation of [process.env.HELPDESK_URL || 'http://localhost:3000', unprovisionedUrl()]) {
      const context = await browser.newContext();
      try {
        const page = await context.newPage();
        const asked = [];
        page.on('request', request => asked.push(request.url()));
        await page.goto(`${installation}/app/login`);
        await expect(page.locator('input[name="password"]')).toBeVisible({ timeout: 45_000 });
        await page.waitForLoadState('networkidle');

        await expect(page.getByTestId('inclamo-google-sign-in')).toHaveCount(0);
        expect(asked.filter(isGoogles)).toEqual([]);
        for (const path of [START, CALLBACK]) {
          expect((await fetch(`${installation}${path}`, { redirect: 'manual' })).status, `${installation}${path}`).toBe(404);
        }
      } finally {
        await context.close();
      }
    }
  });
});

test.describe('Google proves the e-mail and gives nothing else', () => {
  test('The e-mail is not verified', async ({ page }) => {
    const store = await storeOf('merchant');

    await comeWithGoogle(page, store.merchant.email, { email_verified: false });

    await turnedAway(page, SAYS.tryAgain);
  });

  test('The answer is opened in another browser', async ({ page, browser }) => {
    const store = await storeOf('merchant');
    const address = await answerOfGoogle(page, store.merchant.email);

    const another = await browser.newContext();
    try {
      const theirs = await another.newPage();
      await theirs.goto(address);
      await turnedAway(theirs, SAYS.tryAgain);
    } finally {
      await another.close();
    }
  });

  test('The answer is opened twice', async ({ page, browser }) => {
    const store = await storeOf('merchant');
    const address = await answerOfGoogle(page, store.merchant.email);
    // What makes it the browser that started the attempt, which the first
    // opening takes away.
    const mark = await page.context().cookies(address);
    expect(mark.map(cookie => cookie.name)).toContain('inclamo_google_attempt');
    await page.goto(address);
    await signedIn(page, store.accountId);

    const again = await browser.newContext();
    try {
      await again.addCookies(mark);
      const second = await again.newPage();
      await second.goto(address);
      await turnedAway(second, SAYS.tryAgain);
    } finally {
      await again.close();
    }
  });

  test('The person cancels at Google', async ({ page }) => {
    await pressTheButton(page);
    await page.getByRole('link', { name: 'Cancel' }).click();

    await turnedAway(page);
    // They know why they are back.
    for (const message of Object.values(SAYS)) await expect(page.getByText(message)).toHaveCount(0);
  });
});

test.describe("Google's word is taken only for mailboxes Google runs", () => {
  test("A Google account over somebody else's mailbox", async ({ page }) => {
    const store = await storeOf('elsewhere', person('elsewhere', 'example.test'));

    // The same words for an address of a user and for one no user has.
    for (const email of [store.merchant.email, person('nobody', 'example.test').email]) {
      await comeWithGoogle(page, email);
      await turnedAway(page, SAYS.otherMailbox);
    }

    expect((await signInWith(store.merchant.email, password('elsewhere'))).status).toBe(200);
  });

  test('A Workspace address', async ({ page }) => {
    const store = await storeOf('elsewhere', person('elsewhere', 'example.test'));

    await comeWithGoogle(page, store.merchant.email, { hd: 'example.test' });

    expect((await signedIn(page, store.accountId)).email).toBe(store.merchant.email);
  });
});

test.describe('An unconfirmed user is made safe before they come in', () => {
  test('An invited colleague without the letter', async ({ page }) => {
    const store = await storeOf('merchant');
    const colleague = person('colleague');
    expect((await invite(store, colleague)).confirmed).toBe(false);

    await comeWithGoogle(page, colleague.email);

    const profile = await signedIn(page, store.accountId);
    expect(profile).toMatchObject({ email: colleague.email, confirmed: true });
    expect(roles(profile)).toEqual([[store.accountId, 'agent']]);
  });

  test('A password set by a stranger', async ({ page }) => {
    const store = await storeOf('merchant');
    const { email, password: strangers, session } = registered('google');
    await invite(store, { email, name: 'Google Owner' });

    await comeWithGoogle(page, email);

    expect(await signedIn(page, store.accountId)).toMatchObject({ email, confirmed: true });
    expect((await signInWith(email, strangers)).status).toBe(401);
    expect(await profileOf(session), 'the session the stranger had').toBeNull();
  });
});

test.describe('The second factor is not skipped', () => {
  test('A user with a second factor', async ({ page }) => {
    test.setTimeout(150_000);
    const store = await storeOf('careful');
    const enabled = await store.api.post('/api/v1/profile/mfa');
    expect(enabled.status).toBe(200);
    const { secret } = enabled.body;
    expect((await store.api.post('/api/v1/profile/mfa/verify', { otp_code: totp(secret) })).status).toBe(200);

    await comeWithGoogle(page, store.merchant.email);

    // The login page asks for the code, and its address no longer says for whom.
    await expect(page.getByRole('heading', { name: 'Two-Factor Authentication', exact: true })).toBeVisible({ timeout: 45_000 });
    await expect(page).toHaveURL(`${helpdesk}/app/login`);
    expect(await sessionOf(page)).toBeNull();
    // Without it the account stays closed.
    const past = await page.context().newPage();
    await past.goto(`${helpdesk}/app/accounts/${store.accountId}/dashboard`);
    await turnedAway(past);
    await past.close();

    // A code is used once, so the next one is waited for.
    await nextStep();
    const digits = page.locator('input[inputmode="numeric"]');
    for (const [place, digit] of [...totp(secret)].entries()) await digits.nth(place).fill(digit);
    expect((await signedIn(page, store.accountId)).email).toBe(store.merchant.email);
  });

  test('An account requires a second factor', async ({ page }) => {
    test.setTimeout(150_000);
    const store = await storeOf('strict');
    const newcomer = person('newcomer');
    await invite(store, newcomer);
    expect((await store.api.patch(`/api/v1/accounts/${store.accountId}`, { enforce_mfa: true })).status).toBe(200);

    await comeWithGoogle(page, newcomer.email);

    // First a password, by a link that works once.
    await expect(page).toHaveURL(/\/app\/auth\/password\/edit\?reset_password_token=/, { timeout: 45_000 });
    expect(await sessionOf(page)).toBeNull();
    const link = page.url();
    await page.locator('input[name="password"]').fill(password('newcomer'));
    await page.locator('input[name="confirm_password"]').fill(password('newcomer'));
    await page.getByTestId('submit_button').click();
    await expect(page.locator('input[name="email_address"]')).toBeVisible({ timeout: 45_000 });
    expect(await sessionOf(page)).toBeNull();
    expect(await setPassword(link, password('another'))).toBe(422);

    // Then the second factor, which the login page sets up.
    await page.locator('input[name="email_address"]').fill(newcomer.email);
    await page.locator('input[name="password"]').fill(password('newcomer'));
    const answered = page.waitForResponse(response => new URL(response.url()).pathname === '/auth/sign_in');
    await page.getByTestId('submit_button').click();
    const { secret } = await (await answered).json();
    await expect(page.getByRole('heading', { name: 'Set up two-factor authentication' })).toBeVisible();
    expect(await sessionOf(page)).toBeNull();
    await page.locator('input[maxlength="6"]').fill(totp(secret));
    await page.getByRole('button', { name: 'Verify & Continue' }).click();
    await page.locator('input[type="checkbox"]').check();
    await page.getByRole('button', { name: 'Complete Setup' }).click();

    // Only then the account.
    const profile = await signedIn(page, store.accountId);
    expect(profile.email).toBe(newcomer.email);
    expect(roles(profile)).toEqual([[store.accountId, 'agent']]);
  });
});

test.describe('Attempts are limited and recorded without personal data', () => {
  test('Too many attempts', async ({ page }) => {
    // The address the web server in front of the helpdesk would name.
    const startFrom = async address => {
      const response = await fetch(`${helpdesk}${START}`, { redirect: 'manual', headers: { 'X-Forwarded-For': address } });
      return response.headers.get('location');
    };
    // The attempts are counted by the clock's five minutes: all in the same ones.
    const left = 300 - (Math.floor(Date.now() / 1000) % 300);
    if (left < 30) await new Promise(resolve => { setTimeout(resolve, (left + 1) * 1000); });

    const passes = expect.stringMatching(/\/o\/oauth2\/v2\/auth\?/);
    for (let attempt = 1; attempt <= 30; attempt += 1) expect(await startFrom('198.51.100.7'), `attempt ${attempt}`).toEqual(passes);
    const refused = await startFrom('198.51.100.7');
    expect(refused).toBe('/app/login?error=google-failed');
    expect(await startFrom('198.51.100.8')).toEqual(passes);

    await page.goto(`${helpdesk}${refused}`);
    await turnedAway(page, SAYS.tryAgain);
  });
});
