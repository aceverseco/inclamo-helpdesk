// The website's sign-up page in the end-to-end tests (docs/behavior/website-
// sign-up): the helpdesk that has it open, which is a process of its own
// (dev/docker-compose.e2e.yaml), the stand-in for hCaptcha
// (e2e/stand-in-captcha/server.mjs), and a person's way over the page and
// Google to their account.
import { randomInt } from 'node:crypto';
import { expect, request } from '@playwright/test';
import { sessionApi } from './app.mjs';
import { google, sessionOf, signedIn } from './google.mjs';

const captchaUrl = () => process.env.E2E_CAPTCHA_URL || 'http://stand-in-captcha:8095';

export const signUpHelpdeskUrl = () => (process.env.E2E_SIGN_UP_URL || 'http://rails-sign-up:3000').replace(/\/$/, '');
export const SIGN_UP_PAGE = '/inclamo/sign-up';
export const SIGN_UP_START = '/inclamo/sign-up/google';

// How many accounts people may make in a day there: INCLAMO_SIGNUP_DAILY_LIMIT
// of dev/docker-compose.e2e.yaml.
export const A_DAY = 20;

export const PAGE_SAYS = {
  noAccount: 'There is no account with this e-mail yet. Create one here.',
  otherMailbox:
    'Google does not run the mailbox of this address, so we cannot accept it here. Use a Gmail or Google Workspace address. Already a user? Sign in with your password.',
  tooManyToday: 'We cannot create more accounts today. Please come back tomorrow.',
  tryAgain: 'That did not work. Please try again.',
  website: 'This does not look like the address of a website. Enter it like example.com.',
  terms: 'To continue, please accept the terms and the privacy policy.',
  newTerms: 'The terms have changed. Please read them and accept them again.',
};

async function control(method, path, body) {
  const response = await fetch(`${captchaUrl()}/__e2e/${path}`, {
    method,
    headers: { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!response.ok) throw new Error(`the stand-in for hCaptcha answered ${response.status} to ${path}: ${await response.text()}`);
  return response.status === 204 ? null : response.json();
}

export const captcha = {
  // { configured }: whether the stand-in holds the stack's two keys.
  status: () => control('GET', 'status'),
  // How the next check alone goes: 'silence' or 'refuse'.
  next: answer => control('POST', 'next', { answer }),
  // The checks so far, oldest first: [{ outcome, visitor }].
  checks: async () => (await control('GET', 'checks')).checks,
};

// Whether an address the browser asked for is the captcha service's.
export const isCaptchas = url => url.startsWith(captchaUrl()) || /(^|\.)hcaptcha\.com$/.test(new URL(url).hostname);

// One network address may make five attempts in half an hour, so each visitor
// of the tests has one of their own, of those kept for tests of networks. The
// helpdesk reads it where the web server in front would name it.
const block = randomInt(256);
let visitors = 0;
export const newAddress = () => {
  visitors += 1;
  return `198.18.${block}.${visitors}`;
};
export const visitFrom = (page, address = newAddress()) => page.context().setExtraHTTPHeaders({ 'X-Forwarded-For': address });

export async function openSignUp(page) {
  await page.goto(`${signUpHelpdeskUrl()}${SIGN_UP_PAGE}`);
  await expect(page.locator('input[name="sign_up[website]"]')).toBeVisible();
}

// Fills the page in, in either language.
export async function fillIn(page, { website, terms = true }) {
  await page.locator('input[name="sign_up[website]"]').fill(website);
  await page.locator('input[name="sign_up[terms]"]').setChecked(terms);
  await page.getByLabel('I am human').check();
  await expect(page.locator('textarea[name="h-captcha-response"]')).toHaveValue(/.+/);
}

export const goOn = page => page.getByRole('button', { name: /^(Continue with|Продовжити з) Google$/ }).click();

export const atGoogle = page => expect(page.getByRole('heading', { name: 'Choose an account' })).toBeVisible();

export async function choose(page, email) {
  await atGoogle(page);
  await page.getByRole('link', { name: email, exact: true }).click();
}

// The whole way: the page, and Google, which knows the account.
export async function signUpWithGoogle(page, email, { website, account = {} }) {
  await google.account(email, account);
  await openSignUp(page);
  await fillIn(page, { website });
  await goOn(page);
  await choose(page, email);
}

// The page with a line for the person, and nobody signed in.
export async function onSignUpPage(page, message) {
  await expect(page.locator('#sign-up-notice')).toHaveText(message, { timeout: 45_000 });
  await expect(page.locator('input[name="sign_up[website]"]')).toBeVisible();
  expect(await sessionOf(page, signUpHelpdeskUrl())).toBeNull();
}

// The account the person came in to, whichever it is: its number, their profile
// and the helpdesk's API as them.
export async function arrivedAt(page) {
  await expect(page).toHaveURL(/\/app\/accounts\/\d+(\/|$)/, { timeout: 45_000 });
  const accountId = Number(page.url().match(/\/app\/accounts\/(\d+)/)[1]);
  const profile = await signedIn(page, accountId, signUpHelpdeskUrl());
  return { accountId, profile, api: sessionApi(await sessionOf(page, signUpHelpdeskUrl())) };
}

const unescape = text => text.replace(/&#(\d+);/g, (whole, code) => String.fromCharCode(Number(code))).replace(/&amp;/g, '&');
const attribute = (tag, name) => unescape(tag.match(new RegExp(` ${name}="([^"]*)"`))?.[1] ?? '');

// The same way without a browser, for people who are only needed: where the
// helpdesk led them at the end, and, when that is an account, its number and
// the helpdesk's API as them.
export async function signUpQuickly(email, website) {
  await google.account(email);
  const helpdesk = signUpHelpdeskUrl();
  const visitor = await request.newContext({ extraHTTPHeaders: { 'X-Forwarded-For': newAddress() } });
  const ledTo = async answer => {
    expect((await answer).status()).toBe(302);
    return (await answer).headers().location;
  };
  try {
    const page = await (await visitor.get(`${helpdesk}${SIGN_UP_PAGE}`)).text();
    const field = name => attribute([...page.matchAll(/<input [^>]*>/g)].map(([tag]) => tag).find(tag => attribute(tag, 'name') === name), 'value');
    const solved = await visitor.post(`${captchaUrl()}/answer`, { data: page.match(/ data-sitekey="([^"]*)"/)[1] });
    const form = {
      authenticity_token: field('authenticity_token'),
      lang: 'en',
      'sign_up[website]': website,
      'sign_up[terms]': '1',
      'sign_up[terms_version]': field('sign_up[terms_version]'),
      'h-captcha-response': await solved.text(),
    };
    const googles = await ledTo(visitor.post(`${helpdesk}${SIGN_UP_START}`, { form, maxRedirects: 0 }));
    const choices = [...(await (await visitor.get(googles)).text()).matchAll(/<a href="([^"]+)">([^<]+)<\/a>/g)];
    const [, choice] = choices.find(([, , text]) => unescape(text) === email);
    const back = await ledTo(visitor.get(new URL(unescape(choice), googles).href, { maxRedirects: 0 }));
    const landed = await ledTo(visitor.get(back, { maxRedirects: 0 }));

    const cookie = (await visitor.storageState()).cookies.find(entry => entry.name === 'cw_d_session_info');
    const accountId = Number(landed.match(/^\/app\/accounts\/(\d+)\//)?.[1]) || null;
    return { landed, accountId, api: cookie ? sessionApi(JSON.parse(decodeURIComponent(cookie.value))) : null };
  } finally {
    await visitor.dispose();
  }
}
