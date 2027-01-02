import { mount } from '@vue/test-utils';
import { vi, describe, it, expect, beforeEach, afterEach } from 'vitest';
import { nextTick } from 'vue';
import { createI18n } from 'vue-i18n';
import { IFrameHelper } from 'widget/helpers/utils';
import LinkNotice from '../LinkNotice.vue';
import en from '../locale/en.json';
import uk from '../locale/uk.json';

const i18n = createI18n({
  legacy: false,
  locale: 'en',
  fallbackLocale: 'en',
  messages: {},
  missingWarn: false,
  fallbackWarn: false,
});
const FACTS = {
  ai: true,
  handled_by: 'Inclamo',
  cookie: true,
  privacy_urls: {
    en: 'https://example.test/privacy',
    uk: 'https://example.test/uk/privacy',
  },
};
const open = (facts = {}) => {
  window.chatwootWebChannel = {
    linkNotice: facts && { ...FACTS, ...facts },
  };
  return mount(LinkNotice, { global: { plugins: [i18n] } });
};
const said = wrapper => wrapper.text().replace(/\s+/g, ' ');

describe('The notice of a chat opened by its link', () => {
  beforeEach(() => {
    i18n.global.locale.value = 'en';
    vi.spyOn(IFrameHelper, 'isIFrame').mockReturnValue(false);
  });
  afterEach(() => {
    vi.restoreAllMocks();
    delete window.ReactNativeWebView;
  });

  it('says that an AI answers, who handles the messages and that a cookie finds the conversation again', () => {
    const notice = open();

    expect(said(notice)).toBe(
      'An AI answers in this chat. Inclamo processes your messages for this business, and a cookie lets this browser find your conversation again. Privacy policy'
    );
    expect(notice.attributes('role')).toBe('note');
    expect(notice.find('a').attributes()).toMatchObject({
      href: FACTS.privacy_urls.en,
      target: '_blank',
      rel: 'noopener noreferrer',
    });
  });

  it('leaves out what does not hold for the chat: no AI, no cookie, no privacy page', () => {
    const notice = open({ ai: false, cookie: false, privacy_urls: {} });

    expect(said(notice)).toBe(
      'Inclamo processes your messages for this business.'
    );
    expect(notice.find('a').exists()).toBe(false);
  });

  it("speaks the chat's language, and English where it has no words in it", async () => {
    const notice = open({ handled_by: 'Acme' });
    i18n.global.locale.value = 'uk';
    await nextTick();
    expect(said(notice)).toBe(
      [
        uk.INCLAMO_LINK_NOTICE.AI,
        uk.INCLAMO_LINK_NOTICE.MESSAGES_AND_COOKIE.replace('{name}', 'Acme'),
        uk.INCLAMO_LINK_NOTICE.PRIVACY,
      ].join(' ')
    );
    expect(notice.find('a').attributes('href')).toBe(FACTS.privacy_urls.uk);

    i18n.global.locale.value = 'fr';
    await nextTick();
    expect(said(notice)).toContain(en.INCLAMO_LINK_NOTICE.AI);
    expect(notice.find('a').attributes('href')).toBe(FACTS.privacy_urls.en);
  });

  it('is not in a frame, or where the helpdesk gives no facts', () => {
    expect(open(null).find('p').exists()).toBe(false);

    IFrameHelper.isIFrame.mockReturnValue(true);
    expect(open().find('p').exists()).toBe(false);
  });

  it('is there in an app that opens the link in a web view of its own', () => {
    window.ReactNativeWebView = {};

    expect(said(open())).toContain(en.INCLAMO_LINK_NOTICE.AI);
  });
});
