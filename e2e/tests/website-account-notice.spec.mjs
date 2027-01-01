// Scenarios of behavior contract `website-account-notice`, grouped by
// requirement. Each test is named after its scenario;
// scripts/check-e2e-coverage.mjs relies on that.
//
// The store app is the stand-in of e2e/stand-in-app: the stack's helpdesk
// tells it of every website account (INCLAMO_APP_URL), it holds them as
// docs/app-website-account.md says, and a test sets another answer where the
// scenario needs one. The job that tells it comes every five seconds here. The
// accounts are made by the operator's command and suspended, restored and
// deleted in the console; the operator's chat is e2e/operator/server.mjs. The
// websites and the people are invented and of this run.
//
// Five accounts, made where they are first needed:
//   oak    told, moved to other addresses, suspended and restored;
//   elm    told, then deleted while it is active;
//   ash    suspended before the app has taken it;
//   yew    the app says it was erased, and the operator starts it again;
//   beech  a page answers in the app's place.
// Oak, ash and yew are the three whose signature is refused at the end: after
// that, as after the page, nothing is tried for an hour.
//
// The chat gets one line a day for one reason, so the tests of the operator's
// lines need a stack that has not shown them yet: e2e/run.sh starts one.
//
// Six scenarios are not here, each named with its reason in the checker: they
// need a moved clock, accounts older than this behaviour, an installation
// without the app's address, or one restored from a backup.
import { test, expect } from '@playwright/test';
import { storeApp, websiteAccounts, setPassword, personApi } from '../lib/app.mjs';
import { eventually } from '../lib/helpdesk.mjs';
import { makeWebsiteAccount, websiteAccountsStatus, retryWebsiteAccount, operatorsChat, setAccountStatusInConsole, deleteInConsole } from '../lib/operator.mjs';

const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
const website = name => `e2e-${run}-${name}.example`;
const emailOf = name => `e2e-${run}-told-${name}@example.test`;
const password = name => `Own-${name}-Passw0rd!`;
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
// Longer than two looks of the job, with the time a look takes.
const TWO_LOOKS = 15_000;
// What a change may take until the app is told of it.
const TOLD = { timeout: 120_000 };

// What the tests learn on the way and later ones use.
const made = {};

// Each run of a command starts the helpdesk's code anew.
test.describe.configure({ mode: 'serial', timeout: 300_000 });

test.afterAll(async () => {
  const ids = Object.values(made).map(site => site.accountId);
  if (ids.length) await websiteAccounts.set(ids);
  await websiteAccounts.set('*');
});

// --- helpers of this file ---------------------------------------------------

// Makes a website account for a person nobody knows, who then sets a password
// with the link and signs in.
async function newWebsiteAccount(name) {
  const from = Date.now();
  const answer = await makeWebsiteAccount({ email: emailOf(name), website: website(name) });
  expect(answer.status, answer.stderr).toBe(0);
  expect(await setPassword(answer.link, password(name))).toBe(200);
  const api = await personApi(emailOf(name), password(name));
  made[name] = { name, accountId: answer.accountId, api, account: api.within(answer.accountId), madeBetween: [from, Date.now()] };
  return made[name];
}

// The requests about an account, once they are as `accept` wants them.
const toldOnce = (site, accept) => eventually(() => websiteAccounts.told(site.accountId), accept, TOLD);
const last = requests => requests.at(-1) || {};
// The account's administrator gives the website inbox another address.
async function moveTo(site, address) {
  const [inbox] = (await site.account.get('/inboxes')).body.payload;
  expect((await site.account.patch(`/inboxes/${inbox.id}`, { channel: { website_url: address } })).status).toBe(200);
}
const invite = (site, name) => site.account.post('/agents', { email: emailOf(name), name: 'E2E Invited', role: 'agent' });
const linesAbout = async words => (await operatorsChat()).filter(line => line.includes(words));

test.describe('Every website account is told to the store app', () => {
  test('A person signs up', async () => {
    const oak = await newWebsiteAccount('oak');

    const [request, ...more] = await toldOnce(oak, requests => requests.some(entry => entry.status === 201));

    expect(more).toEqual([]);
    expect(request).toMatchObject({
      path: `/helpdesk/accounts/${oak.accountId}`, signed: true, state: 'active', site_url: `https://${website('oak')}`, outcome: 'created',
      // Nothing is written yet, and the site is to be moved (`website-account-agent-connection`).
      language: 'uk', articles: [], move_site: expect.stringMatching(/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/),
    });
    // Nothing of the person, and no name of the account.
    expect(request.fields).toEqual(['articles', 'contract', 'created_at', 'helpdesk_url', 'language', 'move_site', 'site_url', 'state']);
    expect(request.created_at).toMatch(/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/);
    const createdAt = Date.parse(request.created_at);
    expect(createdAt).toBeGreaterThan(oak.madeBetween[0] - 1_000);
    expect(createdAt).toBeLessThanOrEqual(oak.madeBetween[1]);
    expect(Date.parse(request.at) - oak.madeBetween[1]).toBeLessThan(120_000);
    oak.createdAt = request.created_at;
  });

  test("A store's account", async ({ browser }) => {
    const admin = { email: emailOf('merchant'), name: 'E2E Merchant' };
    const store = await storeApp.provision(`e2e-${run}-told.myshopify.com`, { shop: { name: `Told ${run}` }, admin });
    expect(store.status).toBe(201);
    await setAccountStatusInConsole(browser, store.body.account_id, 'suspended');

    // The job goes on telling of others, and says nothing of the store's.
    const elm = await newWebsiteAccount('elm');
    const [request] = await toldOnce(elm, requests => last(requests).outcome === 'created');
    elm.createdAt = request.created_at;
    expect(await websiteAccounts.told(store.body.account_id)).toEqual([]);
    expect((await websiteAccounts.held())[store.body.account_id]).toBeUndefined();
  });
});

test.describe("The app is told the site's address, and when it changes", () => {
  test('The address is corrected', async () => {
    const { oak } = made;
    const before = (await websiteAccounts.told(oak.accountId)).length;

    await moveTo(oak, `https://new-${website('oak')}/shop?from=chat`);

    const requests = await toldOnce(oak, list => list.length > before);
    expect(requests).toHaveLength(before + 1);
    expect(last(requests)).toMatchObject({ state: 'active', site_url: `https://new-${website('oak')}`, created_at: oak.createdAt, outcome: 'existed' });
  });

  test('The address is typed as people write it', async () => {
    const { oak } = made;
    const before = (await websiteAccounts.told(oak.accountId)).length;
    const host = `Магазин-${website('oak')}`;

    await moveTo(oak, `${host}/кошик`);

    const { site_url: site, state } = last(await toldOnce(oak, list => list.length > before));
    // As a browser reads the same host.
    expect({ site, state }).toEqual({ site: new URL(`https://${host}`).origin, state: 'active' });
    expect(site).toMatch(/^https:\/\/xn--/);
  });

  test('What is typed is no address', async () => {
    const { oak } = made;
    const before = (await websiteAccounts.told(oak.accountId)).length;

    await moveTo(oak, `our new shop ${run}`);

    const requests = await toldOnce(oak, list => list.length > before);
    expect(requests).toHaveLength(before + 1);
    expect(last(requests)).toMatchObject({ state: 'active', status: 200, fields: ['articles', 'contract', 'created_at', 'helpdesk_url', 'language', 'move_site', 'state'] });
    const lines = await eventually(() => linesAbout('does not read as one'), found => found.length > 0, { timeout: 30_000 });
    expect(lines).toEqual([expect.stringContaining(`1 website account (${oak.accountId})`)]);
    expect(lines[0]).not.toContain('our new shop');
    const { status, stdout, stderr } = await websiteAccountsStatus();
    expect(status, stderr).toBe(0);
    expect(stdout).toMatch(new RegExp(`^Without the address of the site: 1\\n {2}account ${oak.accountId}: address_unreadable, since \\S+Z$`, 'm'));

    await moveTo(oak, `https://new-${website('oak')}`);
    expect(last(await toldOnce(oak, list => list.length > before + 1)).site_url).toBe(`https://new-${website('oak')}`);
  });
});

test.describe('The app is told the state as it is', () => {
  test('Suspended and restored', async ({ browser }) => {
    const { oak } = made;
    const before = (await websiteAccounts.told(oak.accountId)).length;

    await setAccountStatusInConsole(browser, oak.accountId, 'suspended');
    await toldOnce(oak, requests => last(requests).outcome === 'suspended');
    expect((await websiteAccounts.held())[oak.accountId]).toBe('suspended');
    await setAccountStatusInConsole(browser, oak.accountId, 'active');
    const requests = (await toldOnce(oak, list => last(list).outcome === 'restored')).slice(before);

    expect(requests.map(({ state, created_at, status }) => ({ state, created_at, status }))).toEqual([
      { state: 'suspended', created_at: oak.createdAt, status: 200 },
      { state: 'active', created_at: oak.createdAt, status: 200 },
    ]);
    expect(requests[0].request_id).not.toBe(requests[1].request_id);
  });

  test('An active account is deleted', async ({ browser }) => {
    const { elm } = made;
    const before = (await websiteAccounts.told(elm.accountId)).length;
    expect((await websiteAccounts.held())[elm.accountId]).toBe('active');

    await deleteInConsole(browser, 'accounts', elm.accountId, website('elm'));

    const requests = (await toldOnce(elm, list => last(list).outcome === 'erased')).slice(before);
    // The console deletes the inboxes first and the account after them. A look
    // that comes between the two finds an active account without a site, and says
    // that before all else.
    const [first] = requests;
    const between = first.state === 'active' && first.site_url === null ? 1 : 0;
    expect(requests.slice(between).map(({ state, created_at, outcome }) => ({ state, created_at, outcome }))).toEqual([
      { state: 'suspended', created_at: elm.createdAt, outcome: 'suspended' },
      { state: 'erased', created_at: elm.createdAt, outcome: 'erased' },
    ]);
    expect((await websiteAccounts.held())[elm.accountId]).toBe('erased');
    // Nothing is left to tell, and nothing is told.
    await pause(TWO_LOOKS);
    expect(await websiteAccounts.told(elm.accountId)).toHaveLength(before + requests.length);
  });

  test('A suspension after a failure', async ({ browser }) => {
    const { oak } = made;
    const before = (await websiteAccounts.told(oak.accountId)).length;
    await websiteAccounts.set([oak.accountId], { answer: 'server_error' });
    await moveTo(oak, `https://failed-${website('oak')}`);
    // Three tries at once; the next one is an hour later.
    await toldOnce(oak, list => list.length >= before + 3);
    await websiteAccounts.set([oak.accountId]);
    await pause(TWO_LOOKS);
    expect((await websiteAccounts.told(oak.accountId)).slice(before).map(entry => entry.status)).toEqual([502, 502, 502]);

    const suspendedAt = Date.now();
    await setAccountStatusInConsole(browser, oak.accountId, 'suspended');

    const request = last(await toldOnce(oak, list => last(list).outcome === 'suspended'));
    expect(request.site_url).toBe(`https://failed-${website('oak')}`);
    expect(Date.parse(request.at) - suspendedAt).toBeLessThan(120_000);
    await setAccountStatusInConsole(browser, oak.accountId, 'active');
    await toldOnce(oak, list => last(list).outcome === 'restored');
  });

  test('The state changes before the app answered', async ({ browser }) => {
    await websiteAccounts.set('*', { answer: 'unavailable', retry_after: 1 });
    const ash = await newWebsiteAccount('ash');
    const [first] = await toldOnce(ash, requests => requests.length > 1);
    expect(first).toMatchObject({ state: 'active', status: 503 });

    await setAccountStatusInConsole(browser, ash.accountId, 'suspended');
    await toldOnce(ash, requests => last(requests).state === 'suspended');
    // This account's app gives another limit of users than every website
    // account starts with; see "The app confirms".
    await websiteAccounts.set([ash.accountId], { user_limit: 2 });
    await websiteAccounts.set('*');
    const requests = await toldOnce(ash, list => last(list).status === 200);

    const active = requests.filter(entry => entry.state === 'active');
    const suspended = requests.filter(entry => entry.state === 'suspended');
    expect(requests).toEqual([...active, ...suspended]);
    expect(new Set(active.map(entry => entry.request_id)).size).toBe(1);
    expect(new Set(suspended.map(entry => entry.request_id)).size).toBe(1);
    expect(suspended[0].request_id).not.toBe(active[0].request_id);
    // The app never took the account, so it holds nothing to suspend.
    expect(last(requests).outcome).toBe('none');
  });
});

test.describe('Only a readable confirmation counts', () => {
  test('The app confirms', async ({ browser }) => {
    const { ash } = made;
    await setAccountStatusInConsole(browser, ash.accountId, 'active');
    const requests = await toldOnce(ash, list => last(list).state === 'active');
    expect(last(requests)).toMatchObject({ status: 201, outcome: 'created' });

    await pause(TWO_LOOKS);
    expect(await websiteAccounts.told(ash.accountId)).toHaveLength(requests.length);

    // Five users is what a website account has before the app is asked, so the
    // app says two here: the one who is there, one more, and no third.
    expect((await invite(ash, 'ash-one')).status).toBe(202);
    expect((await invite(ash, 'ash-two')).status).toBe(402);
  });

  test('The app asks to wait', async () => {
    const { oak } = made;
    const before = (await websiteAccounts.told(oak.accountId)).length;
    // Fewer seconds than the contract's example, and several looks of the job.
    const seconds = 20;
    await websiteAccounts.set([oak.accountId], { answer: 'unavailable', retry_after: seconds });

    await moveTo(oak, `https://again-${website('oak')}`);

    const [first, second] = (await toldOnce(oak, requests => requests.length > before + 1)).slice(before);
    await websiteAccounts.set([oak.accountId]);
    expect([first.status, second.status]).toEqual([503, 503]);
    expect(Date.parse(second.at) - Date.parse(first.at)).toBeGreaterThanOrEqual(seconds * 1000);
    expect(second.request_id).toBe(first.request_id);
    expect(second.timestamp).toBeGreaterThan(first.timestamp);

    // Once the app takes it, under the same id still.
    const requests = await toldOnce(oak, list => last(list).status === 200);
    expect(last(requests)).toMatchObject({ request_id: first.request_id, site_url: `https://again-${website('oak')}`, outcome: 'existed' });
  });

  test('A page instead of an answer', async ({ browser }) => {
    const beech = await newWebsiteAccount('beech');
    await toldOnce(beech, requests => last(requests).outcome === 'created');
    await setAccountStatusInConsole(browser, beech.accountId, 'suspended');
    const before = (await toldOnce(beech, requests => last(requests).outcome === 'suspended')).length;
    await websiteAccounts.set([beech.accountId], { answer: 'unreadable' });

    await setAccountStatusInConsole(browser, beech.accountId, 'active');

    // Three tries at once; the next one is an hour later.
    const requests = (await toldOnce(beech, list => list.length >= before + 3)).slice(before);
    expect(requests.map(({ state, status, outcome }) => ({ state, status, outcome }))).toEqual(Array(3).fill({ state: 'active', status: 200, outcome: null }));
    expect(new Set(requests.map(entry => entry.request_id)).size).toBe(1);
    expect(Date.parse(requests[1].at) - Date.parse(requests[0].at)).toBeGreaterThanOrEqual(1_000);
    expect(Date.parse(requests[2].at) - Date.parse(requests[1].at)).toBeGreaterThanOrEqual(3_000);
    // The app holds what it confirmed before, and so does the helpdesk: "Both
    // sides are compared" reads it. The account works all the same.
    expect((await websiteAccounts.held())[beech.accountId]).toBe('suspended');
    expect(await beech.api.opens(beech.accountId)).toBe(200);
  });

  test('The app erased the account', async () => {
    const yew = await newWebsiteAccount('yew');
    await toldOnce(yew, requests => last(requests).outcome === 'created');
    await websiteAccounts.set([yew.accountId], { answer: 'account_erased' });

    await moveTo(yew, `https://new-${website('yew')}`);
    const requests = await toldOnce(yew, list => last(list).outcome === 'account_erased');

    const lines = await eventually(() => linesAbout('it has erased them'), found => found.length > 0, { timeout: 30_000 });
    expect(lines).toEqual([expect.stringContaining(`1 website account (${yew.accountId})`)]);
    expect(lines[0]).not.toContain(website('yew'));
    // It is asked no more, and the account goes on working.
    await pause(TWO_LOOKS);
    expect(await websiteAccounts.told(yew.accountId)).toHaveLength(requests.length);
    expect(await yew.api.opens(yew.accountId)).toBe(200);
    expect((await invite(yew, 'yew-one')).status).toBe(202);

    // The operator starts it again once the app holds it.
    await websiteAccounts.set([yew.accountId]);
    const started = await retryWebsiteAccount(yew.accountId);
    expect(started.status, started.stderr).toBe(0);
    expect(last(await toldOnce(yew, list => list.length > requests.length))).toMatchObject({ outcome: 'existed', site_url: `https://new-${website('yew')}` });
  });
});

test.describe('The operator sees what the app was not told', () => {
  test('The shared secret differs', async () => {
    const three = [made.oak, made.ash, made.yew];
    const ids = three.map(site => site.accountId);
    // First an app that is away for a second at a time, so that the three wait
    // together and one look of the job tells of all of them.
    await websiteAccounts.set(ids, { answer: 'unavailable', retry_after: 1 });
    for (const site of three) await moveTo(site, `https://third-${website(site.name)}`);
    const lastOf = async () => Promise.all(ids.map(async id => last(await websiteAccounts.told(id))));
    await eventually(
      lastOf,
      entries => entries.every(entry => entry.status === 503 && Date.now() - Date.parse(entry.at) < 1_500),
      { ...TOLD, every: 250 }
    );
    await websiteAccounts.set(ids, { answer: 'unauthorized' });
    await eventually(lastOf, entries => entries.every(entry => entry.status === 401), TOLD);

    const lines = await eventually(() => linesAbout('it refuses the signature'), found => found.length > 0, { timeout: 30_000 });
    await pause(TWO_LOOKS);
    expect(await linesAbout('it refuses the signature')).toEqual(lines);
    const inOrder = [...ids].sort((one, other) => one - other).join(', ');
    expect(lines).toEqual([expect.stringContaining(`3 website accounts (${inOrder})`)]);
    expect(lines[0]).toContain('INCLAMO_APP_PROVISIONING_SECRET');
    for (const secret of [process.env.INCLAMO_APP_PROVISIONING_SECRET, 'sha256=', '@', website('oak')].filter(Boolean)) expect(lines[0]).not.toContain(secret);
    for (const site of three) expect(await site.api.opens(site.accountId)).toBe(200);
  });

  test('Both sides are compared', async () => {
    const held = Object.values(await websiteAccounts.held());
    const count = state => held.filter(entry => entry === state).length;
    expect([count('active') >= 3, count('suspended') >= 1]).toEqual([true, true]);

    const { status, stdout, stderr } = await websiteAccountsStatus();

    expect(status, stderr).toBe(0);
    expect(stdout).toContain(`Confirmed by the store app as active: ${count('active')}\n`);
    expect(stdout).toContain(`Confirmed by the store app as suspended: ${count('suspended')}\n`);
    // And what the app does not know: the four that wait, and why.
    expect(stdout).toMatch(/^Waiting: 4, the longest since \S+Z$/m);
    for (const name of ['oak', 'ash', 'yew']) expect(stdout).toMatch(new RegExp(`^ {2}account ${made[name].accountId}: \\d+ attempts, unauthorized, the next not before \\S+Z$`, 'm'));
    expect(stdout).toMatch(new RegExp(`^ {2}account ${made.beech.accountId}: 3 attempts, unreadable, the next not before \\S+Z$`, 'm'));
    expect(stdout).toContain('Stopped: 0\n');
  });
});
