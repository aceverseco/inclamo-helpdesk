// Public questions and reviews: the list, one entry, and an answer everybody will
// read.
import { ref } from 'vue';
import { setLanguage } from '../i18n';
import { flush } from './helpers';
import { allById, byId, later, teachDialog } from './publicationHelpers';
import { answered, opened, page, question, refused, said, shop, shopReview, showPage, startHelpdesk } from './publicTextHelpers';

const { getters, account } = vi.hoisted(() => ({ getters: {}, account: {} }));
vi.mock('dashboard/composables/store', () => ({ useMapGetter: name => getters[name], useStore: () => ({}) }));
vi.mock('dashboard/composables/useAccount', () => ({ useAccount: () => ({ accountId: account.id }) }));

const NOTICE = 'Everybody will see this answer on Rozetka, under "Brass lamp". You cannot change or remove it from here. Rozetka checks it first.';

let helpdesk;
let wrapper;

const show = async () => {
  wrapper = await showPage();
};
const cards = () => allById(wrapper, 'public-entry');
const ids = () => cards().map(card => Number(card.attributes('data-entry')));
const lastQuestion = () => helpdesk.list.mock.calls.at(-1)[0];
const press = async id => {
  byId(wrapper, id).element.click();
  await flush();
};
const write = async text => {
  await byId(wrapper, 'public-answer').setValue(text);
};
const texts = () => allById(wrapper, 'public-text').map(one => one.text());

beforeEach(() => {
  Object.assign(getters, { getCurrentRole: ref('agent'), 'accounts/isRTL': ref(false) });
  account.id = ref(1);
  teachDialog();
  helpdesk = startHelpdesk();
  helpdesk.list.mockResolvedValue(page([question(1), question(2)]));
  helpdesk.entry.mockImplementation(async id => ({ data: opened(question(id), [said(10 + id)]) }));
});
afterEach(() => {
  vi.useRealTimers();
  wrapper.unmount();
  setLanguage('en');
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

describe('the list of questions and reviews', () => {
  it('begins with what waits for an answer, in the order the helpdesk gives, and opens the first', async () => {
    await show();

    expect(lastQuestion()).toEqual({ waiting: true });
    expect(ids()).toEqual([1, 2]);
    expect(byId(wrapper, 'public-waiting').attributes('aria-pressed')).toBe('true');
    expect(byId(wrapper, 'public-waiting-count').text()).toBe('2');
    expect(byId(wrapper, 'public-detail').attributes('data-entry')).toBe('1');
  });

  it('says of each what it is, about what, what was said and how the answer stands', async () => {
    helpdesk.list.mockResolvedValue(
      page([
        question(1),
        question(2, { kind: 'product_review', text: null, details: { mark: 4, shortcomings: 'Heavy  box' }, waits: false, answer_state: 'blocked' }),
        shopReview(3, { text: null, waits: false, author_name: null }),
      ])
    );
    await show();

    expect(cards()[0].text()).toMatch(/Pat Example.*Question 1.*Question.*· Brass lamp/s);
    expect(cards()[0].find('[data-testid="public-waits"]').attributes('aria-label')).toBe('Waiting for an answer');
    expect(cards()[1].text()).toMatch(/Heavy box.*Product review.*Blocked by Rozetka/s);
    expect(cards()[2].text()).toMatch(/Name not shown.*No text.*Shop review.*· Example Shop/s);
  });

  it('asks for one kind, one shop, or everything', async () => {
    helpdesk.list.mockResolvedValue(page([question(1)], { shops: [shop(), shop({ id: 8, name: 'Second Shop' })] }));
    await show();

    await press('public-kind-shop_review');
    expect(lastQuestion()).toEqual({ waiting: true, kind: 'shop_review' });
    await byId(wrapper, 'public-shop').setValue('8');
    await flush();
    expect(lastQuestion()).toEqual({ waiting: true, kind: 'shop_review', shop: '8' });
    helpdesk.list.mockResolvedValue(page([], { shops: [shop(), shop({ id: 8 })] }));
    await press('public-waiting');
    expect(byId(wrapper, 'public-empty').text()).toContain('Nothing matches these filters.');
    await press('public-show-all');
    expect(lastQuestion()).toEqual({});
    expect(byId(wrapper, 'public-empty').text()).toBe('There are no questions or reviews yet. New ones appear here within a quarter of an hour.');
  });

  it('goes on page by page, and drops an answer to an earlier question', async () => {
    helpdesk.list.mockResolvedValueOnce(page([question(1)], { next: 'there' }));
    await show();
    helpdesk.list.mockResolvedValueOnce(page([question(1), question(5)]));
    await press('public-more');
    expect(lastQuestion()).toEqual({ waiting: true, cursor: 'there' });
    expect(ids()).toEqual([1, 5]);

    const slow = later();
    helpdesk.list.mockReturnValueOnce(slow.promise);
    await press('public-kind-question');
    helpdesk.list.mockResolvedValueOnce(page([shopReview(9)]));
    await press('public-kind-shop_review');
    slow.resolve(page([question(3)]));
    await flush();
    expect(ids()).toEqual([9]);
  });

  it('says when it could not be read, and reads it again', async () => {
    helpdesk.list.mockRejectedValueOnce(new Error('offline'));
    await show();
    expect(byId(wrapper, 'public-list-failed').text()).toContain('The questions and reviews could not be loaded.');

    byId(wrapper, 'public-list-failed').find('button').element.click();
    await flush();
    expect(ids()).toEqual([1, 2]);
  });

  it.each([
    ['en', 'The key of "Example Shop" may not read questions and reviews. Make a key of a role that works with products and reviews.'],
    ['uk', 'Ключ магазину «Example Shop» не має доступу до питань і відгуків. Створіть ключ ролі, яка працює з товарами й відгуками.'],
  ])('names the shop whose key lacks the right (%s)', async (language, words) => {
    setLanguage(language);
    const without = shop({ right_missing: true, problems: [{ problem: 'right_missing', problem_at: null, lists: ['questions', 'reviews'] }] });
    helpdesk.list.mockResolvedValue(page([], { shops: [without, shop({ id: 8, name: 'Gone', status: 'disconnected' })] }));
    await show();

    expect(allById(wrapper, 'public-shop-problem')).toHaveLength(1);
    expect(byId(wrapper, 'public-shop-problem').text()).toContain(words);
    expect(wrapper.find('[data-route="inclamo_marketplaces"]').exists()).toBe(false);
    getters.getCurrentRole.value = 'administrator';
    await flush();
    expect(wrapper.find('[data-route="inclamo_marketplaces"]').exists()).toBe(true);
  });

  it.each([
    ['en', ['questions', 'reviews'], /^Rozetka has not given all the questions and reviews of "Example Shop" since .*2026.*\. We keep trying, and what is missing will come in afterwards\.$/],
    ['en', ['reviews'], /^Rozetka has not given all the shop reviews of "Example Shop" since /],
    ['en', ['questions'], /^Rozetka has not given all the questions and product reviews of "Example Shop" since /],
    ['uk', ['questions', 'reviews'], /^«Example Shop»: з .*2026.* Rozetka не надає всіх питань і відгуків\. Пробуємо далі, решта надійде пізніше\.$/],
    ['uk', ['reviews'], /^«Example Shop»: з .*2026.* Rozetka не надає всіх відгуків про магазин\./],
  ])('says since when the platform does not give the lists, and which of them (%s, %s)', async (language, lists, words) => {
    setLanguage(language);
    getters.getCurrentRole.value = 'administrator';
    helpdesk.list.mockResolvedValue(page([], { shops: [shop({ problems: [{ problem: 'no_answer', problem_at: '2026-12-01T09:00:00Z', lists }] })] }));
    await show();

    expect(allById(wrapper, 'public-shop-problem')).toHaveLength(1);
    // Nobody can do anything about it, so nobody is sent anywhere.
    expect(byId(wrapper, 'public-shop-problem').text()).toMatch(words);
  });

  it('says both where the lists of one shop do not come for different reasons, and sends nobody anywhere for the one', async () => {
    const problems = [
      { problem: 'right_missing', problem_at: '2026-12-01T09:00:00Z', lists: ['reviews'] },
      { problem: 'no_answer', problem_at: '2026-12-02T09:00:00Z', lists: ['questions'] },
    ];
    helpdesk.list.mockResolvedValue(page([], { shops: [shop({ right_missing: true, problems })] }));
    await show();

    const told = allById(wrapper, 'public-shop-problem');
    expect(told.map(one => one.attributes('data-problem'))).toEqual(['right_missing', 'no_answer']);
    expect(told[0].text()).toContain('may not read');
    expect(told[0].text()).toContain('Ask an administrator to do it.');
    expect(told[1].text()).toMatch(/^Rozetka has not given all the questions and product reviews of "Example Shop" since .*afterwards\.$/);
  });

  it('says it too where something failed in the helpdesk itself, also by a name this page does not know', async () => {
    const troubled = ['other', 'something_new'].map((problem, n) => shop({ id: 7 + n, problems: [{ problem, problem_at: null, lists: ['questions'] }] }));
    helpdesk.list.mockResolvedValue(page([], { shops: troubled }));
    await show();

    const said = 'Some questions and product reviews of "Example Shop" may not have come in. Look for them on Rozetka.';
    expect(allById(wrapper, 'public-shop-problem').map(one => one.text())).toEqual([said, said]);
  });

  it.each([
    ['key_refused', 'Rozetka no longer accepts the key of "Example Shop", so new questions and reviews do not come in.', 'більше не приймає ключ'],
    ['connected_elsewhere', '"Example Shop" is already connected on this installation, so new questions and reviews do not come in here.', 'уже підключено в цій системі'],
  ])('says why a shop was stopped, and does not blame a good key: %s', async (problem, english, ukrainian) => {
    helpdesk.list.mockResolvedValue(page([], { shops: [shop({ status: 'refused', problems: [{ problem, problem_at: null, lists: [] }] })] }));
    await show();

    expect(allById(wrapper, 'public-shop-problem')).toHaveLength(1);
    expect(byId(wrapper, 'public-shop-problem').text()).toContain(english);
    expect(byId(wrapper, 'public-shop-problem').text()).toContain('Ask an administrator to do it.');
    setLanguage('uk');
    await flush();
    expect(byId(wrapper, 'public-shop-problem').text()).toContain(ukrainian);
  });

  it.each([
    ['one connected shop whose lists come', [{}, { id: 8, status: 'disconnected' }], 'There are no questions or reviews yet. New ones appear here within a quarter of an hour.'],
    ['a shop whose lists do not come', [{ problems: [{ problem: 'no_answer', problem_at: null, lists: ['reviews'] }] }], 'There are no questions or reviews yet.'],
    ['a disconnected shop', [{ status: 'disconnected' }], 'There are no questions or reviews. No shop is connected now, so new ones do not come in.'],
    ['a stopped shop', [{ status: 'refused', problems: [{ problem: 'key_refused', problem_at: null, lists: [] }] }], 'There are no questions or reviews. No shop is connected now, so new ones do not come in.'],
  ])('promises new ones only where they can come: %s', async (_, shops, words) => {
    helpdesk.list.mockResolvedValue(page([], { shops: shops.map(shop) }));
    await show();
    await press('public-show-all');

    expect(byId(wrapper, 'public-empty').text()).toBe(words);
  });

  it('follows the helpdesk without moving what the person looks at', async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    await show();
    await write('Yes, it');
    helpdesk.list.mockResolvedValue(page([question(3), question(1), question(2)]));
    helpdesk.entry.mockResolvedValue({ data: opened(question(1), [said(11), said(12, { text: 'And how high?' })]) });
    await vi.advanceTimersByTimeAsync(15_000);

    expect(ids()).toEqual([3, 1, 2]);
    expect(texts().at(-1)).toContain('And how high?');
    expect(byId(wrapper, 'public-answer').element.value).toBe('Yes, it');
  });
});

describe('one question or review', () => {
  it('shows its texts in order, with who wrote each and what became of an answer', async () => {
    helpdesk.entry.mockResolvedValue({
      data: opened(question(1), [
        said(1),
        answered(2, { here: false, author_name: null, state: 'published' }),
        said(3, { text: null, erased: true, author_name: null }),
        answered(4, { state: 'blocked', reason: 'A link' }),
        answered(5, { author_name: null, state: 'blocked', reason: 'gone' }),
        answered(6, { state: 'refused', reason: 'gone' }),
      ]),
    });
    await show();

    const [first, cabinet, erased, blocked, vanished, lost] = texts();
    expect(first).toMatch(/Pat Example.*Text 1/s);
    expect(cabinet).toMatch(/Shop, in the Rozetka cabinet.*Answer 2.*Published/s);
    expect(erased).toContain("Erased at the author's request.");
    expect(blocked).toMatch(/Mary Example, for the shop.*Blocked by Rozetka · Rozetka says: A link/s);
    expect(vanished).toMatch(/Shop, from the helpdesk.*Rozetka no longer shows it\./s);
    expect(lost).toMatch(/Did not arrive · The text it answers is no longer on Rozetka\./s);
    expect(byId(wrapper, 'public-title').find('a').attributes()).toMatchObject({ href: 'https://rozetka.com.ua/ua/501/p501/', rel: 'noopener noreferrer nofollow' });
  });

  it('shows what a review has beside its words', async () => {
    const votes = { convenience: 'excellent', delivery: 'worst' };
    helpdesk.entry.mockResolvedValue({ data: opened(shopReview(1), [said(1, { details: { mark: 4, advantages: 'Bright', shortcomings: 'Heavy', pictures: 2, opinion: 'dislike', votes } })]) });
    await show();

    expect(texts()[0]).toMatch(/Mark: 4 of 5.*Did not like the shop.*Text 1.*Advantages.*Bright.*Shortcomings.*Heavy.*Price and stock.*excellent.*Delivery.*very bad.*Pictures: 2\. See them on Rozetka\./s);
  });

  it.each([
    ['unpublished', 'Rozetka has not published it', 'Rozetka ще не опублікувала'],
    ['no_text', 'This review has no text', 'У відгуку немає тексту'],
    ['answered', 'It already has an answer', 'Відповідь уже є'],
    ['cabinet', 'Change this answer in the Rozetka cabinet.', 'Змініть цю відповідь у кабінеті Rozetka.'],
    ['unconfirmed', 'Rozetka did not confirm this answer. We are checking whether it arrived. Do not send it again.', 'Rozetka не підтвердила цю відповідь. Перевіряємо, чи вона надійшла. Не надсилайте її вдруге.'],
    ['not_connected', 'The shop is not connected', 'Магазин не підключено'],
  ])('says why it has no field for an answer: %s', async (problem, english, ukrainian) => {
    helpdesk.entry.mockResolvedValue({ data: opened(question(1), [said(1)], { problem }) });
    await show();
    expect(byId(wrapper, 'public-not-answerable').text()).toBe(english);
    expect(byId(wrapper, 'public-answer').exists()).toBe(false);

    setLanguage('uk');
    await flush();
    expect(byId(wrapper, 'public-not-answerable').text()).toBe(ukrainian);
  });

  it('stays to be read when it is no longer the member’s', async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    await show();
    helpdesk.entry.mockRejectedValue(refused(404, 'not_found'));
    await vi.advanceTimersByTimeAsync(15_000);

    expect(texts()).toHaveLength(1);
    expect(byId(wrapper, 'public-detail').text()).toContain('This text is no longer available to you.');
    expect(byId(wrapper, 'public-answer').exists()).toBe(false);
  });
});

describe('a public answer', () => {
  const agree = async () => {
    await press('public-publish');
    await press('comment-confirm-yes');
  };

  it('says before it leaves that everybody will see it and where, beside the field and once more', async () => {
    await show();
    expect(byId(wrapper, 'public-notice').text()).toBe(NOTICE);
    expect(byId(wrapper, 'public-reminder').text()).toBe("Rozetka does not allow advertising, contacts, links, people's names or your shop's name.");
    await write('Yes, it is.');
    await press('public-publish');

    expect(byId(wrapper, 'comment-confirm').text()).toMatch(/Publish this answer\?.*Yes, it is\..*Everybody will see this answer on Rozetka/s);
    await press('comment-confirm-no');
    expect(helpdesk.answer).not.toHaveBeenCalled();
    expect(byId(wrapper, 'public-answer').element.value).toBe('Yes, it is.');
  });

  it('says so in Ukrainian, of a review of the shop with its name', async () => {
    setLanguage('uk');
    helpdesk.entry.mockResolvedValue({ data: opened(shopReview(1), [said(1)]) });
    await show();

    expect(byId(wrapper, 'public-notice').text()).toBe('Цю відповідь побачать усі на Rozetka, під «Example Shop». Змінити чи видалити її звідси не можна. Спершу її перевірить Rozetka.');
    expect(byId(wrapper, 'public-reminder').text()).toBe('Rozetka не дозволяє рекламу, контакти, посилання, імена людей і назву вашого магазину.');
    expect(byId(wrapper, 'public-publish').text()).toBe('Опублікувати відповідь');
  });

  it('leaves once with what was on screen, and is shown as the helpdesk has it', async () => {
    const taken = later();
    helpdesk.answer.mockReturnValue(taken.promise);
    await show();
    await write('  Yes, it is. ');
    await agree();
    await press('public-publish');
    expect(byId(wrapper, 'public-publish').text()).toBe('Publishing…');
    taken.resolve({ data: { entry: opened(question(1, { waits: false, answer_state: 'in_review' }), [said(11), answered(12)]) } });
    await flush();

    expect(helpdesk.answer).toHaveBeenCalledTimes(1);
    expect(helpdesk.answer).toHaveBeenCalledWith(1, { operation_id: expect.any(String), text: 'Yes, it is.', seen: '11 published' });
    expect(texts().at(-1)).toMatch(/Mary Example, for the shop.*Answer 12.*In review/s);
    expect(byId(wrapper, 'public-answer').element.value).toBe('');
    expect(byId(wrapper, 'public-detail-waits').exists()).toBe(false);
  });

  it('keeps the text after a refusal, and says why until the person writes on', async () => {
    helpdesk.answer.mockRejectedValue(refused(422, 'text_link'));
    await show();
    await write('See https://example.com');
    await agree();

    expect(byId(wrapper, 'public-problem').text()).toBe('Said by the helpdesk: text_link');
    expect(byId(wrapper, 'public-answer').element.value).toBe('See https://example.com');
    await write('See the page');
    expect(byId(wrapper, 'public-problem').exists()).toBe(false);
  });

  it('shows what was written meanwhile, keeps the text, and sends it when the person agrees again', async () => {
    const newer = opened(question(1), [said(11), answered(14, { text: 'It is', state: 'published' })]);
    helpdesk.answer.mockRejectedValueOnce(refused(409, 'changed', { entry: newer }));
    await show();
    await write('Yes');
    await agree();

    expect(texts().at(-1)).toContain('It is');
    expect(byId(wrapper, 'public-problem').text()).toBe('Said by the helpdesk: changed');
    expect(byId(wrapper, 'public-answer').element.value).toBe('Yes');

    helpdesk.answer.mockResolvedValueOnce({ data: { entry: newer } });
    await agree();
    const [first, second] = helpdesk.answer.mock.calls.map(([, sent]) => sent);
    expect(second).toMatchObject({ text: 'Yes', seen: '11 published, 14 published' });
    expect(second.operation_id).not.toBe(first.operation_id);
  });

  it('is the same press when nobody has answered to the first one', async () => {
    helpdesk.answer.mockRejectedValueOnce(new Error('offline'));
    helpdesk.answer.mockRejectedValueOnce({ response: { status: 502, data: '' } });
    helpdesk.answer.mockResolvedValueOnce({ data: { entry: opened(question(1), [said(11), answered(12)]) } });
    await show();
    await write('Yes');
    await agree();
    expect(byId(wrapper, 'public-problem').text()).toBe('The helpdesk did not answer. Press the button again: the same answer is published only once.');
    await agree();
    await agree();

    const presses = helpdesk.answer.mock.calls.map(([, sent]) => sent.operation_id);
    expect(presses).toHaveLength(3);
    expect(new Set(presses).size).toBe(1);
  });

  it('is still not published when the refusal of the first press was lost, and another press then is a new one', async () => {
    helpdesk.answer.mockRejectedValueOnce(new Error('offline'));
    helpdesk.answer.mockRejectedValue(refused(422, 'refused'));
    await show();
    await write('Yes');
    await agree();
    await agree();
    expect(byId(wrapper, 'public-problem').text()).toBe('Said by the helpdesk: refused');
    expect(byId(wrapper, 'public-answer').element.value).toBe('Yes');
    await agree();

    const [first, second, third] = helpdesk.answer.mock.calls.map(([, sent]) => sent.operation_id);
    expect(second).toBe(first);
    expect(third).not.toBe(first);
  });

  it('is kept with its question while the person looks at another one', async () => {
    await show();
    await write('Yes');
    cards()[1].element.click();
    await flush();
    expect(byId(wrapper, 'public-answer').element.value).toBe('');
    cards()[0].element.click();
    await flush();

    expect(byId(wrapper, 'public-answer').element.value).toBe('Yes');
  });

  describe('while the person looks at another entry', () => {
    const turnTo = async number => {
      cards()[number - 1].element.click();
      await flush();
    };
    const leaves = () => {
      const leaving = new Event('beforeunload', { cancelable: true });
      window.dispatchEvent(leaving);
      return !leaving.defaultPrevented;
    };
    // Published, and not answered yet, with the second entry open.
    const publishAndTurnAway = async () => {
      const answer = later();
      helpdesk.answer.mockReturnValueOnce(answer.promise);
      await show();
      await write('Yes, it is.');
      await agree();
      await turnTo(2);
      return answer;
    };

    it('leaves nothing to publish a second time once it is there', async () => {
      const taken = await publishAndTurnAway();
      const after = opened(question(1, { waits: false, answer_state: 'in_review' }), [said(11), answered(12, { text: 'Yes, it is.' })]);
      helpdesk.entry.mockImplementation(async id => ({ data: id === 1 ? after : opened(question(id), [said(10 + id)]) }));
      taken.resolve({ data: { entry: after } });
      await flush();
      expect(byId(wrapper, 'public-detail').attributes('data-entry')).toBe('2');
      await turnTo(1);

      expect(texts().at(-1)).toMatch(/Yes, it is\..*In review/s);
      expect(byId(wrapper, 'public-answer').element.value).toBe('');
      expect(leaves()).toBe(true);
    });

    it('is still under way for whoever comes back before its end', async () => {
      const taken = await publishAndTurnAway();
      expect(leaves()).toBe(false);
      await write('Of the other one');
      await turnTo(1);

      expect(byId(wrapper, 'public-publish').text()).toBe('Publishing…');
      expect(byId(wrapper, 'public-answer').attributes('readonly')).toBeDefined();
      await press('public-publish');
      expect(byId(wrapper, 'comment-confirm').exists()).toBe(false);
      taken.resolve({ data: { entry: opened(question(1), [said(11), answered(12)]) } });
      await flush();
      expect(byId(wrapper, 'public-answer').element.value).toBe('');
      expect(helpdesk.answer).toHaveBeenCalledTimes(1);
      await turnTo(2);
      expect(byId(wrapper, 'public-answer').element.value).toBe('Of the other one');
    });

    // The helpdesk writes an answer down before Rozetka has it, and says of it that
    // nobody knows whether it arrived.
    it('is under way, and not unconfirmed, also when the helpdesk has written it down already', async () => {
      const written = [said(11), answered(12, { text: 'Yes, it is.', state: 'unknown' })];
      const taken = await publishAndTurnAway();
      helpdesk.entry.mockImplementation(async id => ({ data: id === 1 ? opened(question(1), written, { problem: 'unconfirmed' }) : opened(question(id), [said(10 + id)]) }));
      await turnTo(1);

      expect(byId(wrapper, 'public-not-answerable').exists()).toBe(false);
      expect(byId(wrapper, 'public-publish').text()).toBe('Publishing…');
      expect(byId(wrapper, 'public-answer').attributes('readonly')).toBeDefined();
      // Rozetka did not say whether it took it: now that is so.
      taken.resolve({ data: { entry: opened(question(1), written, { problem: 'unconfirmed' }) } });
      await flush();
      expect(byId(wrapper, 'public-not-answerable').text()).toContain('Rozetka did not confirm this answer.');
      expect(byId(wrapper, 'public-answer').exists()).toBe(false);
      expect(leaves()).toBe(true);
    });

    it('is the same press for whoever comes back to one nobody has answered to', async () => {
      const lost = await publishAndTurnAway();
      lost.reject(new Error('offline'));
      await flush();
      expect(byId(wrapper, 'public-problem').exists()).toBe(false);
      await turnTo(1);
      expect(byId(wrapper, 'public-problem').text()).toBe('The helpdesk did not answer. Press the button again: the same answer is published only once.');
      expect(byId(wrapper, 'public-answer').element.value).toBe('Yes, it is.');
      helpdesk.answer.mockResolvedValueOnce({ data: { entry: opened(question(1), [said(11), answered(12)]) } });
      await agree();

      const [first, second] = helpdesk.answer.mock.calls.map(([, sent]) => sent.operation_id);
      expect(second).toBe(first);
    });
  });
});
