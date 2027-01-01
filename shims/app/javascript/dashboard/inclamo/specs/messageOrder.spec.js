// The order of a marketplace's messages in the dashboard, by Chatwoot's own
// store of conversations and in the ways its events may arrive.
import { createApp, h } from 'vue';
import { createStore } from 'vuex';
import conversations from 'dashboard/store/modules/conversations';
import types from 'dashboard/store/mutation-types';
import { getLastMessage } from 'dashboard/helper/conversationHelper';
import { keepMessageOrder, useMessageOrder } from '../messageOrder';

const ID = 7;
// `number` is the helpdesk's; the text says when it was written, in seconds.
const message = (number, second, more = {}) => ({
  id: number,
  conversation_id: ID,
  content: `at ${second}`,
  created_at: 1_798_452_000 + second,
  message_type: 0,
  conversation: { unread_count: 1 },
  ...more,
});

const makeStore = () => createStore({ modules: { conversations: { ...conversations, state: () => ({ ...conversations.state, allConversations: [], selectedChatId: null }) } } });

let store;
const chat = () => store.state.conversations.allConversations.find(({ id }) => id === ID);
const texts = () => chat().messages.map(({ content }) => content);
const preview = () => getLastMessage(chat()).content;
const arrives = (...messages) => messages.forEach(one => store.commit(types.ADD_MESSAGE, one));
const open = () => store.commit(types.SET_CURRENT_CHAT_WINDOW, chat());
// What Chatwoot does when a conversation is opened: it asks for what comes
// before the first message it has.
const load = (...earlier) => {
  store.commit(types.SET_PREVIOUS_CONVERSATIONS, { id: ID, data: earlier });
  store.commit(types.SET_CHAT_DATA_FETCHED, ID);
};
const begin = (channel, ...messages) =>
  store.commit(types.ADD_CONVERSATION, { id: ID, messages, custom_attributes: channel ? { inclamo_channel: channel } : {}, meta: { sender: {} } });

const [first, second, third] = [message(1, 10), message(2, 20), message(3, 30)];

beforeEach(() => {
  store = makeStore();
  keepMessageOrder(store);
});

it('shows the last of several messages in the list, and all of them in their order once the conversation is opened', () => {
  // Three were filed at once: the conversation arrives with the last of them.
  begin('prom', third);
  arrives(first, second, third);

  expect([texts(), preview()]).toEqual([['at 30'], 'at 30']);
  expect(chat().timestamp).toBe(third.created_at);

  open();
  load(first, second);
  expect(texts()).toEqual(['at 10', 'at 20', 'at 30']);
});

it.each([
  ['in order', [first, second, third]],
  ['turned round', [third, second, first]],
  ['mixed', [second, third, first]],
  ['mixed otherwise', [third, first, second]],
])('ends with the last message whichever way they arrive: %s', (_how, events) => {
  begin('prom', message(9, 5));
  arrives(...events);

  expect(texts()).toEqual(['at 5', 'at 10', 'at 20', 'at 30']);
  expect([preview(), chat().timestamp]).toEqual(['at 30', third.created_at]);
});

it('puts a message that is read late before the reply that was written after it', () => {
  begin('prom', first);
  open();
  load();
  arrives(message(4, 50, { message_type: 1 }), message(5, 40));

  expect(texts()).toEqual(['at 10', 'at 40', 'at 50']);
});

it('goes by the number within a second, and leaves a message that is being sent at the end', () => {
  begin('prom', message(1, 10));
  arrives(message(3, 20), message('being-sent', 15, { message_type: 1 }), message(2, 20, { content: 'the earlier of 20' }));

  expect(texts()).toEqual(['at 10', 'the earlier of 20', 'at 20', 'at 15']);
});

it('puts what was read on the marketplace before what the helpdesk wrote within the same second', () => {
  const cabinet = { message_type: 1, content_attributes: { inclamo_written_on: 'Prom.ua' } };
  begin('prom', first);
  arrives(message(4, 20, { content: 'a note', message_type: 1, private: true }));
  arrives(message(5, 20, { content: 'a question' }), message(6, 20, { content: 'an answer from the cabinet', ...cabinet }));
  arrives(message(7, 20, { content: 'a reply', message_type: 1 }));

  expect(texts()).toEqual(['at 10', 'a question', 'an answer from the cabinet', 'a note', 'a reply']);
});

describe('a message written before all that is loaded', () => {
  it('is left to be loaded with those between', () => {
    begin('prom', third);
    open();
    load(second);
    arrives(message(4, 5));
    expect(texts()).toEqual(['at 20', 'at 30']);

    store.commit(types.SET_PREVIOUS_CONVERSATIONS, { id: ID, data: [message(4, 5), first] });
    expect(texts()).toEqual(['at 5', 'at 10', 'at 20', 'at 30']);
  });

  it('is shown at once where nothing is between', () => {
    begin('prom', third);
    open();
    load(second);
    store.commit(types.SET_ALL_MESSAGES_LOADED, ID);
    arrives(message(4, 5));

    expect(texts()).toEqual(['at 5', 'at 20', 'at 30']);
  });

  it('is not lost while the conversation is being opened', () => {
    begin('prom', third);
    open();
    arrives(second);
    // The answer was on its way before the second message was there.
    load(first);

    expect(texts()).toEqual(['at 10', 'at 20', 'at 30']);
  });
});

it.each([null, 'tiktok_shop'])('leaves every other conversation as Chatwoot has it: %s', channel => {
  begin(channel, third);
  arrives(first);

  expect(texts()).toEqual(['at 30', 'at 10']);
});

it('ends with the application', () => {
  store = makeStore();
  const app = createApp({
    setup: useMessageOrder,
    render: () => h('div'),
  });
  app.use(store).mount(document.createElement('div'));
  begin('prom', message(9, 5));
  arrives(second, first);
  expect(texts()).toEqual(['at 5', 'at 10', 'at 20']);

  app.unmount();
  arrives(message(4, 7));
  expect(texts().at(-1)).toBe('at 7');
});
