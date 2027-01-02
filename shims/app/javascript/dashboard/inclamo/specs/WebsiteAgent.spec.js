import { mount } from '@vue/test-utils';
import WebsiteAgent from '../components/WebsiteAgent.vue';
import InclamoAPI from '../api';
import { setLanguage } from '../i18n';
import { stubs, flush } from './helpers';

vi.mock('../api', () => ({
  default: { moveSite: vi.fn(), openHelpCenter: vi.fn(), connectWebsiteAgent: vi.fn() },
}));

// The facts of an account whose 12 articles the agent answers from.
const facts = (overrides = {}) => ({
  status: 'answers',
  paused_until: null,
  paused_by: null,
  allowance: null,
  site: 'example.com',
  move: null,
  move_again_at: null,
  ...overrides,
  articles: { used: 12, drafts: 0, changed: 0, left_out: [], ...overrides.articles },
  help_center: { portal: 'help-7', locale: 'en', domain: null, open: false, published: 12, ...overrides.help_center },
});
const article = (id, title) => ({ id, title, portal: 'help-7', locale: 'en' });
const moved = (overrides = {}) => ({ state: 'read', host: 'example.com', articles: 12, kept: 0, no_room: [], not_found: [], ...overrides });

const mountBlock = overrides =>
  mount(WebsiteAgent, {
    props: {
      facts: facts(overrides),
      'onUpdate:facts': value => wrapper.setProps({ facts: value }),
    },
    global: { stubs },
  });
let wrapper;
const show = (overrides, language = 'en') => {
  setLanguage(language);
  wrapper = mountBlock(overrides);
  return wrapper;
};
const find = id => wrapper.find(`[data-testid="inclamo-website-${id}"]`);
const words = id => (find(id).exists() ? find(id).text().replace(/\s+/g, ' ') : null);
const both = (overrides, id) => ['en', 'uk'].map(language => show(overrides, language) && words(id));
const linksOf = id => find(id).findAllComponents({ name: 'RouterLink' }).map(link => link.props('to'));

beforeEach(() => {
  vi.clearAllMocks();
  window.chatwootConfig = { hostURL: 'https://helpdesk.example.com' };
});
afterEach(() => setLanguage('en'));

describe('The move of the site', () => {
  it('says that the site is being read, and offers no button meanwhile', () => {
    const reading = { status: 'no_article', articles: { used: 0 }, move: { state: 'reading' }, move_again_at: '2027-01-15T11:00:00Z' };

    expect(both(reading, 'move')).toEqual([
      'We are reading example.com. Its main pages become articles here, and the AI agent can answer from them.',
      'Читаємо example.com. Його основні сторінки стануть тут статтями, і ШІ-агент зможе відповідати на їх основі.',
    ]);
    expect([find('move-button').exists(), words('again'), words('articles')]).toEqual([false, null, null]);
  });

  it('says that it was not read within an hour, that it could not be, or that it leads elsewhere, and offers the button', () => {
    const none = { status: 'no_article', articles: { used: 0 } };

    expect(both({ ...none, move: { state: 'late' } }, 'move')).toEqual([
      'We have not read example.com yet. Try again, or write the articles yourself.',
      'Ми ще не прочитали example.com. Спробуйте ще раз або напишіть статті самі.',
    ]);
    expect([words('move-button'), words('articles')]).toEqual(['Перенести example.com у статті', null]);

    expect(both({ ...none, move: { state: 'unreadable', host: 'old.example', leads_to: null } }, 'move')).toEqual([
      'We could not read old.example. Try again, or write the articles yourself.',
      'Не вдалося прочитати old.example. Спробуйте ще раз або напишіть статті самі.',
    ]);

    expect(both({ ...none, move: { state: 'moved', host: 'example.com', leads_to: 'shop.example.com' } }, 'move')).toEqual([
      'example.com leads to shop.example.com. Enter that address in the settings of your website chat and move the site again.',
      'example.com веде на shop.example.com. Вкажіть цю адресу в налаштуваннях чату і перенесіть сайт ще раз.',
    ]);
    expect(find('move-button').attributes('disabled')).toBeUndefined();
    // It can be written by hand too.
    expect(words('articles')).toMatch(/^Напишіть статті/);
  });

  it('says nothing of a site that could not be read because there was none', () => {
    show({ status: 'no_article', articles: { used: 0 }, move: { state: 'unreadable', host: null, leads_to: null }, site: null });

    expect([words('move'), find('move-button').exists()]).toEqual([null, false]);
    expect(words('articles')).toMatch(/^Write articles/);
  });

  it('counts the pages that are articles, and names what did not fit and what was not read this time, which lead to their articles', () => {
    const done = moved({ kept: 2, no_room: ['Terms'], not_found: [article(5, 'Old prices'), article(6, 'Team')] });

    expect(both({ move: done }, 'move')).toEqual([
      'Site pages moved into articles: 12. Articles your team changed, unpublished or deleted were left alone: 2. Not moved, there was no room: Terms.',
      'Сторінок сайту перенесено у статті: 12. Статей, які ваша команда змінила, зняла з публікації або видалила, ми не чіпали: 2. Не перенесли, бо не вистачило місця: Terms.',
    ]);
    expect(both({ move: done }, 'not-found')).toEqual([
      'We did not read these pages this time, so their articles stay as they were: Old prices, Team. If a page is gone, delete its article.',
      'Цих сторінок ми цього разу не прочитали, тож їхні статті залишилися без змін: Old prices, Team. Якщо сторінки вже немає, видаліть її статтю.',
    ]);
    expect(linksOf('not-found')[1]).toEqual({ name: 'portals_articles_edit', params: { portalSlug: 'help-7', locale: 'en', articleSlug: 6 } });

    expect(both({ move: moved({ articles: 1 }) }, 'move')).toEqual(['Site pages moved into articles: 1.', 'Сторінок сайту перенесено у статті: 1.']);
    expect(words('not-found')).toBeNull();

    // Every page is as the person left it: none became an article this time.
    expect(both({ move: moved({ articles: 0, kept: 2 }) }, 'move')).toEqual([
      'Articles your team changed, unpublished or deleted were left alone: 2.',
      'Статей, які ваша команда змінила, зняла з публікації або видалила, ми не чіпали: 2.',
    ]);
  });

  it('says when the site can be moved again after three times in a day, and keeps the button off', () => {
    const at = new Date(2027, 0, 16, 14, 0).toISOString();

    expect(both({ move: moved(), move_again_at: at }, 'again')).toEqual([
      'You can move the site again on January 16 at 2:00 PM.',
      'Перенести сайт ще раз можна 16 січня о 14:00.',
    ]);
    expect(find('move-button').attributes('disabled')).toBeDefined();
  });

  it('is asked for with the button, and shown as it stands then', async () => {
    show({ move: moved() });
    InclamoAPI.moveSite.mockResolvedValue({ data: facts({ move: { state: 'reading' } }) });

    await find('move-button').trigger('click');
    await flush();

    expect(InclamoAPI.moveSite).toHaveBeenCalledTimes(1);
    expect(words('move')).toMatch(/^We are reading example.com/);
  });

  it('is asked about first while the help center is open', async () => {
    const open = { move: moved(), help_center: { open: true } };
    const questions = [];
    for (const language of ['en', 'uk']) {
      show(open, language);
      await find('move-button').trigger('click');
      questions.push(['title', 'confirm'].map(part => wrapper.find(`[data-testid="dialog-${part}"]`).text()).concat(words('question')));
    }
    expect(questions).toEqual([
      [
        'Move example.com into articles',
        'Continue',
        'Your help center is open: anyone will be able to read the pages of example.com there at once. Move them only if the texts are yours.',
      ],
      [
        'Перенести example.com у статті',
        'Продовжити',
        'Ваша довідка відкрита: сторінки example.com одразу зможе прочитати там будь-хто. Переносьте, лише якщо тексти ваші.',
      ],
    ]);
    expect(InclamoAPI.moveSite).not.toHaveBeenCalled();
    InclamoAPI.moveSite.mockResolvedValue({ data: facts({ ...open, move: { state: 'reading' } }) });

    await wrapper.find('[data-testid="dialog-confirm"]').trigger('click');
    await flush();

    expect(InclamoAPI.moveSite).toHaveBeenCalledTimes(1);
    expect(wrapper.find('[data-testid="dialog"]').exists()).toBe(false);
  });
});

describe('What the agent answers from', () => {
  it('is counted, with the drafts and the changes it does not use', () => {
    expect(both({ articles: { drafts: 2, changed: 1 } }, 'articles')).toEqual([
      'Articles the AI agent can answer from: 12. 2 are drafts and 1 has unpublished changes: it does not use those.',
      'Статті, на основі яких може відповідати ШІ-агент: 12. 2 чернетки й 1 стаття з неопублікованими змінами: їх він не використовує.',
    ]);
    expect(both({}, 'articles')).toEqual(['Articles the AI agent can answer from: 12.', 'Статті, на основі яких може відповідати ШІ-агент: 12.']);
    expect(both({ articles: { used: 1, changed: 1 } }, 'articles')).toEqual([
      'Articles the AI agent can answer from: 1. 1 has unpublished changes: it does not use that.',
      'Статті, на основі яких може відповідати ШІ-агент: 1. 1 стаття з неопублікованими змінами: її він не використовує.',
    ]);
  });

  it('is to be written where there is no article, and is not the drafts', () => {
    expect(both({ status: 'no_article', articles: { used: 0 }, site: null }, 'articles')).toEqual([
      'Write articles about what you offer, prices, hours and address, and publish them. The AI agent starts by itself.',
      'Напишіть статті про те, що пропонуєте, ціни, години роботи й адресу, і опублікуйте їх. ШІ-агент почне відповідати сам.',
    ]);
    expect(find('site').exists()).toBe(false);
    show({ status: 'no_article', articles: { used: 0, drafts: 3 }, move: { state: 'late' } });
    expect(words('articles')).toBe(
      'Write articles about what you offer, prices, hours and address, and publish them. The AI agent starts by itself. 3 are drafts: it does not use those.'
    );
  });

  it('is not said while nothing is known of an agent, and the articles are counted all the same', () => {
    const unknown = { status: null, articles: { used: 11, left_out: [article(4, 'Terms')], drafts: 2, changed: 1 } };
    expect(both(unknown, 'articles')).toEqual([
      '12 articles are published. 2 are drafts and 1 has unpublished changes.',
      'Опубліковано 12 статей. 2 чернетки й 1 стаття з неопублікованими змінами.',
    ]);
    expect(words('no-room')).toMatch(/Terms/);
    expect(both({ status: null, articles: { used: 1 } }, 'articles')).toEqual(['1 article is published.', 'Опубліковано 1 статтю.']);
    expect(both({ status: null, articles: { used: 3, drafts: 1 } }, 'articles')).toEqual(['3 articles are published. 1 is a draft.', 'Опубліковано 3 статті. 1 чернетка.']);
  });

  it('names what there is no room for, each leading to its article', () => {
    expect(both({ articles: { left_out: [article(4, 'Terms')] } }, 'no-room')).toEqual([
      'The AI agent does not use these articles, there is too much text: Terms. Shorten an article or unpublish one.',
      'ШІ-агент не бере ці статті, бо тексту забагато: Terms. Скоротіть статтю або зніміть якусь із публікації.',
    ]);
    expect(linksOf('no-room')).toEqual([{ name: 'portals_articles_edit', params: { portalSlug: 'help-7', locale: 'en', articleSlug: 4 } }]);
    show();
    expect(words('no-room')).toBeNull();
  });

  it('leads to the articles', () => {
    show();
    expect(words('edit')).toBe('Edit articles');
    expect(linksOf('help-center')).toEqual([{ name: 'portals_articles_index', params: { portalSlug: 'help-7', locale: 'en' } }]);
  });
});

describe('Why the agent is silent', () => {
  it.each([
    ['starting', 'The AI agent is being connected.', 'Підключаємо ШІ-агента.'],
    [
      'in_no_chat',
      'The AI agent is in none of your website chats, so your team answers. Tick a chat below and save. If another bot is in it, remove that bot first.',
      'ШІ-агента немає в жодному чаті на сайті, відповідає ваша команда. Позначте чат нижче та збережіть. Якщо в ньому інший бот, спершу приберіть його.',
    ],
    ['no_chat', 'There is no website chat. Add one, and the AI agent answers in it.', 'Чату на сайті немає. Додайте його, і ШІ-агент відповідатиме в ньому.'],
    ['disconnected', 'The AI agent is disconnected. Your team answers.', 'ШІ-агента відключено. Відповідає ваша команда.'],
    ['failing', 'The AI agent cannot be reached now. Your team answers.', 'ШІ-агент зараз недоступний. Відповідає ваша команда.'],
  ])('is said of %s', (status, english, ukrainian) => {
    expect(both({ status }, 'why')).toEqual([english, ukrainian]);
  });

  it('is said of a pause with its day, and nothing is said of an agent that answers or of which nothing is known', () => {
    const until = new Date(2027, 1, 1).toISOString();
    for (const unnamed of [null, undefined, 'somebody']) {
      expect(both({ status: 'paused', paused_until: until, paused_by: unnamed }, 'why')).toEqual([
        'The free AI is used up until February 1. Your team answers.',
        'Безкоштовний ШІ вичерпано до 1 лютого. Відповідає ваша команда.',
      ]);
    }
    expect([...both({}, 'why'), ...both({ status: null }, 'why')]).toEqual([null, null, null, null]);
  });

  it('is told apart: the tickets of this account, its replies, and the limit of all free accounts', () => {
    const paused = { status: 'paused', paused_until: new Date(2027, 1, 1).toISOString() };
    expect(both({ ...paused, paused_by: 'account' }, 'why')).toEqual([
      "This month's AI tickets are used up. Until February 1 new chats go to your team, and the AI agent goes on in the chats it has begun.",
      'Тікети ШІ на цей місяць вичерпано. До 1 лютого нові розмови в чаті отримує ваша команда, а в розпочатих ШІ-агент відповідає далі.',
    ]);
    expect(both({ ...paused, paused_by: 'replies' }, 'why')).toEqual([
      "This month's AI replies are used up. Until February 1 the AI agent answers in no chat, and your team answers.",
      'Відповіді ШІ на цей місяць вичерпано. До 1 лютого ШІ-агент не відповідає в жодному чаті, відповідає ваша команда.',
    ]);
    expect(both({ ...paused, paused_by: 'everyone' }, 'why')).toEqual([
      'All free accounts share one monthly AI limit, and it is reached. Until February 1 the AI agent answers nobody, and your team answers.',
      'Усі безкоштовні акаунти мають спільний місячний ліміт ШІ, і його вичерпано. До 1 лютого ШІ-агент не відповідає нікому, відповідає ваша команда.',
    ]);
    // What it has to answer from stands beside that, and says nothing of answering.
    expect(words('articles')).toBe('Статті, на основі яких може відповідати ШІ-агент: 12.');
  });

  it('is undone by connecting it again, offered only where a person disconnected it', async () => {
    show();
    expect(find('connect-again').exists()).toBe(false);
    show({ status: 'disconnected' });
    expect([words('connect-again'), words('articles')]).toEqual(['Connect again', null]);
    InclamoAPI.connectWebsiteAgent.mockResolvedValue({ data: facts({ status: 'starting' }) });

    await find('connect-again').trigger('click');
    await flush();

    expect([words('why'), find('connect-again').exists()]).toEqual(['The AI agent is being connected.', false]);
  });

  it('says that an action did not work, and leaves everything as it was', async () => {
    show({ status: 'disconnected' });
    InclamoAPI.connectWebsiteAgent.mockRejectedValue({ response: { status: 502, data: { error: 'not_answered' } } });

    await find('connect-again').trigger('click');
    await flush();

    expect([words('failed'), words('why')]).toEqual(['That did not work. Try again.', 'The AI agent is disconnected. Your team answers.']);
    expect(find('connect-again').attributes('disabled')).toBeUndefined();
  });

  it('shows what is used of the month when the app said it', () => {
    const allowance = { tickets: { used: 12, of: 50 }, voice_minutes: { used: 7, of: 30 } };
    expect(both({ allowance }, 'allowance')).toEqual([
      'AI tickets this month: 12 of 50. Voice minutes this month: 7 of 30.',
      'Тікети ШІ цього місяця: 12 з 50. Хвилини голосу цього місяця: 7 з 30.',
    ]);
    // An app that counts the AI's replies too.
    expect(both({ allowance: { ...allowance, replies: { used: 64, of: 800 } } }, 'allowance')).toEqual([
      'AI tickets this month: 12 of 50. AI replies this month: 64 of 800. Voice minutes this month: 7 of 30.',
      'Тікети ШІ цього місяця: 12 з 50. Відповіді ШІ цього місяця: 64 з 800. Хвилини голосу цього місяця: 7 з 30.',
    ]);
    show();
    expect(words('allowance')).toBeNull();
  });

  it('counts no voice minutes for an account without a website, where nobody can talk, unless some were used', () => {
    const tickets = { used: 12, of: 50 };
    expect(both({ site: null, allowance: { tickets, voice_minutes: { used: 0, of: 30 } } }, 'allowance')).toEqual([
      'AI tickets this month: 12 of 50. Voice works only in a chat on a website.',
      'Тікети ШІ цього місяця: 12 з 50. Голос працює лише в чаті на сайті.',
    ]);
    show({ site: null, allowance: { tickets, voice_minutes: { used: 7, of: 30 } } });
    expect(words('allowance')).toBe('AI tickets this month: 12 of 50. Voice minutes this month: 7 of 30.');
    show({ allowance: { tickets, voice_minutes: { used: 0, of: 30 } } });
    expect(words('allowance')).toBe('AI tickets this month: 12 of 50. Voice minutes this month: 0 of 30.');
  });
});

describe('An account the AI is not served to', () => {
  it('sees nothing about the AI, but what became of its site, its articles and its help center', () => {
    for (const move of [null, { state: 'reading' }, { state: 'late' }, moved()]) {
      const allowance = { tickets: { used: 0, of: 0 }, voice_minutes: { used: 0, of: 0 } };
      show({ status: 'off', move, allowance, articles: { drafts: 1, left_out: [article(4, 'Terms')] } });
      expect(wrapper.text()).not.toMatch(/\bAI\b|agent/);
      expect([find('edit').exists(), find('open').exists()]).toEqual([true, true]);
    }
    expect([words('move'), words('move-button')]).toEqual(['Site pages moved into articles: 12.', 'Move example.com into articles']);
  });

  it('is not told to try again while its wish waits for the app to serve it', () => {
    const at = new Date(2027, 0, 16, 14, 0).toISOString();
    for (const state of ['reading', 'late']) {
      show({ status: 'off', move: { state }, move_again_at: at });
      expect([words('move'), words('again'), find('move-button').exists(), find('site').exists()]).toEqual([null, null, false, false]);
    }
    show({ status: 'off', move: { state: 'unreadable', host: 'example.com', leads_to: null } });
    expect(find('move-button').exists()).toBe(true);
  });
});

describe('The switch of the help center', () => {
  const turn = () => {
    const box = find('open');
    box.element.checked = !box.element.checked;
    return box.trigger('change');
  };
  const confirm = () => wrapper.find('[data-testid="dialog-confirm"]').trigger('click');

  it('says who sees the articles while it is closed', () => {
    expect(both({}, 'closed')).toEqual(['Only your team and the AI agent see these articles.', 'Ці статті бачать лише ваша команда й ШІ-агент.']);
    expect([find('open').element.checked, find('address').exists()]).toEqual([false, false]);
  });

  it('is named for what it says when it is on', () => {
    const label = language => show({}, language) && find('open').element.closest('label').textContent.trim();
    expect(['en', 'uk'].map(label)).toEqual(['The help center is open to everyone', 'Довідка відкрита для всіх']);
  });

  it('opens it only after a question with the address and the number of articles', async () => {
    const questions = [];
    for (const [published, language] of [[12, 'en'], [1, 'en'], [12, 'uk'], [2, 'uk'], [1, 'uk']]) {
      show({ help_center: { published } }, language);
      await turn();
      questions.push(words('question'));
      expect(find('open').element.checked).toBe(false);
    }
    expect(questions).toEqual([
      "Anyone will be able to read your 12 published articles at helpdesk.example.com/hc/help-7, with the author's name. Open it only if the texts are yours.",
      "Anyone will be able to read your 1 published article at helpdesk.example.com/hc/help-7, with the author's name. Open it only if the texts are yours.",
      'Ваші 12 опублікованих статей зможе прочитати будь-хто за адресою helpdesk.example.com/hc/help-7, з іменем автора. Відкривайте, лише якщо тексти ваші.',
      'Ваші 2 опубліковані статті зможе прочитати будь-хто за адресою helpdesk.example.com/hc/help-7, з іменем автора. Відкривайте, лише якщо тексти ваші.',
      'Вашу 1 опубліковану статтю зможе прочитати будь-хто за адресою helpdesk.example.com/hc/help-7, з іменем автора. Відкривайте, лише якщо тексти ваші.',
    ]);
    expect(InclamoAPI.openHelpCenter).not.toHaveBeenCalled();
    setLanguage('en');
    InclamoAPI.openHelpCenter.mockResolvedValue({ data: facts({ help_center: { open: true, domain: 'help.example.com' } }) });

    await confirm();
    await flush();

    expect(InclamoAPI.openHelpCenter).toHaveBeenCalledWith(true);
    expect([find('open').element.checked, words('closed'), find('address').attributes('href')]).toEqual([true, null, 'https://help.example.com/hc/help-7']);
  });

  it('says in the question that the pages of a site that are still to come will be public too', async () => {
    const questions = [];
    for (const [state, language] of [['reading', 'en'], ['late', 'en'], ['reading', 'uk']]) {
      show({ move: { state }, help_center: { published: 0 } }, language);
      await turn();
      questions.push(words('question').replace(/^.*(ours|ваші)\. /, ''));
    }
    expect(questions).toEqual([
      'The pages of example.com will be public there too as soon as they become articles.',
      'The pages of example.com will be public there too as soon as they become articles.',
      'Сторінки example.com теж стануть там публічними, щойно їх буде перенесено у статті.',
    ]);
    for (const more of [{ move: moved() }, { move: { state: 'late' }, site: null }]) {
      show(more);
      await turn();
      expect(words('question')).toMatch(/Open it only if the texts are yours\.$/);
    }
  });

  it('closes it at once', async () => {
    show({ help_center: { open: true } });
    InclamoAPI.openHelpCenter.mockResolvedValue({ data: facts() });

    await turn();
    await flush();

    expect(InclamoAPI.openHelpCenter).toHaveBeenCalledWith(false);
    expect([find('open').element.checked, find('closed').exists()]).toEqual([false, true]);
  });
});
