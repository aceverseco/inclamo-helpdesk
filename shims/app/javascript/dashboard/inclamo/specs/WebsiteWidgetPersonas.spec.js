import { mount } from '@vue/test-utils';
import { describe, it, expect, beforeEach } from 'vitest';
import { reactive } from 'vue';
import HomeEditor from '../website-widget/HomeEditor.vue';
import InclamoAPI from '../api';
import { flush } from './helpers';

// The starters of the website widget's Home screen tab: at most three
// enabled, and the persona each may open the conversation in.
vi.mock('../api', () => ({ default: { getAiPersonas: vi.fn() } }));

const persona = (slug, name, enabled = true) => ({ slug, name, description: '', enabled, starts: false, switchable: slug !== 'handoff' });
const personas = {
  supported: true,
  agents: [
    { agent_id: 'auto_parts_inbound_m42', channel: 'voice', personas: [persona('parts_finder', 'Voice parts finder')] },
    {
      agent_id: 'auto_parts_chat_m42',
      channel: 'chat',
      personas: [persona('parts_finder', 'Parts finder'), persona('order_status', 'Order status'), persona('returns_and_cores', 'Returns and cores', false), persona('handoff', 'Handoff to the team')],
    },
  ],
};
const starter = (id, extra = {}) => ({ id, label: `Button ${id}`, message: `Message ${id}`, enabled: true, ...extra });

const editor = async (starters, answers = true) => {
  const wrapper = mount(HomeEditor, {
    props: {
      saved: { articles: [], portals: [], agent: { answers } },
      // Reactive, as the page's draft is.
      draft: reactive({ settings: { starters, links: [], voice: false }, native: { name: 'Shop', portal_id: null } }),
    },
  });
  await flush();
  return wrapper;
};
const entries = wrapper => wrapper.findAll('article.widget-entry');
const choice = entry => entry.find('select');

beforeEach(() => {
  vi.clearAllMocks();
  InclamoAPI.getAiPersonas.mockResolvedValue({ data: personas });
});

describe('Starters of the website widget editor', () => {
  it('offers the chat agent personas that are on, other than the handoff, and saves the choice on the starter', async () => {
    const draft = [starter('one'), starter('two', { persona: 'parts_finder' })];
    const wrapper = await editor(draft);

    expect(InclamoAPI.getAiPersonas).toHaveBeenCalledTimes(1);
    const options = choice(entries(wrapper)[0]).findAll('option').map(option => [option.attributes('value'), option.text()]);
    expect(options).toEqual([['', 'The agent decides'], ['parts_finder', 'Parts finder'], ['order_status', 'Order status']]);
    expect(choice(entries(wrapper)[1]).element.value).toBe('parts_finder');

    await choice(entries(wrapper)[0]).setValue('order_status');
    expect(wrapper.props('draft').settings.starters[0].persona).toBe('order_status');
    await choice(entries(wrapper)[1]).setValue('');
    expect('persona' in wrapper.props('draft').settings.starters[1]).toBe(false);
  });

  it('shows a saved persona that is now off or gone as such', async () => {
    const wrapper = await editor([starter('one', { persona: 'returns_and_cores' }), starter('two', { persona: 'core_returns' })]);

    const [off, gone] = entries(wrapper);
    expect(choice(off).element.value).toBe('returns_and_cores');
    expect(choice(off).find('option:checked').text()).toBe('Returns and cores (switched off)');
    expect(off.text()).toContain("the agent's opening persona does");
    expect(choice(gone).find('option:checked').text()).toBe("core_returns (not among the agent's personas)");
  });

  it('reads no personas where the AI agent does not answer, and keeps a saved one', async () => {
    const wrapper = await editor([starter('one'), starter('two', { persona: 'order_status' })], false);

    expect(InclamoAPI.getAiPersonas).not.toHaveBeenCalled();
    expect(choice(entries(wrapper)[0]).exists()).toBe(false);
    expect(choice(entries(wrapper)[1]).find('option:checked').text()).toBe('order_status');
  });

  it('lets at most three starters be enabled, and asks to switch off the rest of settings saved with more', async () => {
    const three = await editor([starter('one'), starter('two'), starter('three'), starter('four', { enabled: false })]);
    const add = three.findAll('button').find(button => button.text() === 'Add button');
    expect(add.attributes('disabled')).toBeDefined();
    const fourth = entries(three)[3].find('.widget-entry-actions input[type="checkbox"]');
    expect(fourth.attributes('disabled')).toBeDefined();
    expect(entries(three)[0].find('.widget-entry-actions input[type="checkbox"]').attributes('disabled')).toBeUndefined();
    expect(three.text()).toContain('Up to three enabled buttons and six links.');
    expect(three.find('[role="alert"]').exists()).toBe(false);

    const saved = await editor([starter('one'), starter('two'), starter('three'), starter('four'), starter('five')]);
    expect(saved.find('[role="alert"]').text()).toBe('Visitors see only the first three enabled buttons. Switch the others off before you save.');
    await entries(saved)[4].find('.widget-entry-actions input[type="checkbox"]').setValue(false);
    await entries(saved)[3].find('.widget-entry-actions input[type="checkbox"]').setValue(false);
    expect(saved.find('[role="alert"]').exists()).toBe(false);
  });
});
