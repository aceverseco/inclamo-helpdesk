import { mount } from '@vue/test-utils';
import { vi, describe, it, expect, afterEach } from 'vitest';
import { IFrameHelper } from 'widget/helpers/utils';
import store from 'widget/store';
import App from '../../App.vue';

// Where the words above a chat opened by its link stand in the widget's page. What
// they say is in LinkNotice.spec.js.
vi.mock('vue-router', () => ({ useRouter: () => ({ replace: vi.fn() }) }));

const open = ({ framed }) => {
  vi.spyOn(store, 'dispatch').mockResolvedValue();
  vi.spyOn(IFrameHelper, 'isIFrame').mockReturnValue(framed);
  vi.spyOn(IFrameHelper, 'sendMessage').mockReturnValue();
  window.chatwootWebChannel = {
    locale: 'en',
    enabledLanguages: [{ iso_639_1_code: 'en' }],
    linkNotice: { ai: true, handled_by: 'Inclamo', cookie: true },
  };
  return mount(App, {
    global: {
      plugins: [store],
      mocks: { $route: { name: 'home' } },
      components: { RouterView: { template: '<main>The chat</main>' } },
    },
  });
};

describe("The widget's page", () => {
  afterEach(() => vi.restoreAllMocks());

  // Right before it: the style that leaves the chat the rest of the page goes by that.
  it('has the notice right above the chat when its link opens it', () => {
    const page = open({ framed: false });

    expect(page.get('[role="note"]').text()).toContain('Inclamo processes');
    expect(page.get('[role="note"] + main').text()).toBe('The chat');
  });

  it('has the chat alone in a frame', () => {
    const page = open({ framed: true });

    expect(page.get('main').text()).toBe('The chat');
    expect(page.find('[role="note"]').exists()).toBe(false);
  });
});
