import { mount, shallowMount } from '@vue/test-utils';
import { createStore } from 'vuex';
import ComposerRecipient from '../workspace/ComposerRecipient.vue';
import CustomerSidePanel from '../workspace/CustomerSidePanel.vue';
import ReplyBottomPanel from 'dashboard/components/widgets/WootWriter/ReplyBottomPanel.vue';

const chat = vi.hoisted(() => ({ current: null }));
vi.mock('dashboard/composables/store', async () => {
  const { ref } = await import('vue');
  const getters = { getSelectedChat: () => chat.current, 'conversationMetadata/getConversationMetadata': () => () => ({}), 'contacts/getContact': () => () => ({}) };
  return {
    useMapGetter: name => ref(getters[name]?.() ?? {}),
    useFunctionGetter: () => ref({}),
    useStore: () => ({ dispatch: vi.fn() }),
  };
});
vi.mock('dashboard/composables/useAccount', () => ({ useAccount: () => ({ isCloudFeatureEnabled: () => false }) }));
vi.mock('dashboard/composables/useUISettings', async () => {
  const { ref } = await import('vue');
  return {
    useUISettings: () => ({
      setSignatureFlagForInbox: vi.fn(),
      fetchSignatureFlagFromUISettings: () => false,
      updateUISettings: vi.fn(),
      toggleSidebarUIState: vi.fn(),
      isContactSidebarItemOpen: () => true,
      isOnExpandedLayout: ref(false),
      conversationSidebarItemsOrder: ref([{ name: 'inclamo_shopper_request' }, { name: 'inclamo_comments' }]),
    }),
  };
});
vi.mock('dashboard/composables/useKeyboardEvents', () => ({ useKeyboardEvents: vi.fn() }));
vi.mock('activestorage', () => ({ start: vi.fn() }));

const comments = { id: 12, custom_attributes: { inclamo_channel: 'instagram_comment' }, meta: { sender: { name: 'Maya Example' } } };
const direct = { id: 20, custom_attributes: {}, meta: { sender: { name: 'Maya Example' } } };

describe('the conversation view with a conversation of comments', () => {
  afterEach(() => {
    delete window.globalConfig;
  });

  it('has the card of the post first beside the conversation, and nowhere else', () => {
    window.globalConfig = { INCLAMO_COMMENTS: true };
    const show = current => {
      chat.current = current;
      return shallowMount(CustomerSidePanel, {
        props: { conversationId: current.id },
        global: {
          mocks: { $t: key => key, $route: { params: { accountId: 1 } }, $store: { getters: { getConversationById: () => current } } },
          stubs: {
            CustomerPane: { template: '<div><div data-testid="details"><slot name="labels" /></div><div data-testid="manage"><slot name="manage" /></div></div>' },
            Draggable: { props: ['list'], template: '<div><div v-for="element in list" :key="element.name"><slot name="item" :element="element" /></div></div>' },
            AccordionItem: { template: '<div><slot /></div>' },
            CommentSection: { props: ['conversationId'], template: '<i data-testid="card">{{ conversationId }}</i>' },
          },
        },
      });
    };

    const beside = show(comments);
    expect(beside.find('[data-testid="details"] section').attributes('data-testid')).toBe('inclamo-comments-card');
    expect(beside.findAll('[data-testid="card"]').map(card => card.text())).toEqual(['12']);
    expect(show(direct).find('[data-testid="card"]').exists()).toBe(false);
  });

  it('says that everybody sees the reply, and names the recipient of any other', () => {
    chat.current = comments;
    let wrapper = mount(ComposerRecipient);
    expect(wrapper.text()).toBe('Public reply, everybody sees it');

    chat.current = direct;
    wrapper = mount(ComposerRecipient);
    expect(wrapper.text()).toBe('to Maya Example');
  });

  it('offers no attachment for a public reply, and offers it for a private note', () => {
    const files = (current, note) => {
      const store = createStore({
        getters: { getCurrentAccountId: () => 1, 'accounts/isFeatureEnabledonAccount': () => () => true, 'integrations/getUIFlags': () => ({}), getSelectedChat: () => current },
      });
      const wrapper = shallowMount(ReplyBottomPanel, {
        props: { conversationId: current.id, portalSlug: '', showFileUpload: true, showAudioRecorder: true, isNote: note, isOnPrivateNote: note },
        global: { plugins: [store], mocks: { $t: key => key }, stubs: { FluentIcon: true } },
      });
      return [wrapper.vm.showAttachButton, wrapper.vm.showAudioRecorderButton];
    };

    expect(files(comments, false)).toEqual([false, false]);
    expect(files(comments, true)).toEqual([true, true]);
    expect(files(direct, false)).toEqual([true, true]);
  });
});
