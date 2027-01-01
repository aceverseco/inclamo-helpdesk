// Scenarios of behavior contract `agent-personas`, grouped by requirement.
// Each test is named after its scenario; scripts/check-e2e-coverage.mjs relies
// on that.
//
// An administrator of the test account sees and switches the personas of the
// AI agent on the "AI agent" page (docs/ai-connector.md §1.6). The AI service
// is the stand-in agent of e2e/stand-in-agent: every connection has the same
// invented chat agent (Order status, Returns, Handoff) and voice agent (Parts
// finder, Order status, Handoff, which cannot be switched), and a switch
// makes it refuse or answer 404 as a service without the calls. The account is
// connected for this file if it was not, and given back as it was found.
import { test, expect } from '@playwright/test';
import { signIn, apiAs, users } from '../lib/helpdesk.mjs';
import { standIn, againstAiService, websiteInbox } from '../lib/agent.mjs';

const account = process.env.E2E_ACCOUNT_ID || '1';
const settingsPath = `/app/accounts/${account}/settings/ai-agent`;
const onlyWithStandIn = () => test.skip(againstAiService, "the tests know only the stand-in agent's personas");

let admin;
let agent;
let restore = null;

test.describe.configure({ mode: 'serial' });

test.beforeAll(async ({ playwright }) => {
  const request = await playwright.request.newContext({ baseURL: process.env.HELPDESK_URL });
  admin = await apiAs(request, users.admin);
  agent = await apiAs(request, users.agent);
});

test.beforeEach(async () => {
  if (!againstAiService) await standIn.resetPersonas();
});

test.afterAll(async () => {
  if (!againstAiService) await standIn.resetPersonas().catch(() => {});
  if (restore) await restore();
});

// --- helpers of this file ---------------------------------------------------

// The account connected to the stand-in agent, as this file found it or made
// by it in the website inbox of the AI tests.
async function connected() {
  onlyWithStandIn();
  const current = (await admin.get('/inclamo/ai/connection')).body;
  if (current.connected) return;
  const website = await websiteInbox(admin, [admin.userId]);
  const answer = await admin.post('/inclamo/ai/connection', { connection_code: await standIn.code(), inbox_ids: [website.id] });
  expect(answer.status, JSON.stringify(answer.body)).toBe(201);
  restore = () => admin.delete('/inclamo/ai/connection');
}

const openPage = async page => {
  await signIn(page, users.admin);
  await page.goto(settingsPath);
  const view = page.getByTestId('inclamo-ai-page');
  await view.waitFor({ timeout: 45_000 });
  return view;
};

// The Personas block once it has read the AI service.
const personasOf = async view => {
  const block = view.getByTestId('inclamo-ai-personas');
  await expect(block.getByRole('status')).toHaveCount(0, { timeout: 30_000 });
  return block;
};

const changes = async () => standIn.personaChanges(Number(account));
const persona = (scope, slug) => scope.getByTestId(`inclamo-ai-persona-${slug}`);

test.describe("An administrator sees and switches the agent's personas on the AI agent page", () => {
  test('An administrator opens the AI agent page', async ({ page }) => {
    await connected();
    const block = await personasOf(await openPage(page));
    const chat = block.getByTestId('inclamo-ai-personas-chat');
    const voice = block.getByTestId('inclamo-ai-personas-voice');
    await expect(chat.getByRole('heading', { name: 'Chat agent', exact: true })).toBeVisible();
    await expect(voice.getByRole('heading', { name: 'Voice agent', exact: true })).toBeVisible();

    const orderStatus = persona(chat, 'order_status');
    await expect(orderStatus).toContainText('Order status');
    await expect(orderStatus).toContainText('Finds an order and says where it is.');
    await expect(orderStatus.getByTestId('inclamo-ai-persona-starts')).toHaveText('Opens conversations');
    await expect(persona(chat, 'returns').getByTestId('inclamo-ai-persona-starts')).toHaveCount(0);
    await expect(persona(chat, 'returns').getByRole('switch', { name: 'Returns' })).toBeEnabled();

    const handoff = persona(chat, 'handoff').getByRole('switch', { name: 'Handoff' });
    await expect(handoff).toBeChecked();
    await expect(handoff).toBeDisabled();
    await expect(persona(chat, 'handoff').getByTestId('inclamo-ai-persona-locked')).toHaveText('Always on: the topics of the personas you switch off go to it.');
    await expect(persona(voice, 'parts_finder').getByTestId('inclamo-ai-persona-starts')).toBeVisible();
    await expect(persona(voice, 'parts_finder').getByTestId('inclamo-ai-persona-locked')).toHaveText('This agent cannot hand topics over, so its personas stay on.');
  });

  test('A persona is switched off and on again', async ({ page }) => {
    await connected();
    const before = (await changes()).length;
    let chat = (await personasOf(await openPage(page))).getByTestId('inclamo-ai-personas-chat');
    const returns = () => persona(chat, 'returns').getByRole('switch', { name: 'Returns' });
    await returns().click();
    await expect(persona(chat, 'returns')).toHaveAttribute('data-enabled', 'false');

    // After a reload the page shows what the AI service holds: with Returns
    // off, Order status is the last persona on besides the handoff.
    await page.reload();
    chat = (await personasOf(page.getByTestId('inclamo-ai-page'))).getByTestId('inclamo-ai-personas-chat');
    await expect(returns()).not.toBeChecked();
    await expect(persona(chat, 'order_status').getByTestId('inclamo-ai-persona-locked')).toHaveAttribute('data-reason', 'last');

    await returns().click();
    await expect(returns()).toBeChecked();
    await expect(persona(chat, 'order_status').getByTestId('inclamo-ai-persona-locked')).toHaveCount(0);
    const told = (await changes()).slice(before);
    expect(told.map(entry => [entry.agent_id, entry.enabled, entry.outcome])).toEqual([
      ['e2e-chat-agent', { returns: false }, 'accepted'],
      ['e2e-chat-agent', { returns: true }, 'accepted'],
    ]);
  });

  test('The AI service refuses a switch', async ({ page }) => {
    await connected();
    const message = 'Returns stay on while a return campaign runs.';
    await standIn.personaSwitch({ mode: 'refuse', error: 'persona_locked', message });
    try {
      const chat = (await personasOf(await openPage(page))).getByTestId('inclamo-ai-personas-chat');
      const returns = persona(chat, 'returns').getByRole('switch', { name: 'Returns' });
      await returns.click();
      await expect(chat.getByTestId('inclamo-ai-personas-error')).toHaveText(message);
      await expect(returns).toBeChecked();
      await expect(persona(chat, 'returns')).toHaveAttribute('data-enabled', 'true');
    } finally {
      await standIn.personaSwitch(null);
    }
  });
});

test.describe('An AI service without personas keeps working', () => {
  test('The AI service has no persona calls', async ({ page }) => {
    await connected();
    await standIn.personaSwitch({ mode: 'unknown' });
    try {
      const view = await openPage(page);
      const block = await personasOf(view);
      await expect(block.getByTestId('inclamo-ai-personas-unsupported')).toHaveText('This AI agent does not support personas.');
      await expect(block.getByRole('switch')).toHaveCount(0);
      await expect(view.getByTestId('inclamo-ai-state')).toHaveAttribute('data-state', /^(connected|failing)$/);
      await expect(view.getByTestId('inclamo-ai-inboxes')).toBeVisible();
    } finally {
      await standIn.personaSwitch(null);
    }
  });

  test('The AI service does not have the connection', async ({ page }) => {
    await connected();
    await standIn.personaSwitch({ mode: 'unknown_connection' });
    try {
      const block = await personasOf(await openPage(page));
      await expect(block.getByTestId('inclamo-ai-personas-failed')).toHaveText('The AI agent is not connected. Reload the page.');
      await expect(block.getByTestId('inclamo-ai-personas-unsupported')).toHaveCount(0);
      await expect(block.getByRole('switch')).toHaveCount(0);
    } finally {
      await standIn.personaSwitch(null);
    }
  });
});

test.describe('Only administrators manage personas', () => {
  test('An agent of the team tries to switch a persona', async () => {
    const before = againstAiService ? 0 : (await changes()).length;
    const read = await agent.get('/inclamo/ai/connection/personas');
    const change = await agent.put('/inclamo/ai/connection/personas', { agent_id: 'e2e-chat-agent', enabled: { returns: false } });
    expect([read.status, read.body?.error]).toEqual([403, 'forbidden']);
    expect([change.status, change.body?.error]).toEqual([403, 'forbidden']);
    if (!againstAiService) expect((await changes()).length).toBe(before);
  });
});
