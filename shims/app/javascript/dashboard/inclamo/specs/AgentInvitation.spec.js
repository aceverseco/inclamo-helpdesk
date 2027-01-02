import { flushPromises, mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import AgentAPI from 'dashboard/api/agents';
import agents from 'dashboard/store/modules/agents';
import AddAgent from 'dashboard/routes/dashboard/settings/agents/AddAgent.vue';
import EditAgent from 'dashboard/routes/dashboard/settings/agents/EditAgent.vue';

// The agents page when the helpdesk asks a person first instead of adding them,
// and when it refuses a name (docs/behavior/account-invitation).
const alerts = vi.fn();
vi.mock('dashboard/composables', () => ({ useAlert: (...args) => alerts(...args) }));
vi.mock('dashboard/api/agents', () => ({ default: { create: vi.fn(), update: vi.fn() } }));

const SENT =
  'This person is invited. They appear in the list after they accept.';
const REFUSED = 'Only they can change their name.';
const anna = { id: 7, name: 'Anna', email: 'anna@example.test', role: 'agent', confirmed: true, availability_status: 'offline' };

let store;
let wrapper;

const open = (component, props = {}) => {
  store = createStore({
    modules: {
      agents: { ...agents, state: () => ({ records: [anna], uiFlags: { ...agents.state.uiFlags } }) },
      customRole: { namespaced: true, getters: { getCustomRoles: () => [] } },
    },
  });
  wrapper = mount(component, {
    props,
    global: { plugins: [store], stubs: { 'woot-modal-header': true, Button: true } },
  });
};

const listed = () => store.getters['agents/getAgents'];
const refusal = (status, error) => Object.assign(new Error('Request failed'), { response: { status, data: { error } } });

async function add(name, email) {
  await wrapper.find('input[type="text"]').setValue(name);
  await wrapper.find('input[type="email"]').setValue(email);
  await wrapper.find('form').trigger('submit');
  await flushPromises();
}

beforeEach(() => vi.clearAllMocks());
afterEach(() => wrapper.unmount());

describe('adding a person', () => {
  beforeEach(() => open(AddAgent));

  it('who was sent an invitation says so, closes, and leaves the list as it was', async () => {
    AgentAPI.create.mockResolvedValue({ status: 202, data: { invitation: 'sent', message: SENT } });

    await add('Boris', 'boris@example.test');

    expect(alerts.mock.calls).toEqual([[SENT]]);
    expect(wrapper.emitted('close')).toHaveLength(1);
    expect(listed()).toEqual([anna]);
    expect(store.getters['agents/getUIFlags'].isCreating).toBe(false);
  });

  it('who is an agent at once puts them in the list, as before', async () => {
    const boris = { id: 8, name: 'Boris', email: 'boris@example.test', role: 'agent', confirmed: false };
    AgentAPI.create.mockResolvedValue({ status: 200, data: boris });

    await add('Boris', 'boris@example.test');

    expect(alerts.mock.calls).toEqual([['AGENT_MGMT.ADD.API.SUCCESS_MESSAGE']]);
    expect(wrapper.emitted('close')).toHaveLength(1);
    expect(listed()).toEqual([anna, boris]);
  });

  it.each([
    [402, 'The account is full.'],
    [503, 'No invitation was sent: no mail can leave.'],
  ])('who is refused keeps the dialog open with the reason, as before (%i)', async (status, reason) => {
    AgentAPI.create.mockRejectedValue(refusal(status, reason));

    await add('Boris', 'boris@example.test');

    expect(alerts.mock.calls).toEqual([[reason]]);
    expect(wrapper.emitted('close')).toBeUndefined();
    expect(listed()).toEqual([anna]);
  });
});

describe('changing a person', () => {
  beforeEach(() => open(EditAgent, { id: anna.id, name: anna.name, email: anna.email, type: 'agent', availability: 'offline' }));

  async function save() {
    await wrapper.find('form').trigger('submit');
    await flushPromises();
  }

  it('whose name is theirs alone says why it was not changed', async () => {
    AgentAPI.update.mockRejectedValue(refusal(422, REFUSED));

    await save();

    expect(alerts.mock.calls).toEqual([[REFUSED]]);
    expect(wrapper.emitted('close')).toBeUndefined();
    expect(store.getters['agents/getUIFlags'].isUpdating).toBe(false);
  });

  it('without an answer says what it said before', async () => {
    AgentAPI.update.mockRejectedValue(new Error('Network Error'));

    await save();

    expect(alerts.mock.calls).toEqual([['AGENT_MGMT.EDIT.API.ERROR_MESSAGE']]);
  });

  it('saves the change in the list, as before', async () => {
    AgentAPI.update.mockResolvedValue({ status: 200, data: { ...anna, role: 'administrator' } });

    await save();

    expect(alerts.mock.calls).toEqual([['AGENT_MGMT.EDIT.API.SUCCESS_MESSAGE']]);
    expect(wrapper.emitted('close')).toHaveLength(1);
    expect(listed()).toEqual([{ ...anna, role: 'administrator' }]);
  });
});
