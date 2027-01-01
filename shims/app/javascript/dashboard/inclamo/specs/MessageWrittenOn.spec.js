// The bubble of a shop's reply that was written in the marketplace's own
// cabinet: it stands with the shop's replies and says where it was written.
import { mount, enableAutoUnmount } from '@vue/test-utils';
import Message from 'dashboard/components-next/message/Message.vue';
import Avatar from 'dashboard/components-next/avatar/Avatar.vue';
import MessageHeading from '../components/MessageHeading.vue';
import { setLanguage } from '../i18n';
enableAutoUnmount(afterEach);

const getters = {
  'inboxes/getInbox': () => ({ name: 'Prom.ua · Example Lamps', channel_type: 'Channel::Api' }),
  'globalConfig/isOnChatwootCloud': false,
  getAutoTranslate: {},
  getMessageTranslationState: () => ({}),
};
vi.mock('dashboard/composables/store', () => ({ useMapGetter: name => ({ value: getters[name] }) }));
vi.mock('dashboard/composables/useTranslations', () => ({ useTranslations: () => ({ translationContent: { value: null } }) }));
vi.mock('vue-router', () => ({ useRoute: () => ({ query: {} }) }));

const bubble = (contentAttributes, overrides = {}) =>
  mount(Message, {
    shallow: true,
    props: { id: 1, messageType: 1, status: 'sent', content: 'We ship it today.', contentAttributes, conversationId: 12, createdAt: 1798452300, currentUserId: 3, inboxId: 9, ...overrides },
    global: { stubs: { MessageHeading: false } },
  });
const heading = wrapper => wrapper.findComponent(MessageHeading);
// What the pointer reads on the picture beside the bubble.
const tooltip = wrapper => wrapper.findComponent(Avatar).element.parentElement.$_popper.options.value.content;

afterEach(() => setLanguage('en'));

it.each([['en', 'Written on Prom.ua'], ['uk', 'Написано на Prom.ua']])('names the marketplace over the reply (%s)', (language, words) => {
  setLanguage(language);
  const wrapper = bubble({ externalEcho: true, inclamoWrittenOn: 'Prom.ua' });

  expect(heading(wrapper).find('strong').text()).toBe(words);
  expect(tooltip(wrapper)).toBe(words);
  expect(wrapper.attributes('data-inclamo-message-variant')).toBe('agent');
});

it('leaves a reply written in another application and one of a teammate as they were', () => {
  expect(heading(bubble({ externalEcho: true })).exists()).toBe(false);
  expect(heading(bubble({}, { sender: { id: 3, name: 'Maya Example', type: 'user' } })).find('strong').text()).toBe('Maya Example');
});

it('names the person of the marketplace who wrote, and a colleague who answered there', () => {
  const contact = { id: 7, name: 'Operator of Test Market', type: 'contact' };
  const name = wrapper => heading(wrapper).find('strong').text();

  expect(name(bubble({ inclamoAuthor: { id: '7001', name: 'Alex Example' } }, { messageType: 0, sender: contact }))).toBe('Alex Example');
  expect(name(bubble({ inclamoAuthor: { id: '7002' } }, { messageType: 0, sender: contact }))).toBe('Operator of Test Market');
  expect(name(bubble({ externalEcho: true, inclamoWrittenOn: 'Test Market', inclamoAuthor: { id: '7003', name: 'Sam Example' } }))).toBe('Sam Example · Written on Test Market');
});
