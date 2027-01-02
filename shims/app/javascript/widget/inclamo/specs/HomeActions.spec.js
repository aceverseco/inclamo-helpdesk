import { config, mount, flushPromises } from '@vue/test-utils';
import { vi, describe, it, expect, beforeEach } from 'vitest';
import { createI18n } from 'vue-i18n';
import { IFrameHelper } from 'widget/helpers/utils';
import HomeActions from '../HomeActions.vue';
import { takeStarter, takeStarterPersona } from '../starters';

// The widget's dictionary as the widget starts it, in English, here without
// Chatwoot's texts: the home actions add the overlay's own words.
const i18n = createI18n({
  legacy: false,
  locale: 'en',
  messages: {},
  missingWarn: false,
  fallbackWarn: false,
});
config.global.plugins = [i18n];
const mocks = vi.hoisted(() => ({
  dispatch: vi.fn(),
  push: vi.fn(),
  getters: {},
  panelLoaded: false,
}));
vi.mock('vuex', () => ({ useStore: () => mocks }));
// The voice part: its module is evaluated only when the widget imports it.
vi.mock('../VoicePanel.vue', async () => {
  const { h } = await import('vue');
  mocks.panelLoaded = true;
  return {
    default: {
      emits: ['close'],
      setup(_, { emit }) {
        return () =>
          h('section', { class: 'fake-voice-panel' }, [
            h(
              'button',
              { type: 'button', onClick: () => emit('close') },
              'Close'
            ),
          ]);
      },
    },
  };
});
vi.mock('vue-router', () => ({ useRouter: () => ({ push: mocks.push }) }));
beforeEach(() => {
  // On a site, which frames the widget.
  vi.spyOn(IFrameHelper, 'isIFrame').mockReturnValue(true);
  i18n.global.locale.value = 'en';
  mocks.getters = { 'conversationAttributes/getConversationParams': {} };
  mocks.dispatch.mockResolvedValue(true);
  mocks.push.mockResolvedValue();
  window.chatwootWebChannel = {
    preChatFormEnabled: false,
    allowMessagesAfterResolved: true,
    inclamoWidget: {
      starters: [
        {
          id: 'order',
          label: 'Order',
          message: 'Where is my order?',
          enabled: true,
        },
      ],
      links: [],
    },
  };
  window.inclamoWidgetPreview = false;
  takeStarter();
  takeStarterPersona();
});
describe('Customer home actions', () => {
  it('waits for the required pre-chat form instead of sending a message', async () => {
    window.chatwootWebChannel.preChatFormEnabled = true;
    const wrapper = mount(HomeActions);
    await wrapper.find('button').trigger('click');
    expect(mocks.push).toHaveBeenCalledWith({ name: 'prechat-form' });
    expect(mocks.dispatch).not.toHaveBeenCalled();
    expect(takeStarter()).toBe('Where is my order?');
    expect(takeStarter()).toBe('');
  });
  it('sends through the native conversation action and suppresses rapid repeated clicks', async () => {
    let finish;
    mocks.dispatch.mockImplementation(
      () =>
        new Promise(resolve => {
          finish = resolve;
        })
    );
    const wrapper = mount(HomeActions);
    await wrapper.find('button').trigger('click');
    await wrapper.find('button').trigger('click');
    expect(mocks.dispatch).toHaveBeenCalledTimes(1);
    expect(mocks.push).not.toHaveBeenCalled();
    finish(true);
    await flushPromises();
    expect(mocks.push).toHaveBeenCalledWith({ name: 'messages' });
  });
  it('shows a failure without retrying an uncertain request', async () => {
    mocks.dispatch.mockResolvedValue(false);
    const wrapper = mount(HomeActions);
    await wrapper.find('button').trigger('click');
    await flushPromises();
    expect(wrapper.find('[role="alert"]').exists()).toBe(true);
    expect(mocks.dispatch).toHaveBeenCalledTimes(1);
  });
  it('preserves the restriction on replies to resolved conversations', async () => {
    mocks.getters['conversationAttributes/getConversationParams'] = {
      id: 7,
      status: 'resolved',
    };
    window.chatwootWebChannel.allowMessagesAfterResolved = false;
    const wrapper = mount(HomeActions);
    await wrapper.find('button').trigger('click');
    expect(mocks.dispatch).not.toHaveBeenCalled();
    expect(mocks.push).toHaveBeenCalledWith({ name: 'messages' });
  });
  it('opens a published article without sending or creating a conversation', async () => {
    window.chatwootWebChannel.inclamoWidget = {
      links: [
        {
          id: 'help',
          label: 'Returns',
          kind: 'article',
          url: '/hc/shop/articles/returns',
          enabled: true,
        },
      ],
    };
    const wrapper = mount(HomeActions);
    await wrapper.find('button').trigger('click');
    expect(mocks.dispatch).not.toHaveBeenCalled();
    expect(mocks.push).toHaveBeenCalledWith({
      name: 'article-viewer',
      query: {
        link: expect.stringContaining(
          '/hc/shop/articles/returns?show_plain_layout=true'
        ),
      },
    });
  });
  it('opens HTTPS links without delivering messages, including an uppercase scheme', async () => {
    window.chatwootWebChannel.inclamoWidget = {
      links: [
        {
          id: 'external',
          label: 'Help page',
          kind: 'url',
          url: 'HTTPS://example.test/returns',
          enabled: true,
        },
      ],
    };
    const open = vi.spyOn(window, 'open').mockImplementation(() => null);
    const wrapper = mount(HomeActions);
    await wrapper.find('button').trigger('click');
    expect(open).toHaveBeenCalledWith(
      'https://example.test/returns',
      '_blank',
      'noopener,noreferrer'
    );
    expect(mocks.dispatch).not.toHaveBeenCalled();
    open.mockRestore();
  });
  it("creates the conversation with a starter's persona as the attribute inclamo_persona", async () => {
    window.chatwootWebChannel.inclamoWidget.starters[0].persona =
      'order_status';
    const wrapper = mount(HomeActions);
    await wrapper.find('button').trigger('click');
    await flushPromises();
    expect(mocks.dispatch).toHaveBeenCalledWith(
      'conversation/createConversation',
      {
        message: 'Where is my order?',
        customAttributes: { inclamo_persona: 'order_status' },
      }
    );
    // The visitor sees the starter only, never the persona.
    expect(wrapper.text()).not.toContain('order_status');
  });
  it('sets no persona in a conversation that exists, nor one that is not a slug', async () => {
    window.chatwootWebChannel.inclamoWidget.starters[0].persona =
      'order_status';
    mocks.getters['conversationAttributes/getConversationParams'] = { id: 7 };
    await mount(HomeActions).find('button').trigger('click');
    expect(mocks.dispatch).toHaveBeenCalledWith('conversation/sendMessage', {
      content: 'Where is my order?',
    });

    mocks.getters['conversationAttributes/getConversationParams'] = {};
    window.chatwootWebChannel.inclamoWidget.starters[0].persona =
      'Order Status';
    await mount(HomeActions).find('button').trigger('click');
    expect(mocks.dispatch).toHaveBeenLastCalledWith(
      'conversation/createConversation',
      { message: 'Where is my order?' }
    );
  });
  it('hands the persona to the pre-chat form with the message', async () => {
    window.chatwootWebChannel.preChatFormEnabled = true;
    window.chatwootWebChannel.inclamoWidget.starters[0].persona =
      'order_status';
    await mount(HomeActions).find('button').trigger('click');
    expect(mocks.dispatch).not.toHaveBeenCalled();
    expect(takeStarter()).toBe('Where is my order?');
    expect(takeStarterPersona()).toBe('order_status');
    expect(takeStarterPersona()).toBe(null);
  });
  it('shows at most three starters, in their order', () => {
    window.chatwootWebChannel.inclamoWidget.starters = ['a', 'b', 'c', 'd'].map(
      id => ({ id, label: `Starter ${id}`, message: id, enabled: true })
    );
    expect(
      mount(HomeActions)
        .findAll('button')
        .map(button => button.text())
    ).toEqual(['Starter a', 'Starter b', 'Starter c']);
  });
  it('shows no voice button and loads no voice part while voice is off', async () => {
    window.chatwootWebChannel.inclamoWidget = { voice: false, starters: [] };
    expect(mount(HomeActions).html()).toBe('<!--v-if-->');
    window.chatwootWebChannel.inclamoWidget.voice = 'true';
    expect(mount(HomeActions).find('.inclamo-voice-button').exists()).toBe(
      false
    );
    expect(mocks.panelLoaded).toBe(false);
  });
  it('shows the voice button above the intents and loads the voice part only on the press', async () => {
    window.chatwootWebChannel.inclamoWidget.voice = true;
    const wrapper = mount(HomeActions);
    const buttons = wrapper.findAll('button');
    expect(buttons[0].attributes('aria-label')).toBe('Talk to us');
    expect(buttons[0].find('.voice-title').text()).toBe('Talk to us');
    expect(buttons[0].find('.voice-hint').text()).toBe(
      'Voice call with our AI agent'
    );
    expect(buttons[0].find('.voice-mic svg').exists()).toBe(true);
    expect(buttons[1].text()).toBe('Order');
    await flushPromises();
    expect(mocks.panelLoaded).toBe(false);
    await buttons[0].trigger('click');
    await flushPromises();
    expect(mocks.panelLoaded).toBe(true);
    expect(wrapper.find('.fake-voice-panel').exists()).toBe(true);
    expect(wrapper.find('.inclamo-voice-button').exists()).toBe(false);
    expect(mocks.dispatch).not.toHaveBeenCalled();
    await wrapper.find('.fake-voice-panel button').trigger('click');
    expect(wrapper.find('.fake-voice-panel').exists()).toBe(false);
    expect(wrapper.find('.inclamo-voice-button').exists()).toBe(true);
  });
  it('shows no voice button where no site frames the widget, and the rest as ever', () => {
    IFrameHelper.isIFrame.mockReturnValue(false);
    window.chatwootWebChannel.inclamoWidget.voice = true;
    const wrapper = mount(HomeActions);
    expect(wrapper.find('.inclamo-voice-button').exists()).toBe(false);
    expect(wrapper.findAll('button').map(button => button.text())).toEqual([
      'Order',
    ]);
  });
  it('shows the voice button with no intents or links', () => {
    window.chatwootWebChannel.inclamoWidget = { voice: true };
    const wrapper = mount(HomeActions);
    expect(
      wrapper.findAll('button').map(button => button.attributes('aria-label'))
    ).toEqual(['Talk to us']);
  });
  it("says its voice words in the widget's language, and in English where the overlay has none", () => {
    window.chatwootWebChannel.inclamoWidget = { voice: true };
    i18n.global.locale.value = 'uk';
    const ukrainian = mount(HomeActions).find('.inclamo-voice-button');
    expect(ukrainian.find('.voice-title').text()).toBe('Поговорити голосом');
    expect(ukrainian.find('.voice-hint').text()).toBe(
      'Голосовий дзвінок із ШІ-агентом'
    );
    i18n.global.locale.value = 'pt_BR';
    const fallback = mount(HomeActions).find('.inclamo-voice-button');
    expect(fallback.find('.voice-title').text()).toBe('Talk to us');
    expect(fallback.find('.voice-hint').text()).toBe(
      'Voice call with our AI agent'
    );
  });
  it('names an automated assistant on the site of an account without a store', () => {
    window.chatwootWebChannel.inclamoWidget = { voice: true };
    window.chatwootWebChannel.withoutStore = true;
    const hint = () => mount(HomeActions).find('.voice-hint').text();
    expect(hint()).toBe('Voice call with our automated assistant');
    i18n.global.locale.value = 'uk';
    expect(hint()).toBe('Голосовий дзвінок з автоматичним помічником');
  });
  it('in the editor preview, tells the editor and loads nothing', async () => {
    window.inclamoWidgetPreview = true;
    window.chatwootWebChannel.inclamoWidget = { voice: true };
    const told = vi.fn();
    window.addEventListener('inclamo-preview-voice', told);
    const wrapper = mount(HomeActions);
    await wrapper.find('.inclamo-voice-button').trigger('click');
    await flushPromises();
    expect(told).toHaveBeenCalledTimes(1);
    expect(wrapper.find('.fake-voice-panel').exists()).toBe(false);
    window.removeEventListener('inclamo-preview-voice', told);
  });
});
