// A person who is a user already is asked before they join an account
// (capability account-invitation): the letter, the page its link opens and the
// press of the page's button. In a browser the test itself does the last two;
// `sayYes` does them without one, for tests that only need the member.
import { expect } from '@playwright/test';
import { eventually } from './helpdesk.mjs';
import { lettersTo } from './mail.mjs';

const LINK = /https?:\/\/\S+\/inclamo\/invitation\/\S+/;
export const linkIn = letter => letter.text.match(LINK)[0];
const invitationsTo = async email => (await lettersTo(email)).filter(({ text }) => LINK.test(text));

// Adds a user to the account and answers the letter they got. `account` is the
// administrator's API inside the account.
export async function invite(account, { email, name = 'E2E Invited', role = 'agent' }) {
  const before = (await invitationsTo(email)).length;
  const asked = await account.post('/agents', { email, name, role });
  expect([asked.status, asked.body.invitation], JSON.stringify(asked.body)).toEqual([202, 'sent']);
  return (await eventually(() => invitationsTo(email), letters => letters.length > before, { timeout: 60_000 })).at(-1);
}

const attribute = (tag, name) => tag.match(new RegExp(`\\b${name}="([^"]*)"`))?.[1];

// Opens the link and sends the page's own form, as a browser does. Answers the
// status and where it leads.
export async function sayYes(link) {
  const page = await fetch(link, { redirect: 'manual' });
  expect(page.status).toBe(200);
  const fields = [...(await page.text()).matchAll(/<input\b[^>]*>/g)].map(([tag]) => [attribute(tag, 'name'), attribute(tag, 'value')]);
  const cookie = page.headers.getSetCookie().map(line => line.split(';')[0]).join('; ');
  const answer = await fetch(new URL('/inclamo/invitation', link), { method: 'POST', headers: { cookie }, body: new URLSearchParams(fields), redirect: 'manual' });
  return { status: answer.status, location: answer.headers.get('location') };
}

// Adds a user to the account, who says yes. Answers them as the account lists them.
export async function joinAccount(account, person) {
  const { status } = await sayYes(linkIn(await invite(account, person)));
  expect(status).toBe(302);
  return (await account.get('/agents')).body.find(member => member.email === person.email);
}
