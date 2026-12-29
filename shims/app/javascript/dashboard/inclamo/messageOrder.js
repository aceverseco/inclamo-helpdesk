// The messages of a marketplace conversation in the order they were written.
//
// The helpdesk asks a marketplace for messages, so several come in at once, and
// one may be read after a message that was written later. Chatwoot's store puts
// whatever arrives at the end, which is right where each message arrives as it
// is written. There a list that is open would show another message than the last
// one, and the conversation would stay out of order until the page is loaded
// again. This puts an arriving message in its place.
import { onScopeDispose } from 'vue';
import { useStore } from 'vuex';
import types from 'dashboard/store/mutation-types';
import { ofMarketplace } from './externalChannels';

// One being sent has no number of the helpdesk's yet, and stands at the end.
const isSending = message => typeof message.id !== 'number';

// The customer's, or the shop's own from the marketplace's cabinet.
const isRead = message => message.message_type === 0 || !!message.content_attributes?.inclamo_written_on;

// Times are in seconds here. Marketplaces' are exact to the second too, the
// helpdesk's own are not: of one second, what was read on the marketplace is
// the earlier, as it is when the page is loaded. Else the number tells.
const isLater = (message, other) => {
  if (isSending(message)) return true;
  if (message.created_at !== other.created_at) return message.created_at > other.created_at;
  return isRead(message) === isRead(other) ? message.id > other.id : isRead(other);
};

// The message that has just arrived at the end of the conversation.
const place = (chat, isOpening) => {
  const { messages } = chat;
  const message = messages.at(-1);
  if (isSending(message)) return;
  let index = messages.length - 1;
  while (index > 0 && isLater(messages[index - 1], message)) index -= 1;
  if (index === messages.length - 1) return;

  messages.pop();
  // Between it and the first message here there may be others that are not
  // loaded. They come with it when the conversation is opened or scrolled up.
  if (index > 0 || chat.allMessagesLoaded || isOpening) messages.splice(index, 0, message);
  chat.timestamp = messages.at(-1).created_at;
};

// What arrives while the conversation is being opened may belong among the
// messages that are then loaded. The helpdesk's order within a second is kept.
const sort = ({ messages }) => {
  const before = (one, other) => isSending(one) - isSending(other) || (isSending(one) ? 0 : one.created_at - other.created_at);
  if (messages.some((message, index) => index > 0 && before(messages[index - 1], message) > 0)) messages.sort(before);
};

export const keepMessageOrder = store =>
  store.subscribe(({ type, payload }, { conversations }) => {
    const id = { [types.ADD_MESSAGE]: payload?.conversation_id, [types.SET_PREVIOUS_CONVERSATIONS]: payload?.id }[type];
    const chat = id && conversations.allConversations.find(one => one.id === id);
    if (!chat?.messages?.length || !ofMarketplace(chat)) return;

    if (type === types.ADD_MESSAGE) place(chat, conversations.selectedChatId === id && !chat.dataFetched);
    else sort(chat);
  });

export const useMessageOrder = () => onScopeDispose(keepMessageOrder(useStore()));
