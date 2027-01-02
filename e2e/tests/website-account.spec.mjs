// Scenarios of behavior contract `website-account`, grouped by requirement.
// Each test is named after its scenario; scripts/check-e2e-coverage.mjs relies
// on that.
//
// The accounts are made by the operator's command, run in the helpdesk's own
// image (e2e/operator/server.mjs); those people make on their own page are in
// website-sign-up.spec.mjs. The websites and the people are invented and of
// this run. The email of the person a stranger invited is one that e2e/setup.rb
// registered and nobody confirmed, so the password, the session and the API key
// from before can be tried afterwards.
// The words of a new inbox are the tests' own, in Ukrainian alone
// (e2e/fixtures/website_inbox_texts.json).
//
// Three scenarios are not here, each named with its reason in the checker: a
// failure half-way, two attempts at the same moment and a visitor who has read
// every answer in the chat. The other ways an account has of sending letters are
// in custom/spec/requests/inclamo/account_letters_spec.rb. That no letter is sent
// and what the record holds is shown by the backend specs: no address of the
// helpdesk shows either.
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test, expect } from '@playwright/test';
import { storeApp, signInWith, setPassword, personApi, registered } from '../lib/app.mjs';
import { eventually, users } from '../lib/helpdesk.mjs';
import { addAtOnce, expectAsked, invitationsTo, joinAccount, linkIn, sayYes, waiting } from '../lib/invitation.mjs';
import { lettersTo } from '../lib/mail.mjs';
import { makeWebsiteAccount, deleteInConsole, operatorsChat } from '../lib/operator.mjs';
import { newAddress } from '../lib/signUp.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const WORDS = JSON.parse(readFileSync(join(here, '..', 'fixtures', 'website_inbox_texts.json'), 'utf8')).uk;
const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
const person = name => ({ email: `e2e-${run}-site-${name}@example.test`, name: `E2E Site ${name}` });
const website = name => `e2e-${run}-${name}.example`;
const password = name => `Own-${name}-Passw0rd!`;
const BROWSER = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
const helpdesk = (process.env.HELPDESK_URL || 'http://localhost:3000').replace(/\/$/, '');

// What the tests learn on the way and later ones use.
const made = {};

// Each run of the command starts the helpdesk's code anew.
test.describe.configure({ mode: 'serial', timeout: 240_000 });

// --- helpers of this file ---------------------------------------------------

// Makes a website account for a person nobody knows, who then sets a password
// with the link and signs in.
async function newWebsiteAccount(name) {
  const { email, name: called } = person(name);
  const answer = await makeWebsiteAccount({ email, website: website(name), name: called });
  expect(answer.status, answer.stderr).toBe(0);
  expect(answer.stdout).toContain(`Account ${answer.accountId} is made for https://${website(name)}.`);
  expect(await setPassword(answer.link, password(name))).toBe(200);
  const api = await personApi(email, password(name));
  return { email, name: called, accountId: answer.accountId, link: answer.link, api, account: api.within(answer.accountId) };
}

const invite = (site, email) => site.account.post('/agents', { email, name: 'E2E Invited', role: 'agent' });
const roles = async api => Object.fromEntries((await api.accounts()).map(account => [account.id, account.role]));
const profileStatus = async headers => (await fetch(`${helpdesk}/api/v1/profile`, { headers })).status;

// Whoever is refused is told the limit and what to do in the helpdesk, and nothing of Shopify.
function expectRefusedWithoutShopify(answer) {
  expect(answer.status).toBe(402);
  expect(answer.body.error).toMatch(/до 5 користувачів/);
  expect(answer.body.error).toMatch(/спершу видаліть/);
  expect(answer.body.error).not.toMatch(/shopify/i);
}

test.describe('A website account is made whole', () => {
  test('A new person', async () => {
    const site = await newWebsiteAccount('oak');

    const profile = await site.api.profile();
    expect(profile).toMatchObject({ email: site.email, name: site.name, confirmed: true });
    expect(profile.accounts).toEqual([
      expect.objectContaining({ id: site.accountId, name: website('oak'), role: 'administrator', status: 'active', onboarding_step: null }),
    ]);
    expect((await site.api.get(`/api/v1/accounts/${site.accountId}`)).body).toMatchObject({ name: website('oak'), locale: 'uk' });
    expect(await site.api.members(site.accountId)).toEqual([{ email: site.email, role: 'administrator' }]);

    const inboxes = (await site.account.get('/inboxes')).body.payload;
    expect(inboxes).toEqual([
      expect.objectContaining({
        name: website('oak'),
        channel_type: 'Channel::WebWidget',
        website_url: `https://${website('oak')}`,
        widget_color: '#1F2937',
        welcome_title: WORDS.title,
      }),
    ]);
    // The starter buttons are those of an account without a store.
    const { settings } = (await site.account.get(`/inclamo/website_widgets/${inboxes[0].id}`)).body;
    expect(settings.starters.map(starter => starter.label)).toEqual(WORDS.no_store.map(starter => starter.label));
    made.oak = site;
  });
});

test.describe('A person has one account of their own', () => {
  test("A store's administrator", async () => {
    const admin = person('merchant');
    const store = await storeApp.provision(`e2e-${run}-site-merchant.myshopify.com`, { shop: { name: `Merchant ${run}` }, admin });
    expect(store.status).toBe(201);
    expect(await setPassword(store.body.password_setup_url, password('merchant'))).toBe(200);
    const api = await personApi(admin.email, password('merchant'));
    const before = await api.accounts();

    const answer = await makeWebsiteAccount({ email: admin.email, website: website('merchant') });

    expect([answer.status, answer.accountId, answer.link]).toEqual([0, store.body.account_id, null]);
    expect(answer.stdout).toContain('Nothing was made');
    expect((await api.accounts()).map(({ id, name, role }) => ({ id, name, role }))).toEqual(before.map(({ id, name, role }) => ({ id, name, role })));
    expect((await signInWith(admin.email, password('merchant'))).status).toBe(200);
  });

  test('A stranger invited the address', async () => {
    const invited = registered('website');
    const other = await newWebsiteAccount('stranger');
    expectAsked(await invite(other, invited.email));
    for (const held of [invited.session, invited.key]) expect(await profileStatus(held)).toBe(200);

    const answer = await makeWebsiteAccount({ email: invited.email, website: website('invited') });

    expect(answer.status, answer.stderr).toBe(0);
    expect(answer.accountId).not.toBe(other.accountId);
    for (const held of [invited.session, invited.key]) expect(await profileStatus(held)).toBe(401);
    expect((await signInWith(invited.email, invited.password)).status).toBe(401);
    expect(await setPassword(answer.link, password('invited'))).toBe(200);
    const api = await personApi(invited.email, password('invited'));
    expect(await roles(api)).toEqual({ [answer.accountId]: 'administrator' });
    expect((await waiting(other.account)).map(({ email }) => email)).toEqual([invited.email]);
  });
});

test.describe('A website account has at most 5 users', () => {
  test('The sixth user', async () => {
    const site = await newWebsiteAccount('team');
    const team = ['one', 'two', 'three', 'four'].map(name => person(`team-${name}`));
    // Refused both while the four have not answered and once they are members.
    for (const { email } of team) expectAsked(await invite(site, email));
    expectRefusedWithoutShopify(await invite(site, person('team-five').email));
    for (const { email } of team) {
      const [letter] = await eventually(() => invitationsTo(email), letters => letters.length > 0, { timeout: 60_000 });
      expect((await sayYes(linkIn(letter))).status).toBe(302);
    }
    expectRefusedWithoutShopify(await invite(site, person('team-five').email));

    const members = (await site.api.members(site.accountId)).map(member => member.email);
    expect(members.sort()).toEqual([site.email, ...team.map(({ email }) => email)].sort());
  });
});

// MAILER_SENDER_EMAIL of dev/docker-compose.e2e.yaml.
const SENDER = 'helpdesk@example.test';

const chatOf = async ({ account }) => (await account.get('/inboxes')).body.payload.find(({ channel_type: type }) => type === 'Channel::WebWidget');
const notesIn = async ({ account }, id) =>
  (await account.get(`/conversations/${id}/messages`)).body.payload.filter(message => message.private).map(message => message.content);

// A visitor writes in the account's chat with an address of their own, from the
// network given, and asks for the transcript: { id, transcript }, the latter
// answering with a status.
async function visitorWrites(site, email, network = newAddress()) {
  const { website_token: token } = await chatOf(site);
  const from = { 'X-Forwarded-For': network };
  const page = await (await fetch(`${helpdesk}/widget?website_token=${token}`, { headers: { 'User-Agent': BROWSER, ...from } })).text();
  const headers = { 'Content-Type': 'application/json', 'X-Auth-Token': page.match(/window\.authToken = '([^']+)'/)[1], ...from };
  const send = (path, body) =>
    fetch(`${helpdesk}/api/v1/widget/conversations${path}?website_token=${token}`, { method: 'POST', headers, body: JSON.stringify(body) });
  const written = await send('', { contact: { name: 'E2E Visitor', email }, message: { content: 'Do you have it in blue?', referer_url: '', timestamp: '' } });
  expect(written.status).toBe(200);
  return { id: (await written.json()).id, transcript: async () => (await send('/transcript', { email })).status };
}

test.describe('An account has so many letters a day', () => {
  // INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS of dev/docker-compose.e2e.yaml, how
  // many of them answers to visitors may take, and all others.
  const LETTERS = 12;
  const PART = 10;
  const REST = LETTERS - PART;
  const NOTE =
    'This answer was not sent by email: the daily email limit for this account has been reached. Until tomorrow (UTC) the visitor sees answers only in the chat.';
  const NOTE_OF_A_NETWORK =
    'This answer was not sent by email: the daily limit of emails to visitors from this network has been reached. Until tomorrow (UTC) the visitor sees answers only in the chat.';
  const receiver = (name, number) => person(`${name}-${number}`).email;

  // The transcript of one conversation, asked for by one address after another:
  // the statuses of the answers.
  async function transcripts({ api, accountId, account }, name, count) {
    const inbox = await api.fill(accountId, 1, `${name}-${run}`);
    const [{ id }] = (await account.get(`/conversations?status=all&inbox_id=${inbox.id}`)).body.data.payload;
    const statuses = [];
    for (let number = 1; number <= count; number += 1) {
      statuses.push((await account.post(`/conversations/${id}/transcript`, { email: receiver(name, number) })).status);
    }
    return statuses;
  }

  // Which of the first `count` receivers got no letter yet.
  async function without(name, count) {
    const numbers = Array.from({ length: count }, (_, index) => index + 1);
    const got = await Promise.all(numbers.map(async number => (await lettersTo(receiver(name, number))).length));
    return numbers.filter((_, index) => got[index] === 0);
  }

  // The stack has no domain for the letters with answers, so the account gets
  // its own; it was made in Ukrainian, and so would the note be.
  const answersGoByEmail = async ({ account }) => expect((await account.patch('', { domain: 'example.test', locale: 'en' })).status).toBe(200);
  const answer = async ({ account }, id) => expect((await account.post(`/conversations/${id}/messages`, { content: 'Tomorrow at ten' })).status).toBe(200);

  // So many visitors who left the chat, each of whom the team answers: their
  // conversations.
  async function answeredVisitors(site, name, count) {
    const inbox = await chatOf(site);
    const conversations = [];
    for (let number = 1; number <= count; number += 1) {
      const { contact, contact_inbox: visit } = (
        await site.account.post('/contacts', { inbox_id: inbox.id, name: `E2E Visitor ${number}`, email: receiver(name, number) })
      ).body.payload;
      const { id } = (await site.account.post('/conversations', { source_id: visit.source_id, inbox_id: inbox.id, contact_id: contact.id })).body;
      await answer(site, id);
      conversations.push(id);
    }
    return conversations;
  }

  // The letter with an answer goes two minutes after it. One of these alone
  // does not go: the note is in its conversation.
  async function expectOneRefused(site, name, conversations) {
    const allNotes = async () => (await Promise.all(conversations.map(id => notesIn(site, id)))).flat();
    await expect.poll(allNotes, { timeout: 240_000, intervals: [2000] }).toEqual([NOTE]);
    await expect.poll(async () => (await without(name, conversations.length)).length, { timeout: 60_000 }).toBe(1);

    const [refused] = await without(name, conversations.length);
    expect(await notesIn(site, conversations[refused - 1])).toEqual([NOTE]);
  }

  test('The letters of a day are used up', async () => {
    const site = await newWebsiteAccount('letters');
    made.letters = site;

    expect(await transcripts(site, 'letters', PART)).toEqual(Array(PART).fill(200));
    // A letter counts when it goes.
    await expect.poll(() => without('letters', PART), { timeout: 60_000 }).toEqual([]);
    expect(await transcripts(site, 'letters-late', 1)).toEqual([429]);

    const invited = person('letters-invited').email;
    const refused = await invite(site, invited);
    // In the account's language.
    expect([refused.status, refused.body.error]).toEqual([429, 'Денний ліміт листів цього акаунта вичерпано']);
    expect(await waiting(site.account)).toEqual([]);

    const about = async () => (await operatorsChat()).filter(line => line.includes(`Account ${site.accountId} on `));
    await expect.poll(async () => (await about()).length, { timeout: 60_000 }).toBe(1);
    const [line] = await about();
    expect(line).toContain(`It has ${LETTERS} a day`);
    expect(line).not.toContain(site.email);
    expect(line).not.toContain(website('letters'));
    expect(await without('letters-late', 1)).toEqual([1]);
  });

  test('Visitors ask for transcripts', async () => {
    const site = await newWebsiteAccount('visitors');
    made.visitors = site;
    const [first, second, team] = ['first', 'second', 'team'].map(name => person(`visitors-${name}`).email);

    // A tenth of 12 letters is one.
    const visitor = await visitorWrites(site, first);
    expect([await visitor.transcript(), await visitor.transcript()]).toEqual([200, 429]);
    const another = await visitorWrites(site, second);
    expect(await another.transcript()).toBe(429);
    expect((await site.account.post(`/conversations/${another.id}/transcript`, { email: team })).status).toBe(200);

    await expect.poll(async () => (await lettersTo(team)).length, { timeout: 60_000 }).toBe(1);
    expect(await lettersTo(first)).toHaveLength(1);
    expect(await lettersTo(second)).toEqual([]);
  });

  test('Visitors left while the letters run out', async () => {
    test.setTimeout(400_000);
    await answersGoByEmail(made.letters);
    await expectOneRefused(made.letters, 'visitor', await answeredVisitors(made.letters, 'visitor', REST + 1));
  });

  test('One visitor leaves many chats', async () => {
    test.setTimeout(600_000);
    const site = await newWebsiteAccount('answers');
    made.answers = site;
    await answersGoByEmail(site);
    // A tenth of 12 letters is one.
    const network = newAddress();
    const chats = [await visitorWrites(site, receiver('chat', 1), network), await visitorWrites(site, receiver('chat', 2), network)];
    const another = await visitorWrites(site, receiver('chat', 3));
    for (const { id } of [...chats, another]) await answer(site, id);

    const notes = async () => (await Promise.all(chats.map(({ id }) => notesIn(site, id)))).flat();
    await expect.poll(notes, { timeout: 240_000, intervals: [2000] }).toEqual([NOTE_OF_A_NETWORK]);
    await expect.poll(async () => (await without('chat', 3)).length, { timeout: 60_000 }).toBe(1);
    expect(await without('chat', 3)).not.toContain(3);
    expect(await notesIn(site, another.id)).toEqual([]);

    // The address that had a letter gets the next one too.
    const [refused] = await without('chat', 3);
    const written = 3 - refused;
    await answer(site, chats[written - 1].id);
    await expect.poll(async () => (await lettersTo(receiver('chat', written))).length, { timeout: 240_000, intervals: [2000] }).toBe(2);
    expect(await notes()).toEqual([NOTE_OF_A_NETWORK]);
  });

  test('Answers leave room for an invitation', async () => {
    test.setTimeout(400_000);
    // Three of its answers went in the test before this one.
    await expectOneRefused(made.answers, 'answered', await answeredVisitors(made.answers, 'answered', PART - 3 + 1));

    expectAsked(await invite(made.answers, person('answers-invited').email));
  });

  test("A store's account asks for as many", async () => {
    const accountId = Number(process.env.E2E_ACCOUNT_ID || 1);
    const api = await personApi(users.admin.email, users.admin.password);

    expect(await transcripts({ api, accountId, account: api.within(accountId) }, 'store-letters', LETTERS + 1)).toEqual(Array(LETTERS + 1).fill(200));
    await expect.poll(() => without('store-letters', LETTERS + 1), { timeout: 60_000 }).toEqual([]);
  });
});

test.describe("The letters of a website account leave from the installation's address", () => {
  test('An account with a support address', async () => {
    const support = `support@${website('visitors')}`;
    expect((await made.visitors.account.patch('', { support_email: support })).status).toBe(200);
    const reader = person('visitors-reader').email;
    const { id } = await visitorWrites(made.visitors, person('visitors-third').email);
    expect((await made.visitors.account.post(`/conversations/${id}/transcript`, { email: reader })).status).toBe(200);

    await expect.poll(async () => (await lettersTo(reader)).map(({ from, replyTo }) => [from.Address, replyTo]), { timeout: 60_000 }).toEqual([[SENDER, [support]]]);
  });
});

test.describe('The team is told when answers cannot go by e-mail', () => {
  const NO_DOMAIN =
    'This answer was not sent by email: this helpdesk has no email set up for answers from the chat. The visitor sees answers only in the chat.';

  test('There is no domain for these letters', async () => {
    // The letter with an answer goes two minutes after it.
    test.setTimeout(400_000);
    const { account } = made.visitors;
    // The account was made in Ukrainian, and so would the note be.
    expect((await account.patch('', { locale: 'en' })).status).toBe(200);
    const email = person('visitors-gone').email;
    const { id } = await visitorWrites(made.visitors, email);
    const { id: later } = await visitorWrites(made.visitors, person('visitors-gone-too').email);
    const answer = async (to, content) => expect((await account.post(`/conversations/${to}/messages`, { content })).status).toBe(200);
    const noted = to => expect.poll(() => notesIn(made.visitors, to), { timeout: 180_000, intervals: [2000] }).toEqual([NO_DOMAIN]);

    await answer(id, 'In blue from Monday');
    await noted(id);
    // By the time the other conversation has its note, this one would have had
    // a second.
    await answer(id, 'And in green');
    await answer(later, 'In blue from Monday');
    await noted(later);
    expect(await notesIn(made.visitors, id)).toEqual([NO_DOMAIN]);
    expect(await lettersTo(email)).toEqual([]);
  });
});

test.describe('Notices go to people who confirmed their address', () => {
  const notices = async email => (await lettersTo(email)).filter(({ subject }) => subject === 'Contact Import Completed').length;

  // The site's administrator imports a contact and gets the notice that it is done.
  async function importContacts(site, name) {
    const { headers } = await signInWith(site.email, password(name));
    const form = new FormData();
    form.append('import_file', new Blob([`name,email\nE2E Shopper,${person(`${name}-shopper`).email}\n`], { type: 'text/csv' }), 'contacts.csv');
    const answer = await fetch(`${helpdesk}/api/v1/accounts/${site.accountId}/contacts/import`, { method: 'POST', headers, body: form });
    expect(answer.status).toBe(200);
    // An import begins a minute after it is asked for.
    await expect.poll(() => notices(site.email), { timeout: 150_000 }).toBe(1);
  }

  test('An administrator who never confirmed', async () => {
    const site = await newWebsiteAccount('import');
    const added = person('import-added').email;
    await addAtOnce({ email: site.email, password: password('import') }, site.accountId, { email: added, role: 'administrator' });

    await importContacts(site, 'import');
    expect(await notices(added)).toBe(0);
  });

  test('The letters are used up', async () => {
    // By the tests of the letters of a day.
    expect((await invite(made.letters, person('letters-invited').email)).status).toBe(429);

    await importContacts(made.letters, 'letters');
  });
});

test.describe('The record goes with the account', () => {
  test('The account is deleted', async ({ browser }) => {
    const first = made.oak;
    await first.api.fill(first.accountId, 1, `site-${run}`);
    expect(await first.api.conversationCount(first.accountId)).toBe(1);

    await deleteInConsole(browser, 'accounts', first.accountId, website('oak'));
    await eventually(() => first.api.opens(first.accountId), status => status !== 200, { timeout: 90_000 });
    const answer = await makeWebsiteAccount({ email: first.email, website: website('oak') });

    // They have a password already, so there is no link; the account is new and empty.
    expect([answer.status, answer.link], answer.stderr).toEqual([0, null]);
    expect(answer.stdout).toContain('is made for');
    expect(answer.accountId).not.toBe(first.accountId);
    const session = first.api;
    await eventually(() => session.accounts(), accounts => accounts.length === 1 && accounts[0].id === answer.accountId, { timeout: 60_000 });
    expect(await session.conversationCount(answer.accountId)).toBe(0);
    expect((await session.within(answer.accountId).get('/inboxes')).body.payload).toHaveLength(1);
  });

  test('The person is deleted', async ({ browser }) => {
    const site = await newWebsiteAccount('founder');
    const { id } = await site.api.profile();
    // A partner who has a password of their own goes on without the founder.
    const partner = await newWebsiteAccount('partner');
    await joinAccount(site.account, { email: partner.email, role: 'administrator' });
    const partnersView = { account: partner.api.within(site.accountId) };
    for (const name of ['one', 'two', 'three']) expectAsked(await invite(partnersView, person(`founder-${name}`).email));

    await deleteInConsole(browser, 'users', id, site.email);

    expect((await signInWith(site.email, password('founder'))).status).toBe(401);
    expect(await partner.api.opens(site.accountId)).toBe(200);
    // The place of the founder is free once the job that removes them has run;
    // the next one is refused as in a website account.
    await eventually(async () => (await invite(partnersView, person('founder-four').email)).status, status => status === 202, { timeout: 90_000 });
    expectRefusedWithoutShopify(await invite(partnersView, person('founder-five').email));
  });
});

test.describe('The operator can make a website account', () => {
  test('Our own account before the opening', async ({ page }) => {
    const { email } = person('ours');
    const signUp = await fetch(`${helpdesk}/api/v1/accounts`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ account_name: 'Ours', user_full_name: 'E2E Site ours', email, password: password('ours') }),
    });
    expect(signUp.status).toBe(404);

    const answer = await makeWebsiteAccount({ email, website: `https://${website('ours')}/shop` });
    expect(answer.status, answer.stderr).toBe(0);
    expect(answer.link.startsWith(`${helpdesk}/app/auth/password/edit?reset_password_token=`)).toBe(true);

    await page.goto(answer.link);
    await page.locator('input[name="password"]').fill(password('ours'));
    await page.locator('input[name="confirm_password"]').fill(password('ours'));
    await page.locator('button[type="submit"]').click();
    await page.waitForURL(url => !url.pathname.includes('/auth/password'), { timeout: 45_000 });
    expect(await setPassword(answer.link, password('second'))).toBe(422);

    // The login page leads to the dashboard, not to Chatwoot's first-run questions.
    await page.context().clearCookies();
    await page.goto('/app/login');
    await page.locator('input[name="email_address"], input[type="email"]').fill(email);
    await page.locator('input[type="password"]').fill(password('ours'));
    await page.locator('button[type="submit"]').click();
    await expect(page).toHaveURL(new RegExp(`/app/accounts/${answer.accountId}/dashboard`), { timeout: 45_000 });
  });

  test('The name is missing', async () => {
    const { email } = person('unnamed');
    const refused = await makeWebsiteAccount({ email, website: website('unnamed'), name: '' });

    expect([refused.status, refused.accountId, refused.link]).toEqual([1, null, null]);
    expect(refused.stderr).toContain('Not made: the name of the person is missing: visitors of the website see it in the chat.');

    // Nothing was made: with a name, the same person has no account yet.
    const answer = await makeWebsiteAccount({ email, website: website('unnamed') });
    expect(answer.stdout).toContain('is made for');
  });

  test('A self-hosted installation', async () => {
    const { email } = person('elsewhere');
    const refused = await makeWebsiteAccount({ email, website: website('elsewhere'), hosted: false });

    expect([refused.status, refused.accountId, refused.link]).toEqual([1, null, null]);
    expect(refused.stderr).toContain('Not made: website accounts are for a hosted installation');

    // Nothing was made: where it is allowed, the same person has no account yet.
    const answer = await makeWebsiteAccount({ email, website: website('elsewhere') });
    expect(answer.stdout).toContain('is made for');
  });
});
