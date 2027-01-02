import { mount } from '@vue/test-utils';
import { afterEach, describe, it, expect, vi } from 'vitest';
import { setLanguage } from '../i18n';
import HomeEditor from '../website-widget/HomeEditor.vue';

// The voice switch of the website widget's Home screen tab.
const editor = (voice, on = false) =>
  mount(HomeEditor, {
    props: {
      saved: { articles: [], portals: [], voice },
      draft: {
        settings: { starters: [], links: [], voice: on },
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

// Why visitors see no button while the AI service can take no calls.
describe('Voice that is off, in the website widget editor', () => {
  const USED =
    "This month's voice minutes are used up. Visitors see the button again on February 1.";
  const NOT_AVAILABLE =
    'Voice is not available now, so visitors do not see the button.';
  const until = '2027-02-01T00:00:00Z';

  // The line under the switch, or nothing.
  const said = (off, on = true) => {
    const line = editor({ rollout: true, connected: true, off }, on).find(
      '.widget-voice-switch + .widget-empty'
    );
    return line.exists() ? line.text() : null;
  };

  afterEach(() => {
    setLanguage('en');
    vi.restoreAllMocks();
  });

  it("names the day the button is back when the month's minutes are used", () => {
    expect(said({ until, reason: 'allowance_used' })).toBe(USED);
    setLanguage('uk');
    expect(said({ until, reason: 'allowance_used' })).toBe(
      'Хвилини голосу на цей місяць використано. Відвідувачі знову побачать кнопку 1 лютого.'
    );
  });

  it('names that day in UTC, as the month of the minutes begins, wherever the reader is', () => {
    const inZone = Date.prototype.toLocaleDateString;
    ['America/New_York', 'Asia/Tokyo'].forEach(timeZone => {
      vi.spyOn(Date.prototype, 'toLocaleDateString').mockImplementation(
        function readerIn(language, options) {
          return inZone.call(this, language, { timeZone, ...options });
        }
      );
      expect(
        ['2027-02-01T00:00:00Z', '2027-02-01T20:00:00Z'].map(moment =>
          said({ until: moment, reason: 'allowance_used' })
        )
      ).toEqual(Array(2).fill(USED));
    });
  });

  it('says that voice is not available for every other reason, and without a moment', () => {
    const others = [
      { until: null, reason: 'allowance_used' },
      { until, reason: 'paused' },
      { until: null, reason: 'paused' },
      { until, reason: 'refused' },
      { until: null, reason: 'other' },
    ];
    const lines = () => others.map(off => said(off));
    expect(lines()).toEqual(others.map(() => NOT_AVAILABLE));
    setLanguage('uk');
    expect(lines()).toEqual(
      others.map(
        () => 'Голос зараз недоступний, тому відвідувачі не бачать кнопки.'
      )
    );
  });

  it('says nothing while voice is available, or while the switch is off', () => {
    expect(said(undefined)).toBe(null);
    expect(said({ until, reason: 'allowance_used' }, false)).toBe(null);
    expect(said({ until: null, reason: 'paused' }, false)).toBe(null);
  });

  it('leaves the switch as the administrator set it', async () => {
    const wrapper = editor({
      rollout: true,
      connected: true,
      off: { until, reason: 'allowance_used' },
    });
    const control = wrapper.find('.widget-voice-switch input');
    expect(control.attributes('disabled')).toBeUndefined();
    await control.setValue(true);
    expect(wrapper.props('draft').settings.voice).toBe(true);
    expect(wrapper.text()).toContain(USED);
  });

  it('is not shown for an account outside the rollout, nor where the AI agent does not answer', () => {
    const off = { until, reason: 'allowance_used' };
    const outside = editor({ rollout: false, connected: true, off }, true);
    expect(outside.text()).not.toContain(USED);
    const unanswered = editor({ rollout: true, connected: false, off }, true);
    expect(unanswered.text()).not.toContain(USED);
    expect(unanswered.text()).toContain(
      'The AI agent does not answer in this website'
    );
  });
});
