import { nextTick } from 'vue';
import { createStore } from 'vuex';
import { shallowMount, mount } from '@vue/test-utils';
import ReplyBox from 'dashboard/components/widgets/conversation/ReplyBox.vue';
import conversations from 'dashboard/store/modules/conversations';
import draftMessages from 'dashboard/store/modules/draftMessages';
import ReplyWindowNotice from '../components/ReplyWindowNotice.vue';
import InclamoAPI from '../api';
import en from '../locale/en.json';
import { dateTime } from '../format';

vi.mock('../api', () => ({ default: { getReplyWindow: vi.fn() } }));
vi.mock('vue-router', async load => ({ ...(await load()), useRoute: () => ({ params: { accountId: 1 } }) }));

const DAY = 24 * 3600;
const until = '2026-11-11T10:30:00Z';
const open = { state: 'open', reason: null, until, seconds_left: 3600 };
const late = { state: 'late', reason: null, until, seconds_left: 5 * DAY };
const closed = reason => ({ state: 'closed', reason, until: null, seconds_left: null });
const words = en.REPLY_WINDOW;

const message = (id, type, status = 'sent') => ({ id, conversation_id: 7, message_type: type, status, content_attributes: {} });
const conversation = (attributes = {}) => ({
  id: 7,
  inbox_id: 1,
  can_reply: true,
  status: 'open',
  meta: { sender: { id: 2, name: 'maya example' } },
  messages: [message(1, 0)],
  custom_attributes: {},
  ...attributes,
});

// What Chatwoot's reply box reads beside the conversation.
const composerGetters = {
  getCurrentUser: () => ({ id: 7, name: 'Agent Smith', accounts: [] }),
  getCurrentAccountId: () => 1,
  getMessageSignature: () => '',
  getUISettings: () => ({}),
  'globalConfig/get': () => ({}),
  'globalConfig/isMetaMessageSendingDisabled': () => false,
  'inboxes/getWhatsAppTemplates': () => () => [],
  'contacts/getContact': () => () => ({}),
  'accounts/isFeatureEnabledonAccount': () => () => false,
  'accounts/getAccount': () => () => ({}),
  'portals/allPortals': () => [],
  'integrations/getUIFlags': () => ({ isFetching: false }),
  'integrations/getIntegration': () => () => ({}),
};

const answers = (...windows) => {
  windows.forEach(data => InclamoAPI.getReplyWindow.mockResolvedValueOnce({ data }));
};
const settle = () => vi.advanceTimersByTimeAsync(0);
// The clock after that long, as after a computer that slept.
const pass = async seconds => {
  vi.setSystemTime(Date.now() + seconds * 1000);
  await vi.advanceTimersByTimeAsync(1000);
};

describe('ReplyWindowNotice', () => {
  let store;
  let wrapper;

  // With Chatwoot's own conversations: a message that comes in opens the reply.
  const show = async (chat = conversation(), mounted = plugins => mount(ReplyWindowNotice, { global: { plugins } })) => {
    store = createStore({
      modules: {
        conversations: { ...conversations, state: () => ({ ...conversations.state, allConversations: [chat], selectedChatId: chat.id }) },
        draftMessages: { ...draftMessages, state: () => ({ records: {}, replyEditorMode: 'REPLY' }) },
      },
      getters: {
        ...composerGetters,
        'inboxes/getInbox': () => id => ({ 1: { channel_type: 'Channel::FacebookPage' }, 2: { channel_type: 'Channel::WebWidget' } })[id] || {},
      },
    });
    wrapper = mounted([store]);
    await settle();
  };
  // The whole composer, around the notice and the panel it sits in.
  const showComposer = async chat => {
    // Not every Node gives the tests one; the drafts are kept in the store too.
    vi.stubGlobal('localStorage', { getItem: () => null, setItem: () => {} });
    const plain = { mocks: { $t: key => key }, stubs: { ReplyTopPanel: false, ReplyWindowNotice: false, 'woot-confirm-modal': true } };
    await show(chat, plugins => shallowMount(ReplyBox, { global: { plugins, ...plain } }));
    return wrapper.vm;
  };
  const canReply = () => store.getters.getSelectedChat.can_reply;
  const line = () => wrapper.find('[data-testid="inclamo-reply-window"]');

  beforeEach(() => {
    InclamoAPI.getReplyWindow.mockReset();
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval', 'setTimeout', 'clearTimeout', 'Date'] });
    vi.setSystemTime(new Date('2026-11-06T10:30:00Z'));
  });
  afterEach(() => {
    wrapper.unmount();
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  it('says nothing within 24 hours', async () => {
    answers(open);
    await show();

    expect(InclamoAPI.getReplyWindow).toHaveBeenCalledWith(7);
    expect(line().exists()).toBe(false);
  });

  it('says until when only a person may answer, and leaves the composer open', async () => {
    answers(late);
    await show(conversation({ can_reply: false }));

    expect(line().text()).toBe(words.late.replace('{time}', dateTime(until)));
    expect(canReply()).toBe(true);
    expect(wrapper.emitted('closed')).toBeUndefined();
  });

  it.each(['not_approved', 'too_late', 'never_wrote'])('says why nobody may answer: %s', async reason => {
    answers(closed(reason));
    await show(conversation({ can_reply: false }));

    expect(line().text()).toBe(words[reason]);
    expect(canReply()).toBe(false);
    expect(wrapper.emitted('closed')).toBeUndefined();
  });

  it('asks nothing in other channels', async () => {
    await show(conversation({ inbox_id: 2 }));

    expect(InclamoAPI.getReplyWindow).not.toHaveBeenCalled();
    expect(line().exists()).toBe(false);
  });

  it('changes by itself when the time runs out, and closes the public reply only then', async () => {
    answers(open, late, closed('too_late'));
    await show();
    await pass(3590);
    expect(InclamoAPI.getReplyWindow).toHaveBeenCalledTimes(1);

    await pass(10);
    expect(line().attributes('data-state')).toBe('late');
    expect(wrapper.emitted('closed')).toBeUndefined();

    await pass(5 * DAY);
    expect(line().text()).toBe(words.too_late);
    expect(wrapper.emitted('closed')).toHaveLength(1);
    expect(canReply()).toBe(false);
  });

  it('is ordinary again when the shopper writes', async () => {
    answers(closed('too_late'), open);
    await show(conversation({ can_reply: false }));

    store.dispatch('addMessage', message(2, 1));
    await settle();
    expect(InclamoAPI.getReplyWindow).toHaveBeenCalledTimes(1);

    store.dispatch('addMessage', message(3, 0));
    await settle();
    expect(line().exists()).toBe(false);
    expect(canReply()).toBe(true);
  });

  it('asks again when a message was not sent, and says why', async () => {
    answers(late, closed('not_approved'));
    await show();

    store.dispatch('addMessage', message('pending', 1, 'failed'));
    await settle();
    expect(line().text()).toBe(words.not_approved);
    expect(wrapper.emitted('closed')).toHaveLength(1);
  });

  it('forgets the conversation left behind, also an answer that comes late', async () => {
    let answer;
    answers(late);
    await show();
    InclamoAPI.getReplyWindow.mockReturnValueOnce(
      new Promise(resolve => {
        answer = resolve;
      })
    );
    store.dispatch('addMessage', message(2, 0));
    await nextTick();
    const other = conversation({ id: 8, inbox_id: 2 });
    store.commit('SET_ALL_CONVERSATION', [other]);
    store.commit('SET_CURRENT_CHAT_WINDOW', other);
    await nextTick();
    expect(line().exists()).toBe(false);

    answer({ data: closed('too_late') });
    await settle();
    expect(line().exists()).toBe(false);
    expect(canReply()).toBe(true);
    expect(wrapper.emitted('closed')).toBeUndefined();
  });

  it('asks again half a minute after it got no answer', async () => {
    InclamoAPI.getReplyWindow.mockRejectedValueOnce(new Error('no network'));
    answers(late);
    await show();
    expect(line().exists()).toBe(false);

    await vi.advanceTimersByTimeAsync(31_000);
    expect(line().attributes('data-state')).toBe('late');
  });

  it('keeps what was typed for the shopper out of a note when the composer closes', async () => {
    answers(late, closed('too_late'), open);
    const composer = await showComposer();
    composer.message = 'Your parcel is found';
    await settle();
    expect(composer.isPrivate).toBe(false);

    await pass(5 * DAY);
    expect(line().text()).toBe(words.too_late);
    expect(composer.isPrivate).toBe(true);
    expect(composer.message).toBe('');

    // The shopper writes: the agent turns to the reply again and finds the text.
    store.dispatch('addMessage', message(2, 0));
    await settle();
    composer.setReplyMode('REPLY');
    await settle();
    expect(composer.isPrivate).toBe(false);
    expect(composer.message).toBe('Your parcel is found');
  });

  it.each(['before', 'after'])('keeps a note typed in a closed conversation a note when the shopper writes %s the answer', async moment => {
    let answer;
    InclamoAPI.getReplyWindow.mockReturnValueOnce(
      new Promise(resolve => {
        answer = () => resolve({ data: closed('not_approved') });
      })
    );
    InclamoAPI.getReplyWindow.mockResolvedValue({ data: open });
    const composer = await showComposer(conversation({ can_reply: false }));
    composer.message = 'Do not refund this one';
    await settle();
    expect(composer.isPrivate).toBe(true);

    if (moment === 'after') answer();
    await settle();
    store.dispatch('addMessage', message(2, 0));
    await settle();
    expect(canReply()).toBe(true);
    expect(composer.message).toBe('Do not refund this one');
    expect(composer.getMessagePayload(composer.message)).toMatchObject({ message: 'Do not refund this one', private: true });
  });

  it.each([
    ['', {}],
    [' while an AI agent has the conversation', { status: 'pending', meta: { sender: { id: 2, name: 'maya example' }, assignee_type: 'AgentBot' } }],
  ])('leaves a note and its files as they are when the time runs out%s', async (_, attributes) => {
    answers(open, closed('not_approved'));
    const composer = await showComposer(conversation(attributes));
    if (!attributes.status) composer.setReplyMode('NOTE');
    await settle();
    composer.message = 'See the screenshot';
    composer.attachedFiles = [{ resource: { file: 'screenshot.png' } }];
    await settle();
    expect(composer.isPrivate).toBe(true);

    await pass(3600);
    expect(line().text()).toBe(words.not_approved);
    expect(composer.getMessagePayload(composer.message)).toMatchObject({ message: 'See the screenshot', private: true, files: ['screenshot.png'] });
  });

  it.each([
    ['closed', closed('not_approved')],
    ['late', late],
  ])('notices within a minute that the shopper wrote in another conversation: %s', async (_, before) => {
    answers(before, before, open);
    await show();
    expect(line().exists()).toBe(true);

    await pass(60);
    expect(line().exists()).toBe(true);
    await pass(60);
    expect(line().exists()).toBe(false);
    expect(canReply()).toBe(true);

    // Within the 24 hours there is nothing to notice.
    await pass(120);
    expect(InclamoAPI.getReplyWindow).toHaveBeenCalledTimes(3);
  });
});
