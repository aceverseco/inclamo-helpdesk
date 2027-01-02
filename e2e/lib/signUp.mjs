// The website's sign-up page in the end-to-end tests (docs/behavior/website-
// sign-up): the helpdesk that has it open, which is a process of its own
// (dev/docker-compose.e2e.yaml), the stand-in for hCaptcha
// (e2e/stand-in-captcha/server.mjs), and a person's way to their account, over
// the page and Google or over a letter and its link.
import { randomInt } from 'node:crypto';
import { expect, request } from '@playwright/test';
import { sessionApi } from './app.mjs';
import { google, sessionOf, signedIn } from './google.mjs';
import { lettersTo } from './mail.mjs';

const captchaUrl = () => process.env.E2E_CAPTCHA_URL || 'http://stand-in-captcha:8095';

export const signUpHelpdeskUrl = () => (process.env.E2E_SIGN_UP_URL || 'http://rails-sign-up:3000').replace(/\/$/, '');
export const SIGN_UP_PAGE = '/inclamo/sign-up';
export const SIGN_UP_START = '/inclamo/sign-up/google';
export const SIGN_UP_BY_EMAIL = '/inclamo/sign-up/email';
export const SIGN_UP_LINK = '/inclamo/sign-up/confirm';

// How many accounts people may make in a day there: INCLAMO_SIGNUP_DAILY_LIMIT
// of dev/docker-compose.e2e.yaml. Enough for every file of tests:
// website-sign-up.spec.mjs, which runs last, uses the rest up.
export const A_DAY = 38;
// How many letters people may ask for in a day there:
// INCLAMO_SIGNUP_DAILY_LETTERS. website-sign-up-email.spec.mjs asks for them all.
export const LETTERS_A_DAY = 42;

export const PAGE_SAYS = {
  noAccount: 'There is no account with this email yet. Create one here.',
  otherMailbox:
    'Google does not run the mailbox of this address, so we cannot accept it here. Use a Gmail or Google Workspace address. Already have an account? Sign in with your password. You can continue with your email instead.',
  tooManyToday: 'We cannot create more accounts today. Please come back tomorrow.',
  tooManyLetters: 'We cannot send more emails today. Please come back tomorrow.',
  tryAgain: 'That did not work. Please try again.',
  website: 'This does not look like the address of a website. Enter it like example.com.',
  terms: 'To continue, please accept the terms and the privacy policy.',
  newTerms: 'The terms have changed. Please read them and accept them again.',
  name: 'Please enter your name.',
  checkMail: 'Check your inbox: we sent you an email with a link. It works for 24 hours. No email? Look in spam or ask again.',
  free: 'Free for up to 5 people. No card needed.',
  // With INCLAMO_SIGNUP_AI_TICKETS and INCLAMO_SIGNUP_AI_VOICE_MINUTES of dev/docker-compose.e2e.yaml.
  freeAi: 'Every month: up to 41 conversations answered by AI and up to 22 minutes of AI voice in the chat on your website.',
};

// What the login page says to a person whose account is ready, where it offers
// Google too, as the helpdesk of these tests does.
export const ACCOUNT_READY = 'Your account is ready. Sign in with your password or with Google.';

// The same to a person whose browser is in Ukrainian.
export const IN_UKRAINIAN = {
  checkMail: 'Перевірте пошту: ми надіслали листа з посиланням. Воно діє 24 години. Листа немає? Подивіться у спамі або надішліть запит ще раз.',
  accountReady: 'Ваш акаунт готовий. Увійдіть із паролем або через Google.',
  free: 'Безкоштовно для команди до 5 людей. Картка не потрібна.',
  freeAi: 'Щомісяця: до 41 розмови, у якій відповідає ШІ, та до 22 хвилин голосу ШІ в чаті на вашому сайті.',
};

// The subjects of the letters: the two with a link have the same.
export const LETTER = {
  withLink: 'Finish creating your Inclamo Helpdesk account',
  withLinkInUkrainian: 'Завершіть створення акаунта Inclamo Helpdesk',
  known: 'You already have an Inclamo Helpdesk account',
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
  // How the next check alone goes: 'silence', 'refuse' or 'wrong-secret'.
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

// Fills the page in, in either language; the e-mail is asked of those alone who
// go on by e-mail.
export async function fillIn(page, { website, email, terms = true }) {
  await page.locator('input[name="sign_up[website]"]').fill(website);
  if (email) await page.locator('input[name="sign_up[email]"]').fill(email);
  await page.locator('input[name="sign_up[terms]"]').setChecked(terms);
  await page.getByLabel('I am human').check();
  await expect(page.locator('textarea[name="h-captcha-response"]')).toHaveValue(/.+/);
}

export const goOn = page => page.getByRole('button', { name: /^(Continue with|Продовжити через) Google$/ }).click();
export const goOnByEmail = page => page.getByRole('button', { name: /^(Continue with email|Продовжити через пошту)$/ }).click();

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

// Asks for a letter on the page, which says the same to everybody: `says`, in
// the language of the visitor's browser.
export async function askForLetter(page, email, website, says = PAGE_SAYS.checkMail) {
  await openSignUp(page);
  await fillIn(page, { website, email });
  await goOnByEmail(page);
  await onSignUpPage(page, says);
}

// The letters of the sign-up page that reached the address, oldest first;
// Chatwoot writes to some of these people as well.
export const signUpLetters = async email => (await lettersTo(email)).filter(({ subject }) => Object.values(LETTER).includes(subject));

// The letter that brings the address to `count` of them, once it is there.
export async function signUpLetter(email, count = 1) {
  let letters = [];
  await expect.poll(async () => (letters = await signUpLetters(email)).length, { timeout: 60_000 }).toBe(count);
  return letters.at(-1);
}

// Where a letter leads: the path of the one address in it, with what follows.
export const pathIn = letter => {
  const addresses = letter.text.match(/https?:\/\/\S+/g);
  expect(addresses).toHaveLength(1);
  const { pathname, search } = new URL(addresses[0]);
  return pathname + search;
};

// The link that makes an account, at the helpdesk that has sign-up open: the
// letters name the first helpdesk of the stack (dev/docker-compose.e2e.yaml).
export const linkIn = letter => {
  const path = pathIn(letter);
  expect([LETTER.withLink, LETTER.withLinkInUkrainian]).toContain(letter.subject);
  expect(path).toMatch(new RegExp(`^${SIGN_UP_LINK}/[A-Za-z0-9_-]{43}$`));
  return `${signUpHelpdeskUrl()}${path}`;
};

// The page a letter's link opens, with nobody signed in. It asks a new person
// for a name and a password, and a user who confirmed the e-mail for neither.
export async function openLink(page, link, email, { user = false } = {}) {
  await page.goto(link);
  await expect(page.locator('input[name="sign_up[email]"]')).toHaveValue(email);
  for (const asked of ['name', 'password']) await expect(page.locator(`input[name="sign_up[${asked}]"]`)).toHaveCount(user ? 0 : 1);
  expect(await sessionOf(page, signUpHelpdeskUrl())).toBeNull();
}

export const createAccount = page => page.getByRole('button', { name: /^(Create account|Створити акаунт)$/ }).click();

export async function sendNameAndPassword(page, password, name = 'E2E By Mail') {
  await page.getByLabel('Your name').fill(name);
  await page.getByLabel('Password').fill(password);
  await createAccount(page);
}

// The whole way by e-mail, on a page nobody is signed in on: the account they
// came in to, as arrivedAt gives it.
export async function signUpByEmail(page, email, { website, password, name }) {
  await askForLetter(page, email, website);
  await openLink(page, linkIn(await signUpLetter(email)), email);
  await sendNameAndPassword(page, password, name);
  return arrivedAt(page);
}

// The browser without a session, as for the next visitor. The dashboard is left
// first: while it is open it notices the loss by itself and goes to the login
// page, across whatever the test opens next.
export async function forgetSession(page) {
  await page.goto('about:blank');
  await page.context().clearCookies();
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

// A visitor without a browser, from a network address of their own, for `work`.
async function asQuickVisitor(work) {
  const visitor = await request.newContext({ extraHTTPHeaders: { 'X-Forwarded-For': newAddress() } });
  try {
    return await work(visitor);
  } finally {
    await visitor.dispose();
  }
}

// The page's form as they opened it, filled in.
async function formFor(visitor, website) {
  const page = await (await visitor.get(`${signUpHelpdeskUrl()}${SIGN_UP_PAGE}`)).text();
  const field = name => attribute([...page.matchAll(/<input [^>]*>/g)].map(([tag]) => tag).find(tag => attribute(tag, 'name') === name), 'value');
  const solved = await visitor.post(`${captchaUrl()}/answer`, { data: page.match(/ data-sitekey="([^"]*)"/)[1] });
  return {
    authenticity_token: field('authenticity_token'),
    lang: 'en',
    'sign_up[website]': website,
    'sign_up[terms]': '1',
    'sign_up[terms_version]': field('sign_up[terms_version]'),
    'h-captcha-response': await solved.text(),
  };
}

// Asks for a letter in the same way: the status of the page and what it said.
export const askForLetterQuickly = (email, website) =>
  asQuickVisitor(async visitor => {
    const form = { ...(await formFor(visitor, website)), 'sign_up[email]': email };
    const answer = await visitor.post(`${signUpHelpdeskUrl()}${SIGN_UP_BY_EMAIL}`, { form });
    const said = (await answer.text()).match(/<(p|div)\b[^>]* id="sign-up-notice"[^>]*>([^<]*)<\/\1>/)?.[2];
    return { status: answer.status(), said: said && unescape(said).trim() };
  });

// The same way as signUpWithGoogle without a browser, for people who are only
// needed: where the helpdesk led them at the end, and, when that is an account,
// its number and the helpdesk's API as them.
export async function signUpQuickly(email, website) {
  await google.account(email);
  const helpdesk = signUpHelpdeskUrl();
  const ledTo = async answer => {
    expect((await answer).status()).toBe(302);
    return (await answer).headers().location;
  };
  return asQuickVisitor(async visitor => {
    const form = await formFor(visitor, website);
    const googles = await ledTo(visitor.post(`${helpdesk}${SIGN_UP_START}`, { form, maxRedirects: 0 }));
    const choices = [...(await (await visitor.get(googles)).text()).matchAll(/<a href="([^"]+)">([^<]+)<\/a>/g)];
    const [, choice] = choices.find(([, , text]) => unescape(text) === email);
    const back = await ledTo(visitor.get(new URL(unescape(choice), googles).href, { maxRedirects: 0 }));
    const landed = await ledTo(visitor.get(back, { maxRedirects: 0 }));

    const cookie = (await visitor.storageState()).cookies.find(entry => entry.name === 'cw_d_session_info');
    const accountId = Number(landed.match(/^\/app\/accounts\/(\d+)\//)?.[1]) || null;
    return { landed, accountId, api: cookie ? sessionApi(JSON.parse(decodeURIComponent(cookie.value))) : null };
  });
}
