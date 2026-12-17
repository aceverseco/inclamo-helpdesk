import { mount } from '@vue/test-utils';
import { vi, describe, it, expect, beforeEach } from 'vitest';
import { createStore } from 'vuex';
import PreChatFormView from '../../views/PreChatForm.vue';
import { selectStarter, takeStarter, takeStarterPersona } from '../starters';

// The pre-chat view creates the conversation with the persona of the starter
// that opened the form (docs/ai-connector.md §2.3).
vi.mock('vue-router', () => ({ useRouter: () => ({ replace: vi.fn() }) }));
vi.mock('../../components/PreChat/Form.vue', () => ({
  default: {
    name: 'PreChatForm',
    props: ['options'],
    emits: ['submitPreChat'],
    template: '<form />',
  },
}));

// The widget's store, reduced to the actions the view dispatches.
const created = vi.fn();
const store = () =>
  createStore({
    modules: {
      conversation: {
        namespaced: true,
        actions: {
          clearConversations: () => {},
          createConversation: (_, params) => {
            created(params);
            return true;
          },
        },
      },
      conversationAttributes: {
        namespaced: true,
        actions: { clearConversationAttributes: () => {} },
      },
    },
  });
const view = () =>
  mount(PreChatFormView, { global: { plugins: [store()] } });
const submit = wrapper =>
  wrapper.findComponent({ name: 'PreChatForm' }).vm.$emit('submitPreChat', {
    fullName: 'Visitor',
    emailAddress: 'visitor@example.test',
    message: 'Where is my order?',
    conversationCustomAttributes: { order_number: '1001' },
    contactCustomAttributes: {},
  });
const sent = () => created.mock.calls.at(-1)?.[0];

beforeEach(() => {
  created.mockReset();
  window.chatwootWebChannel = { preChatFormEnabled: true, enabledFeatures: [] };
  takeStarter();
  takeStarterPersona();
});

describe('Pre-chat form after a starter', () => {
  it('creates the conversation with the starter persona beside the form attributes', async () => {
    selectStarter('Where is my order?', 'order_status');
    const wrapper = view();
    // Taken when the form opens: nothing is left for a later form.
    expect(takeStarterPersona()).toBe(null);
    await submit(wrapper);
    expect(sent().customAttributes).toEqual({
      order_number: '1001',
      inclamo_persona: 'order_status',
    });
  });

  it('adds nothing without a starter persona', async () => {
    selectStarter('Where is my order?');
    const wrapper = view();
    await submit(wrapper);
    expect(sent().customAttributes).toEqual({ order_number: '1001' });
  });
});
