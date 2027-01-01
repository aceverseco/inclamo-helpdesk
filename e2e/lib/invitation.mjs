// A person is asked before they join an account (capability account-invitation):
// the letter, the page its link opens and the press of the page's button. In a
// browser the test itself does the last two; `sayYes` does them without one, for
// tests that only need the member.
//
// A mailbox gets at most three of these letters in an hour, from every account of
// the run together, and one of an account: a test that asks somebody more often
// takes somebody else.
import { expect } from '@playwright/test';
import { signInWith, unprovisionedUrl } from './app.mjs';
import { eventually } from './helpdesk.mjs';
import { lettersTo } from './mail.mjs';

const LINK = /https?:\/\/\S+\/inclamo\/invitation\/\S+/;
// What a person who is new to the helpdesk chooses on the page.
export const JOINED_PASSWORD = 'Own-Joined-Passw0rd!';
export const linkIn = letter => letter.text.match(LINK)[0];
export const invitationsTo = async email => (await lettersTo(email)).filter(({ text }) => LINK.test(text));

// The answer to an administrator whose person was asked, the same of everybody.
export const expectAsked = answer => expect([answer.status, answer.body?.invitation], JSON.stringify(answer.body)).toEqual([202, 'sent']);

// Adds a person to the account and answers the letter they got. `account` is the
// administrator's API inside the account.
export async function invite(account, { email, name = 'E2E Invited', role = 'agent' }) {
  const before = (await invitationsTo(email)).length;
  expectAsked(await account.post('/agents', { email, name, role }));
  return (await eventually(() => invitationsTo(email), letters => letters.length > before, { timeout: 60_000 })).at(-1);
}

// Who was asked and has not answered, as the administrator sees them.
export const waiting = async account => (await account.get('/inclamo/invitations')).body.invitations;

// Adds a person as an installation without the store app does, and as everybody
// was added before people were asked first: a member at once, whom nobody
// confirmed when they are new, with Chatwoot's own letter. `administrator` is
// { email, password }. Answers the person as the helpdesk does.
export async function addAtOnce(administrator, accountId, { email, name = 'E2E Added', role = 'agent' }) {
  const { headers } = await signInWith(administrator.email, administrator.password);
  const added = await fetch(`${unprovisionedUrl()}/api/v1/accounts/${accountId}/agents`, {
    method: 'POST',
    headers: { ...headers, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, name, role }),
  });
  expect(added.status).toBe(200);
  return added.json();
}

const attribute = (tag, name) => tag.match(new RegExp(`\\b${name}="([^"]*)"`))?.[1];

// What the page's own form sends, by the names of its fields.
async function formOf(page) {
  const inputs = [...(await page.text()).matchAll(/<input\b[^>]*>/g)].map(([tag]) => [attribute(tag, 'name'), attribute(tag, 'value') ?? '']);
  return Object.fromEntries(inputs.filter(([field]) => field));
}

// The name the page of the link proposes, undefined for a person who proves
// themselves here already: of an address no user has it is the inviter's.
export const nameProposed = async link => (await formOf(await fetch(link)))['invitation[name]'];

// Opens the link and sends the page's own form, as a browser does: of a new
// person with the name it proposes, or `name`, and `password`. Answers the status
// and where it leads.
export async function sayYes(link, { name, password = JOINED_PASSWORD } = {}) {
  const page = await fetch(link, { redirect: 'manual' });
  expect(page.status).toBe(200);
  const fields = await formOf(page);
  if ('invitation[password]' in fields) Object.assign(fields, { 'invitation[password]': password, ...(name && { 'invitation[name]': name }) });
  const cookie = page.headers.getSetCookie().map(line => line.split(';')[0]).join('; ');
  const answer = await fetch(new URL('/inclamo/invitation', link), { method: 'POST', headers: { cookie }, body: new URLSearchParams(fields), redirect: 'manual' });
  return { status: answer.status, location: answer.headers.get('location') };
}

// Adds a person to the account, who says yes. Answers them as the account lists
// them. A new person's password is `person.password`, or JOINED_PASSWORD.
export async function joinAccount(account, person) {
  const { status } = await sayYes(linkIn(await invite(account, person)), person);
  expect(status).toBe(302);
  return (await account.get('/agents')).body.find(member => member.email === person.email);
}
