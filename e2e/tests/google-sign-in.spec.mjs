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
// gives out none with a hyphen. Two tests are about the process where people
// can make an account too (e2e/tests/website-sign-up.spec.mjs).
//
// All attempts here come from one network address, which may start 30 in five
// minutes: a test starts one or two, and "Too many attempts" names addresses
// of its own.
//
// The operator's command and chat are those of e2e/operator.
//
// Two scenarios are not here, each named with its reason in the checker: the
// status command of a half-set client, and the operator's look in the log.
import { test, expect } from '@playwright/test';
import { storeApp, unprovisionedUrl, setPassword, personApi, signInWith, registered } from '../lib/app.mjs';
import { totp, nextStep } from '../lib/authenticator.mjs';
import {
  google, googleHelpdeskUrl, isGoogles, pressTheButton, comeWithGoogle, sessionOf, profileOf, signedIn, turnedAway, roles, setPasswordAndFactor,
} from '../lib/google.mjs';
import { operatorsChat, signInStatus } from '../lib/operator.mjs';
import { invite as askToJoin, joinAccount, linkIn, nameProposed, sayYes, waiting } from '../lib/invitation.mjs';
import { PAGE_SAYS, SIGN_UP_PAGE, onSignUpPage, signUpHelpdeskUrl, signUpQuickly } from '../lib/signUp.mjs';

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

// The link of the letter a person gets whom the store's merchant adds.
const invite = async (store, somebody) => linkIn(await askToJoin(store.api.within(store.accountId), somebody));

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

  test('A person who signed up on the website comes back', async ({ page }) => {
    const { email } = person('back');
    const { accountId, landed } = await signUpQuickly(email, `e2e-${run}-google-back.example`);
    expect(accountId, landed).not.toBeNull();

    // With nothing kept from then, and never a password.
    await comeWithGoogle(page, email, {}, signUpHelpdeskUrl());

    expect(roles(await signedIn(page, accountId, signUpHelpdeskUrl()))).toEqual([[accountId, 'administrator']]);
  });

  test('An unknown e-mail on the login page', async ({ page }) => {
    const store = await storeOf('merchant');
    const stranger = person('stranger');

    await comeWithGoogle(page, stranger.email, { name: 'Named by Google' });
    await turnedAway(page, SAYS.noAccount);

    // Nothing came of it: an invitation finds nobody here, and the account it is
    // for is their only one.
    const link = await invite(store, stranger);
    expect(await nameProposed(link)).toBe(stranger.name);
    expect((await sayYes(link)).status).toBe(302);
    await comeWithGoogle(page, stranger.email);
    expect(roles(await signedIn(page, store.accountId))).toEqual([[store.accountId, 'agent']]);
  });

  test('An unknown e-mail while sign-up is open', async ({ page }) => {
    const store = await storeOf('merchant');
    const visitor = person('visitor');

    await comeWithGoogle(page, visitor.email, { name: 'Named by Google' }, signUpHelpdeskUrl());

    await onSignUpPage(page, PAGE_SAYS.noAccount);
    await expect(page).toHaveURL(`${signUpHelpdeskUrl()}${SIGN_UP_PAGE}?notice=no-account`);
    // Nothing came of it here either.
    expect(await nameProposed(await invite(store, visitor))).toBe(visitor.name);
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

  test('Google refuses the client', async ({ page }) => {
    // Each run of the command starts the helpdesk's code anew.
    test.setTimeout(300_000);
    const { merchant, accountId } = await storeOf('refused');
    for (const attempt of ['first', 'second']) {
      await google.refuseNext('invalid_client');
      await comeWithGoogle(page, merchant.email);
      await test.step(attempt, () => turnedAway(page, SAYS.tryAgain));
    }

    const settings = /Google does not take the client \(invalid_client\).* INCLAMO_GOOGLE_CLIENT_ID and INCLAMO_GOOGLE_CLIENT_SECRET .*\/inclamo\/google\/callback /;
    const refusals = async () => (await signInStatus()).stdout.split('\n').filter(line => line.startsWith('Refused at ') && line.includes('Google'));
    expect((await operatorsChat()).filter(line => line.includes('Google does not take the client'))).toEqual([expect.stringMatching(settings)]);
    expect(await refusals()).toEqual([expect.stringMatching(settings)]);

    // Google takes the client again, and the refusal is over.
    await comeWithGoogle(page, merchant.email);
    await signedIn(page, accountId);
    expect(await refusals()).toEqual([]);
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
  test('An invited colleague who has not answered', async ({ page }) => {
    const store = await storeOf('merchant');
    const colleague = person('colleague');
    const link = await invite(store, colleague);

    await comeWithGoogle(page, colleague.email);
    await turnedAway(page, SAYS.noAccount);
    expect(await nameProposed(link)).toBe(colleague.name);
    expect((await waiting(store.api.within(store.accountId))).map(({ email }) => email)).toContain(colleague.email);

    expect((await sayYes(link)).status).toBe(302);
    await comeWithGoogle(page, colleague.email);

    const profile = await signedIn(page, store.accountId);
    expect(profile).toMatchObject({ email: colleague.email, confirmed: true });
    expect(roles(profile)).toEqual([[store.accountId, 'agent']]);
  });

  test('A password set by a stranger', async ({ page }) => {
    const store = await storeOf('merchant');
    const { email, password: strangers, session } = registered('google');
    await joinAccount(store.api.within(store.accountId), { email, name: 'Google Owner' });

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
    await joinAccount(store.api.within(store.accountId), newcomer);
    expect((await store.api.patch(`/api/v1/accounts/${store.accountId}`, { enforce_mfa: true })).status).toBe(200);

    await comeWithGoogle(page, newcomer.email);

    // First a password, by a link that works once, then the second factor, and
    // no session on the way.
    let link;
    await setPasswordAndFactor(page, newcomer.email, password('newcomer'), async () => {
      expect(await sessionOf(page)).toBeNull();
      link ??= page.url();
    });
    expect(await setPassword(link, password('another'))).toBe(422);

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
