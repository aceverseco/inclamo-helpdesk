import { mount } from '@vue/test-utils';
import { describe, it, expect } from 'vitest';
import HomeEditor from '../website-widget/HomeEditor.vue';

// The voice switch of the website widget's Home screen tab.
const editor = voice =>
  mount(HomeEditor, {
    props: {
      saved: { articles: [], portals: [], voice },
      draft: {
        settings: { starters: [], links: [], voice: false },
        native: { name: 'Shop', portal_id: null },
      },
    },
  });

describe('Voice switch of the website widget editor', () => {
  it('is shown above the suggested intents for an account in the rollout, and sets the setting', async () => {
    const wrapper = editor({ rollout: true, connected: true });
    const headings = wrapper.findAll('h3').map(heading => heading.text());
    expect(headings.slice(0, 2)).toEqual(['Voice calls', 'Suggested intents']);
    expect(wrapper.text()).toContain('Show the “Talk to us” button');
    expect(wrapper.text()).not.toContain('does not answer in this website');

    await wrapper.find('.widget-voice-switch input').setValue(true);
    expect(wrapper.props('draft').settings.voice).toBe(true);
  });

  it('says the button stays hidden while the AI agent does not answer in the website', () => {
    const wrapper = editor({ rollout: true, connected: false });
    expect(wrapper.find('.widget-voice-switch input').exists()).toBe(true);
    expect(wrapper.text()).toContain(
      'The AI agent does not answer in this website'
    );
  });

  it('is not shown for an account outside the rollout', () => {
    for (const voice of [{ rollout: false, connected: true }, undefined]) {
      const wrapper = editor(voice);
      expect(wrapper.find('.widget-voice-switch').exists()).toBe(false);
      expect(wrapper.text()).not.toContain('Voice calls');
    }
  });
});
