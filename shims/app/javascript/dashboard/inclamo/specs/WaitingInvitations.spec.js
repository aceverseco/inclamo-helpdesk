import { flushPromises, mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import InclamoAPI from 'dashboard/inclamo/api';
import AgentAPI from 'dashboard/api/agents';
import agents from 'dashboard/store/modules/agents';
import AgentsPage from 'dashboard/routes/dashboard/settings/agents/Index.vue';

// The agents page and the people below it who were invited and have not answered
// (docs/behavior/account-invitation).
const alerts = vi.fn();
vi.mock('dashboard/composables', () => ({ useAlert: (...args) => alerts(...args) }));
vi.mock('dashboard/api/agents', () => ({ default: { get: vi.fn(), create: vi.fn() } }));
vi.mock('dashboard/inclamo/api', () => ({
  default: { getInvitations: vi.fn(), sendInvitationAgain: vi.fn(), withdrawInvitation: vi.fn() },
}));

const SENT =
  'This person is invited. They appear in the list after they accept.';
const olga = { id: 3, email: 'olga@example.test', role: 'administrator', expires_at: '2027-01-05T10:00:00.000Z' };
const boris = { id: 4, email: 'boris@example.test', role: 'agent', expires_at: '2027-01-06T10:00:00.000Z' };
const failure = (status, error) => Object.assign(new Error('Request failed'), { response: { status, data: { error } } });

let store;
let wrapper;

const open = async (...lists) => {
  lists.forEach(invitations => InclamoAPI.getInvitations.mockResolvedValueOnce({ data: { invitations } }));
  store = createStore({ modules: { agents } });
  wrapper = mount(AgentsPage, { global: { plugins: [store], stubs: { ChatwootAgents: { template: '<div id="agents" />' } } } });
  await flushPromises();
};

const waiting = () => wrapper.find('[aria-labelledby="waiting-invitations"]');
const rows = () => waiting().findAll('li');
const press = async (row, label) => {
  await row
    .findAll('button')
    .find(button => button.text() === label)
    .trigger('click');
  await flushPromises();
};

beforeEach(() => vi.resetAllMocks());
afterEach(() => wrapper.unmount());

it('is Chatwoot\'s page alone while nobody is waited for', async () => {
  await open([]);

  expect(wrapper.find('#agents').exists()).toBe(true);
  expect(waiting().exists()).toBe(false);
});

it('shows whom the account waits for, as what and until when', async () => {
  await open([olga, boris]);

  expect(wrapper.find('h2').text()).toBe('Invited, no answer yet');
  expect(rows().map(row => row.find('span').text())).toEqual(['olga@example.test', 'boris@example.test']);
  expect(rows()[0].text()).toContain('AGENT_MGMT.AGENT_TYPES.ADMINISTRATOR');
  expect(rows()[1].text()).toContain('AGENT_MGMT.AGENT_TYPES.AGENT');
  expect(rows()[0].text()).toContain('The link works until Jan 5, 2027');
});

it('says of whom the letter has not gone to yet', async () => {
  await open([{ ...olga, letter_waits: true }, { ...boris, letter_waits: false }]);

  expect(rows()[0].text()).toContain('The link works until Jan 5, 2027 · The email is still to be sent');
  expect(rows()[1].text()).not.toContain('still to be sent');
});

it('sends one again, says what the helpdesk says and shows the new day', async () => {
  await open([olga, boris], [boris, { ...olga, id: 5, expires_at: '2027-01-09T10:00:00.000Z' }]);
  InclamoAPI.sendInvitationAgain.mockResolvedValue({ data: { message: SENT } });

  await press(rows()[0], 'Send again');

  expect(InclamoAPI.sendInvitationAgain.mock.calls).toEqual([[3]]);
  expect(alerts.mock.calls).toEqual([[SENT]]);
  expect(rows()[1].text()).toContain('Jan 9, 2027');
});

it('withdraws one, which leaves the list', async () => {
  await open([olga, boris], [boris]);
  InclamoAPI.withdrawInvitation.mockResolvedValue({ data: '' });

  await press(rows()[0], 'Withdraw');

  expect(InclamoAPI.withdrawInvitation.mock.calls).toEqual([[3]]);
  expect(alerts.mock.calls).toEqual([['The invitation was withdrawn. Its link no longer works.']]);
  expect(rows()).toHaveLength(1);
});

it('says why a letter does not go, and that anything else did not work', async () => {
  await open([olga], [olga], [olga], [olga], []);
  InclamoAPI.sendInvitationAgain
    .mockRejectedValueOnce(failure(402, 'The account is full.'))
    .mockRejectedValueOnce(failure(429, 'No letters left today.'))
    .mockRejectedValueOnce(failure(503, 'No mail can leave.'))
    .mockRejectedValueOnce(failure(404, 'Resource could not be found'));

  await press(rows()[0], 'Send again');
  await press(rows()[0], 'Send again');
  await press(rows()[0], 'Send again');
  await press(rows()[0], 'Send again');

  const failed = 'That did not work. Reload the page and try again.';
  expect(alerts.mock.calls).toEqual([['The account is full.'], ['No letters left today.'], ['No mail can leave.'], [failed]]);
  // It was answered or withdrawn meanwhile.
  expect(waiting().exists()).toBe(false);
});

it('says that the list did not load', async () => {
  InclamoAPI.getInvitations.mockRejectedValueOnce(failure(500));
  await open();

  expect(waiting().find('[role="alert"]').text()).toContain('could not be loaded');
});

it('shows a person at once whom the dialog above has just invited', async () => {
  await open([], [boris]);
  AgentAPI.create.mockResolvedValue({ status: 202, data: { invitation: 'sent', message: SENT } });

  await store.dispatch('agents/create', { email: boris.email }).catch(() => {});
  await flushPromises();

  expect(rows()).toHaveLength(1);
});
