import { mount } from '@vue/test-utils';
import { afterEach, beforeEach, describe, it, expect, vi } from 'vitest';
import { setLanguage } from '../i18n';
import en from '../locale/en.json';
import uk from '../locale/uk.json';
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

// Why visitors see no button while the AI service can take no calls. The words
// here are the test's own: the language files hold the product's.
describe('Voice that is off, in the website widget editor', () => {
  const KEYS = ['VOICE_MINUTES_USED', 'VOICE_NOT_AVAILABLE'];
  const words = {
    en: ['MINUTES USED until {date}!', 'NOT AVAILABLE!'],
    uk: ['ХВИЛИНИ до {date}!', 'НЕДОСТУПНО!'],
  };
  const NOT_ANSWERED = en.WEBSITE_WIDGET.VOICE_NOT_CONNECTED;
  const until = '2027-02-01T00:00:00Z';
  const saved = { en: { ...en.WEBSITE_WIDGET }, uk: { ...uk.WEBSITE_WIDGET } };

  function hold(dictionary, texts) {
    KEYS.forEach((key, index) => {
      if (texts) dictionary.WEBSITE_WIDGET[key] = texts[index];
      else delete dictionary.WEBSITE_WIDGET[key];
    });
  }
  // The line under the switch, or nothing.
  const said = off => {
    const line = editor({ rollout: true, connected: true, off }).find(
      '.widget-voice-switch + .widget-empty'
    );
    return line.exists() ? line.text() : null;
  };

  beforeEach(() => {
    hold(en, words.en);
    hold(uk, words.uk);
  });
  afterEach(() => {
    [
      [en, saved.en],
      [uk, saved.uk],
    ].forEach(([dictionary, before]) => {
      hold(dictionary, null);
      Object.assign(dictionary.WEBSITE_WIDGET, before);
    });
    setLanguage('en');
    vi.restoreAllMocks();
  });

  it("names the day the button is back when the month's minutes are used", () => {
    expect(said({ until, reason: 'allowance_used' })).toBe(
      'MINUTES USED until Feb 1, 2027!'
    );
    setLanguage('uk');
    expect(said({ until, reason: 'allowance_used' })).toBe(
      'ХВИЛИНИ до 1 лют. 2027 р.!'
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
      ).toEqual(Array(2).fill('MINUTES USED until Feb 1, 2027!'));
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
    expect(others.map(said)).toEqual(others.map(() => 'NOT AVAILABLE!'));
    setLanguage('uk');
    expect(others.map(said)).toEqual(others.map(() => 'НЕДОСТУПНО!'));
  });

  it('says nothing while voice is available', () => {
    expect(said(undefined)).toBe(null);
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
    expect(wrapper.text()).toContain('MINUTES USED');
  });

  it('is not shown for an account outside the rollout, nor where the AI agent does not answer', () => {
    const off = { until, reason: 'allowance_used' };
    const outside = editor({ rollout: false, connected: true, off });
    expect(outside.text()).not.toContain('MINUTES USED');
    const unanswered = editor({ rollout: true, connected: false, off });
    expect(unanswered.text()).not.toContain('MINUTES USED');
    expect(unanswered.text()).toContain(NOT_ANSWERED);
  });

  it('shows nothing in the place of words the language files do not hold', () => {
    hold(en, null);
    hold(uk, null);
    ['en', 'uk'].forEach(language => {
      setLanguage(language);
      expect(said({ until, reason: 'allowance_used' })).toBe(null);
      expect(said({ until: null, reason: 'paused' })).toBe(null);
    });
  });
});
