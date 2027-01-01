// Scenarios of behavior contract `olx-connection`, grouped by requirement. Each
// test is named after its scenario; scripts/check-e2e-coverage.mjs relies on
// that.
//
// They run against the stack of e2e/marketplaces, where OLX is the stand-in of
// e2e/stand-in-marketplaces. The browser never opens OLX: its visit to the
// sign-in page is answered in the test (sellerSignsIn), and it goes on to the
// address OLX would send the seller back to. What a person does goes through the
// helpdesk's page; what the helpdesk then holds is read through its API, and
// what OLX was asked through the stand-in.
//
// Every test starts with no shop connected on the installation and makes OLX
// accounts of its own, so each can also run alone and the stack can be used again.
import { test, expect } from '@playwright/test';
import { apiAs, signIn, users, withWorkspaceTools } from '../lib/helpdesk.mjs';
import { standIn } from '../lib/agent.mjs';
import { OLX_SIGN_IN, accounts, forgetCalls, olx, prom, sellerDeclines, sellerSignsIn } from '../lib/marketplaces.mjs';

const helpdeskUrl = process.env.HELPDESK_URL || 'http://helpdesk:3000';
const profileUrl = `${helpdeskUrl}/api/v1/profile`;
const CONNECTIONS = '/inclamo/marketplaces/connections';
const AUTHORIZATIONS = '/inclamo/marketplaces/authorizations';
const CALLBACK = '/inclamo/olx/callback';
// Tells the return which browser started; only the return gets it.
const STARTED = 'inclamo_marketplaces_sign_in';
const MENU_ENTRY = 'a[href$="/settings/marketplaces"]';
const WAIT = { timeout: 45_000 };

// What the page says, as shims/app/javascript/dashboard/inclamo/locale has it:
// the image the tests run in holds no source of the helpdesk.
const SAYS = {
  connect: 'Connect an OLX account',
  before:
    "You will sign in at OLX. Use the account that posts your adverts. OLX has no permission for chats alone and asks for access to the whole account. We use only the chats, the buyers' names and the titles of your adverts. We never see your password.",
  buyers: 'Buyers write here.',
  connected: 'The OLX account is connected.',
  reconnected: 'The OLX account is connected again, with its earlier inbox.',
  declined: 'OLX gave no access. Nothing was connected.',
  stateInvalid: 'The sign-in took too long or was opened in another browser. Start again.',
  codeRefused: 'OLX did not confirm the sign-in. Start again.',
  noChats: 'OLX does not let this helpdesk read chats. The operator of this installation has to settle it with OLX.',
  elsewhere: 'This OLX account is already connected elsewhere on this installation.',
  anotherAccount: name => `You signed in to another OLX account. This connection belongs to ${name}. Nothing was changed. Sign out at OLX and try again.`,
  stopped: 'Messages do not come in. Sign in again, and they come to the same inbox.',
  olxSide: 'To end the access on the OLX side too, remove this application in the settings of your OLX account.',
  notThisCountry: 'OLX of this country is not offered here.',
};
const IN_UKRAINIAN = {
  title: 'Маркетплейси',
  connect: 'Підключити акаунт OLX',
  before:
    'Ви увійдете на OLX. Увійдіть в акаунт, з якого розміщено ваші оголошення. Окремого дозволу лише на чати в OLX немає, тому він попросить доступ до всього акаунта. Ми використовуємо тільки чати, імена покупців і назви ваших оголошень. Вашого пароля ми не бачимо.',
  connected: 'Підключено',
  buyers: 'Тут пишуть покупці.',
  declined: 'OLX не надав доступу. Нічого не підключено.',
};
// The page of a sign-in that names no account here, in the browser's language.
const UNKNOWN = {
  'en-US': 'This sign-in did not start from the helpdesk, or the address was changed.',
  'uk-UA': 'Цей вхід почали не з хелпдеску, або адресу змінили.',
};

let context;
let first;
let second;

test.beforeAll(async ({ playwright }) => {
  context = await playwright.request.newContext({ baseURL: helpdeskUrl });
  first = await apiAs(context, users.admin, accounts.first);
  second = await apiAs(context, users.secondAdmin, accounts.second);
});

test.beforeEach(async () => {
  await olx.reset();
  await prom.next();
  for (const api of [first, second]) await disconnectAll(api);
  await forgetCalls();
});

test.afterAll(async () => {
  await olx.reset();
  await context?.dispose();
});

// --- helpers of this file ---------------------------------------------------

const inboxName = sellerName => `OLX · ${sellerName}`;
const listOf = async api => (await api.get(CONNECTIONS)).body;
const connectionOf = async (api, id) => (await listOf(api)).connections.find(connection => connection.id === id);
const connectionsNamed = async (api, name) => (await listOf(api)).connections.filter(connection => connection.name === name);
const inboxesOf = async api => (await api.get('/inboxes')).body.payload;
const inboxesNamed = async (api, sellerName) => (await inboxesOf(api)).filter(inbox => inbox.name === inboxName(sellerName));

// The shops of earlier tests: disconnected at once, and gone with their inboxes
// a moment later, which no test waits for.
async function disconnectAll(api) {
  for (const { id, inbox_id: inboxId } of (await listOf(api)).connections) {
    // 404: its inbox was being deleted already.
    expect([204, 404]).toContain((await api.delete(`${CONNECTIONS}/${id}`)).status);
    if (inboxId) await api.delete(`/inboxes/${inboxId}`);
  }
}

// Which shops and inboxes an account has. Those of earlier tests may still be
// going, so only new ones count.
const madeSoFar = async api => ({
  connections: (await listOf(api)).connections.map(({ id }) => id),
  inboxes: (await inboxesOf(api)).map(({ id }) => id),
});
async function nothingMadeSince(before, api) {
  const now = await madeSoFar(api);
  expect(now.connections.filter(id => !before.connections.includes(id)), 'new connections').toEqual([]);
  expect(now.inboxes.filter(id => !before.inboxes.includes(id)), 'new inboxes').toEqual([]);
}

// Where the helpdesk sends the browser back to: the result and nothing else.
const settingsWith = (result, account = accounts.first) => `${helpdeskUrl}/app/accounts/${account}/settings/marketplaces?result=${result}`;

// An OLX account connected before the test's own steps begin, by a sign-in
// without a page.
async function connected(api, seller) {
  const { status, body } = await api.post(AUTHORIZATIONS, { platform: 'olx', country: 'ua' });
  expect(status, JSON.stringify(body)).toBe(200);
  const { location } = await olx.authorize(body.authorize_url, seller.id);
  // A browser brings the cookie of the first answer and its session in the helpdesk.
  const { cookies } = await context.storageState();
  const started = cookies.find(cookie => cookie.name === STARTED);
  const session = encodeURIComponent(JSON.stringify(api.headers));
  const back = await context.get(location, { maxRedirects: 0, headers: { Cookie: `${started.name}=${started.value}; cw_d_session_info=${session}` } });
  expect([back.status(), back.headers().location]).toEqual([302, settingsWith('connected', api.accountId)]);
  const [connection, ...others] = await connectionsNamed(api, seller.name);
  expect([connection.status, others]).toEqual(['connected', []]);
  return connection;
}

const part = (page, name) => page.getByTestId(`inclamo-marketplaces-${name}`);
const dialog = page => part(page, 'sign-in');
const done = page => part(page, 'done');
const undone = page => part(page, 'undone');
const rowOf = (page, id) => page.locator(`[data-testid="inclamo-marketplaces-connection"][data-connection-id="${id}"]`);
const inRow = (row, name) => row.getByTestId(`inclamo-marketplaces-${name}`);

async function openMarketplaces(page, account = accounts.first) {
  await page.goto(`/app/accounts/${account}/settings/marketplaces`);
  await expect(part(page, 'page')).toBeVisible(WAIT);
}

async function openSignIn(page, button = part(page, 'connect-olx')) {
  await button.click();
  await expect(dialog(page)).toBeVisible();
}

// From the open dialog to OLX and back again, where `seller` signs in, or
// nobody does. The page is then as a person finds it, and the helpdesk has said
// `result` in its address and nothing else.
async function goToOlx(page, seller, result, { account = accounts.first, ...options } = {}) {
  await (seller ? sellerSignsIn(page, seller.id, options) : sellerDeclines(page));
  const returned = page.waitForResponse(response => new URL(response.url()).pathname === CALLBACK, WAIT);
  await part(page, 'sign-in-go').click();
  const response = await returned;
  expect([response.status(), response.headers().location]).toEqual([302, settingsWith(result, account)]);
  await expect(part(page, 'page')).toBeVisible(WAIT);
  // The page has taken the result out of its address.
  await expect(page).toHaveURL(`${helpdeskUrl}/app/accounts/${account}/settings/marketplaces`);
}

// A sign-in that connected nothing says why, and can be started again from here.
async function saysWhy(page, text) {
  await expect(undone(page)).toHaveText(text);
  await expect(done(page)).toHaveCount(0);
  await expect(part(page, 'connect-olx')).toBeVisible();
}

// The calls OLX got, by name, of one account or of anybody.
const askedOfOlx = async (wanted = {}) => (await olx.requests(wanted)).map(({ call, status }) => [call, status]);

// The interface in Ukrainian for what `use` does, by the administrator's own choice.
async function inUkrainian(page, use) {
  const settings = (await first.get(profileUrl)).body.ui_settings || {};
  const choose = async chosen => expect((await first.put(profileUrl, { profile: { ui_settings: chosen } })).status).toBe(200);
  await choose({ ...settings, locale: 'uk' });
  try {
    await openMarketplaces(page);
    await expect(page.getByRole('heading', { level: 1, name: IN_UKRAINIAN.title, exact: true })).toBeVisible(WAIT);
    await use();
  } finally {
    await choose(settings);
  }
}

// The page as a person sees it, kept with the run's results: wide, and in a
// window of 1024 pixels, where nothing may stick out.
async function pictures(page, info, name) {
  const size = page.viewportSize();
  for (const [width, height] of [[size.width, size.height], [1024, 768]]) {
    await page.setViewportSize({ width, height });
    await page.evaluate(() => document.fonts.ready.then(() => null));
    const settings = page.locator('.inclamo-settings-page');
    await expect.poll(() => settings.evaluate(element => element.scrollWidth - element.clientWidth), { message: `the page fits in ${width} pixels` }).toBeLessThanOrEqual(1);
    await page.screenshot({ path: info.outputPath(`${name}-${width}.png`), animations: 'disabled' });
  }
  await page.setViewportSize(size);
}

// Neither the application's secret nor twelve characters in a row of a code or a
// token, which nothing else would hold by chance. The secret of this stack is
// made of words that do stand elsewhere, so it is looked for whole.
function holdsNoneOf({ application, codes, tokens }, text, where) {
  const pieces = [...codes, ...tokens].flatMap(secret => Array.from({ length: secret.length - 11 }, (_, index) => secret.slice(index, index + 12)));
  expect([application, ...pieces].filter(piece => text.includes(piece)), `${where} holds a secret or a part of it`).toEqual([]);
}

// --- OLX is offered only with an application of the installation ----------------

test.describe('OLX is offered only with an application of the installation', () => {
  test('A country without an application', async () => {
    const before = await madeSoFar(first);

    const answer = await first.post(AUTHORIZATIONS, { platform: 'olx', country: 'pl' });

    // The whole answer: no address is in it.
    expect(answer).toEqual({ status: 422, body: { error: 'country_not_offered', message: SAYS.notThisCountry } });
    await nothingMadeSince(before, first);
    expect(await olx.requests()).toEqual([]);
    // Ukraine, which has an application, is offered, and it alone.
    const { platforms } = await listOf(first);
    expect(platforms.find(({ key }) => key === 'olx')).toMatchObject({ offered: true, oauth: true, credential_fields: [], countries: [{ code: 'ua', title: 'OLX.ua' }] });
    const ukraine = await first.post(AUTHORIZATIONS, { platform: 'olx', country: 'ua' });
    expect([ukraine.status, Object.keys(ukraine.body)]).toEqual([200, ['authorize_url']]);
    expect(ukraine.body.authorize_url).toMatch(OLX_SIGN_IN);
  });
});

// --- An account is connected by signing in at OLX --------------------------------

test.describe('An account is connected by signing in at OLX', () => {
  test('An administrator connects an OLX account', async ({ page }, info) => {
    const seller = await olx.shop({ name: `Example Lighting ${Date.now().toString(36)}` });
    // An AI agent answers in another inbox of the account.
    const answering = await first.inbox([first.userId]);
    // Left by a run that was broken off.
    if ((await first.get('/inclamo/ai/connection')).body.connected) await first.delete('/inclamo/ai/connection');
    const paired = await first.post('/inclamo/ai/connection', { connection_code: await standIn.pairingCode(), inbox_ids: [answering.id] });
    expect(paired.status, JSON.stringify(paired.body)).toBe(201);
    try {
      await signIn(page, users.admin);
      await page.goto(`/app/accounts/${accounts.first}/dashboard`);
      await withWorkspaceTools(page, menu => menu.locator(MENU_ENTRY).click());
      await expect(part(page, 'connect-olx')).toHaveText(SAYS.connect, WAIT);

      // What OLX will ask for, and what of it is used, is said before anybody leaves.
      await openSignIn(page);
      await expect(part(page, 'sign-in-before')).toHaveText(SAYS.before);
      // One country is offered, so nobody is asked which.
      await expect(part(page, 'country')).toHaveCount(0);
      await pictures(page, info, 'before-en');
      expect(await olx.requests()).toEqual([]);

      await goToOlx(page, seller, 'connected');

      await expect(done(page)).toHaveText(SAYS.connected);
      await expect(done(page)).toBeFocused();
      const [connection, ...others] = await connectionsNamed(first, seller.name);
      expect(others).toEqual([]);
      expect(connection).toMatchObject({ platform: 'olx', country: 'ua', status: 'connected', credential_expires_on: null });
      const row = rowOf(page, connection.id);
      await expect(row).toHaveAttribute('data-status', 'connected');
      await expect(inRow(row, 'name')).toHaveText(seller.name);
      await expect(inRow(row, 'platform-title')).toHaveText('OLX');
      await expect(inRow(row, 'status')).toHaveText('Connected');
      await expect(inRow(row, 'counterpart')).toHaveText(SAYS.buyers);
      await expect(inRow(row, 'inbox')).toHaveText(`Inbox: ${inboxName(seller.name)}`);
      expect((await inboxesNamed(first, seller.name)).map(inbox => [inbox.id, inbox.channel_type])).toEqual([[connection.inbox_id, 'Channel::Api']]);
      // The code was used once, and the account and its chats were read with what it gave.
      expect(await askedOfOlx({ shop: seller.id })).toEqual([['exchange', 200], ['me', 200], ['threads', 200]]);
      await pictures(page, info, 'connected-en');

      // The result is told once.
      await page.reload();
      await expect(row).toBeVisible(WAIT);
      await expect(done(page)).toHaveCount(0);

      await inUkrainian(page, async () => {
        await expect(inRow(row, 'status')).toHaveText(IN_UKRAINIAN.connected);
        await expect(inRow(row, 'counterpart')).toHaveText(IN_UKRAINIAN.buyers);
        await expect(part(page, 'connect-olx')).toHaveText(IN_UKRAINIAN.connect);
        await pictures(page, info, 'connected-uk');
        await openSignIn(page);
        await expect(part(page, 'sign-in-before')).toHaveText(IN_UKRAINIAN.before);
        await pictures(page, info, 'before-uk');
      });

      // The new inbox is the team's until somebody ticks it.
      await page.goto(`/app/accounts/${accounts.first}/settings/ai-agent`);
      const choice = id => page.getByTestId(`inclamo-ai-inbox-${id}`);
      await expect(choice(connection.inbox_id)).toContainText(inboxName(seller.name), WAIT);
      await expect(choice(connection.inbox_id).getByRole('checkbox')).not.toBeChecked();
      await expect(choice(answering.id).getByRole('checkbox')).toBeChecked();
      expect((await first.get('/inclamo/ai/connection')).body.connection.inbox_ids).toEqual([answering.id]);
    } finally {
      await first.delete('/inclamo/ai/connection');
    }
  });

  test('The seller declines at OLX', async ({ page }, info) => {
    const before = await madeSoFar(first);
    await signIn(page, users.admin);
    await openMarketplaces(page);

    await openSignIn(page);
    await goToOlx(page, null, 'declined');

    await saysWhy(page, SAYS.declined);
    await pictures(page, info, 'declined-en');

    // OLX does not say how a seller comes back who declined: here with the
    // state alone. Started again from the same page, in Ukrainian.
    await olx.settings({ declined: 'nothing' });
    await inUkrainian(page, async () => {
      await openSignIn(page);
      await goToOlx(page, null, 'declined');
      await saysWhy(page, IN_UKRAINIAN.declined);
      await pictures(page, info, 'declined-uk');
    });
    await nothingMadeSince(before, first);
    expect(await olx.requests()).toEqual([]);
  });

  test('The return address is opened in another browser', async ({ page, browser }) => {
    const seller = await olx.shop();
    const before = await madeSoFar(first);
    await signIn(page, users.admin);
    await openMarketplaces(page);
    // This browser gets as far as OLX, and stays there.
    let signInPage;
    await page.route(OLX_SIGN_IN, route => {
      signInPage = route.request().url();
      return route.fulfill({ status: 200, contentType: 'text/html', body: '<!DOCTYPE html><title>OLX</title>' });
    }, { times: 1 });
    await openSignIn(page);
    await part(page, 'sign-in-go').click();
    await expect(page).toHaveTitle('OLX', WAIT);
    const { location } = await olx.authorize(signInPage, seller.id);

    // The same administrator in another browser: only the browser is another.
    const elsewhere = await browser.newContext({ baseURL: helpdeskUrl });
    try {
      const other = await elsewhere.newPage();
      await signIn(other, users.admin);
      await other.goto(location);

      await expect(part(other, 'page')).toBeVisible(WAIT);
      await saysWhy(other, SAYS.stateInvalid);
      await expect(other).toHaveURL(`${helpdeskUrl}/app/accounts/${accounts.first}/settings/marketplaces`);
      // The address was good for one return, whoever made it.
      await page.goto(location);
      await expect(part(page, 'page')).toBeVisible(WAIT);
      await saysWhy(page, SAYS.stateInvalid);
      await nothingMadeSince(before, first);
      expect(await olx.requests()).toEqual([]);

      // Started again in that browser, it connects there.
      await openSignIn(other);
      await goToOlx(other, seller, 'connected');
      await expect(done(other)).toHaveText(SAYS.connected);
    } finally {
      await elsewhere.close();
    }

    // A state that is not the helpdesk's names no account to go back to.
    await forgetCalls();
    for (const [locale, text] of Object.entries(UNKNOWN)) {
      const reader = await browser.newContext({ baseURL: helpdeskUrl, locale });
      try {
        const stranger = await reader.newPage();
        const answer = await stranger.goto(`${CALLBACK}?code=somebodys-code&state=1.1.somebodys-state`);
        expect(answer.status()).toBe(400);
        await expect(stranger.locator('body')).toContainText(text);
      } finally {
        await reader.close();
      }
    }
    expect(await olx.requests()).toEqual([]);
  });

  test('OLX does not accept the code', async ({ page }) => {
    const seller = await olx.shop();
    const before = await madeSoFar(first);
    await signIn(page, users.admin);
    await openMarketplaces(page);

    for (const code of ['used', 'ended']) {
      await openSignIn(page);
      await goToOlx(page, seller, 'code_refused', { code });
      await saysWhy(page, SAYS.codeRefused);
    }

    await nothingMadeSince(before, first);
    // Each code was tried once, and nothing was read.
    expect(await askedOfOlx()).toEqual([['exchange', 400], ['exchange', 400]]);
    // The offer to start again holds.
    await openSignIn(page);
    await goToOlx(page, seller, 'connected');
    await expect(done(page)).toHaveText(SAYS.connected);
  });

  test('The application may not read chats', async ({ page }) => {
    const seller = await olx.shop();
    const before = await madeSoFar(first);
    await signIn(page, users.admin);
    await openMarketplaces(page);

    // OLX has approved the application without the chats: the account can be read.
    await olx.next({ call: 'threads', answer: 'refuse', error: 'forbidden' });
    await openSignIn(page);
    await goToOlx(page, seller, 'application_refused');
    await saysWhy(page, SAYS.noChats);
    expect(await askedOfOlx({ shop: seller.id })).toEqual([['exchange', 200], ['me', 200], ['threads', 403]]);

    // Or it gives less than was asked for: the answers could not be sent.
    await openSignIn(page);
    await goToOlx(page, seller, 'application_refused', { scope: 'v2 read' });
    await saysWhy(page, SAYS.noChats);

    await nothingMadeSince(before, first);
  });
});

// --- One OLX account has one inbox ------------------------------------------------

test.describe('One OLX account has one inbox', () => {
  test('An account connected elsewhere on this installation', async ({ page }) => {
    const seller = await olx.shop();
    const connection = await connected(first, seller);
    const before = await madeSoFar(second);
    await signIn(page, users.secondAdmin);
    await openMarketplaces(page, accounts.second);

    await openSignIn(page);
    await goToOlx(page, seller, 'connected_elsewhere', { account: accounts.second });

    await saysWhy(page, SAYS.elsewhere);
    // Nothing on the page says where.
    const { name: firstAccount } = (await first.get(`${helpdeskUrl}/api/v1/accounts/${accounts.first}`)).body;
    expect(firstAccount).toBeTruthy();
    expect(await page.locator('body').innerText()).not.toContain(firstAccount);
    await nothingMadeSince(before, second);
    expect(await connectionOf(first, connection.id)).toEqual(connection);
  });

  test('An account disconnected earlier is connected again', async ({ page }) => {
    const seller = await olx.shop();
    const { id, inbox_id: inboxId } = await connected(first, seller);
    await signIn(page, users.admin);
    await openMarketplaces(page);
    const row = rowOf(page, id);
    const isBack = async () => {
      await expect(done(page)).toHaveText(SAYS.reconnected);
      await expect(row).toHaveAttribute('data-status', 'connected');
      await expect(inRow(row, 'inbox')).toHaveText(`Inbox: ${inboxName(seller.name)}`);
      expect((await connectionsNamed(first, seller.name)).map(connection => [connection.id, connection.inbox_id])).toEqual([[id, inboxId]]);
      expect((await inboxesNamed(first, seller.name)).map(inbox => inbox.id)).toEqual([inboxId]);
    };

    await inRow(row, 'disconnect').click();
    await expect(part(page, 'confirm-platform')).toHaveText(SAYS.olxSide);
    await part(page, 'confirm-yes').click();
    await expect(done(page)).toHaveText(`${seller.name} is disconnected.`);
    await expect(row).toHaveAttribute('data-status', 'disconnected');
    await expect(inRow(row, 'stopped')).toHaveText(SAYS.stopped);

    // As an account like any other: OLX tells that it was here before.
    await openSignIn(page);
    await goToOlx(page, seller, 'reconnected');
    await isBack();

    // And by the button beside it.
    expect((await first.delete(`${CONNECTIONS}/${id}`)).status).toBe(204);
    await openMarketplaces(page);
    await expect(row).toHaveAttribute('data-status', 'disconnected');
    await openSignIn(page, inRow(row, 'sign-in-again'));
    await goToOlx(page, seller, 'reconnected');
    await isBack();
  });

  test('Another OLX account signs in while connecting again', async ({ page }) => {
    const seller = await olx.shop({ name: 'Example Chairs' });
    const other = await olx.shop({ name: 'Example Tables' });
    const connection = await connected(first, seller);
    const before = await madeSoFar(first);
    await signIn(page, users.admin);
    await openMarketplaces(page);
    const row = rowOf(page, connection.id);

    await expect(inRow(row, 'sign-in-again')).toHaveText('Sign in again');
    await openSignIn(page, inRow(row, 'sign-in-again'));
    await goToOlx(page, other, 'another_account');

    await saysWhy(page, SAYS.anotherAccount(seller.name));
    await expect(row).toHaveAttribute('data-status', 'connected');
    expect(await connectionOf(first, connection.id)).toEqual(connection);
    await nothingMadeSince(before, first);
    expect(await connectionsNamed(first, other.name)).toEqual([]);
    // It was the other account that was looked at, and no more than that.
    expect(await askedOfOlx({ shop: other.id })).toEqual([['exchange', 200], ['me', 200], ['threads', 200]]);

    // The account it belongs to can still sign in again.
    await openSignIn(page, inRow(row, 'sign-in-again'));
    await goToOlx(page, seller, 'reconnected');
    await expect(done(page)).toHaveText(SAYS.reconnected);
    expect(await connectionOf(first, connection.id)).toMatchObject({ status: 'connected', inbox_id: connection.inbox_id });
  });
});

// --- The access stays secret ----------------------------------------------------------

test.describe('The access stays secret', () => {
  test('The access is not shown', async ({ page }) => {
    const seller = await olx.shop();
    // Every page this browser came to, OLX's among them.
    const addresses = [];
    page.on('framenavigated', frame => frame === page.mainFrame() && addresses.push(frame.url()));
    await signIn(page, users.admin);
    await openMarketplaces(page);

    await openSignIn(page);
    // Nothing is asked for here, a password least of all.
    await expect(dialog(page).locator('input, textarea')).toHaveCount(0);
    await goToOlx(page, seller, 'connected');
    await expect(done(page)).toHaveText(SAYS.connected);

    const secrets = await olx.secrets(seller.id);
    expect(secrets).toEqual({ application: expect.stringMatching(/.{12}/), codes: [expect.stringMatching(/.{12}/)], tokens: Array(2).fill(expect.stringMatching(/.{12}/)) });
    const list = await listOf(first);
    const connection = list.connections.find(({ name }) => name === seller.name);
    expect(connection.status).toBe('connected');
    const inbox = await first.get(`/inboxes/${connection.inbox_id}`);
    expect([inbox.status, inbox.body.name]).toEqual([200, inboxName(seller.name)]);
    expect(addresses.some(address => OLX_SIGN_IN.test(address))).toBe(true);
    const kept = await page.evaluate(() => JSON.stringify([{ ...sessionStorage }, { ...localStorage }, document.cookie]));
    for (const [where, text] of [
      ['the page', await page.content()],
      ['what the page keeps in the browser', kept],
      ['an address', addresses.join('\n')],
      ['the answer with the address of OLX', JSON.stringify((await first.post(AUTHORIZATIONS, { platform: 'olx', connection_id: connection.id })).body)],
      ['the list of connections', JSON.stringify(list)],
      ['the inbox', JSON.stringify(inbox.body)],
    ]) {
      expect(text.length, where).toBeGreaterThan(20);
      holdsNoneOf(secrets, text, where);
    }
  });
});
