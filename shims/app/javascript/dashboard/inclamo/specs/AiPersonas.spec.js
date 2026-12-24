import { mount } from '@vue/test-utils';
import AiPersonas from '../components/AiPersonas.vue';
import InclamoAPI from '../api';
import { flush } from './helpers';

// The Personas block of the AI agent page (capability agent-personas).
vi.mock('../api', () => ({
  default: {
    getAiPersonas: vi.fn(),
    switchAiPersonas: vi.fn(),
  },
}));

const persona = (slug, overrides = {}) => ({
  slug,
  name: { parts_finder: 'Parts finder', order_status: 'Order status', returns_and_cores: 'Returns and cores', handoff: 'Handoff to the team' }[slug] || slug,
  description: slug === 'handoff' ? '' : `Handles ${slug.replace(/_/g, ' ')}.`,
  enabled: true,
  starts: slug === 'parts_finder',
  switchable: slug !== 'handoff',
  ...overrides,
});
const chat = (personas = ['parts_finder', 'order_status', 'returns_and_cores', 'handoff'].map(slug => persona(slug))) => ({
  agent_id: 'auto_parts_chat_m42',
  channel: 'chat',
  personas,
});
// The portal's answer for an agent with one persona besides the handoff: it cannot be switched off.
const voice = { agent_id: 'auto_parts_inbound_m42', channel: 'voice', personas: [persona('parts_finder', { switchable: false }), persona('handoff')] };

const mountBlock = async data => {
  InclamoAPI.getAiPersonas.mockResolvedValue({ data });
  const wrapper = mount(AiPersonas);
  await flush();
  return wrapper;
};
const row = (wrapper, channel, slug) => wrapper.find(`[data-testid="inclamo-ai-personas-${channel}"] [data-testid="inclamo-ai-persona-${slug}"]`);

beforeEach(() => vi.clearAllMocks());

describe('Personas of the AI agent page', () => {
  it('lists each agent with its personas, the opening one marked and the locked ones with their reason', async () => {
    const wrapper = await mountBlock({ supported: true, agents: [chat(), voice] });

    expect(wrapper.findAll('h4').map(heading => heading.text())).toEqual(['Chat agent', 'Voice agent']);
    const finder = row(wrapper, 'chat', 'parts_finder');
    expect(finder.text()).toContain('Parts finder');
    expect(finder.text()).toContain('Handles parts finder.');
    expect(finder.find('[data-testid="inclamo-ai-persona-starts"]').text()).toBe('Opens conversations');
    expect(row(wrapper, 'chat', 'order_status').find('[data-testid="inclamo-ai-persona-starts"]').exists()).toBe(false);
    const handoff = row(wrapper, 'chat', 'handoff');
    expect(handoff.find('input').attributes('disabled')).toBeDefined();
    expect(handoff.find('[data-testid="inclamo-ai-persona-locked"]').attributes('data-reason')).toBe('handoff');
    expect(handoff.text()).toContain('Always on');
    // The voice agent has one persona besides the handoff: it stays on.
    const only = row(wrapper, 'voice', 'parts_finder');
    expect(only.find('[data-testid="inclamo-ai-persona-locked"]').attributes('data-reason')).toBe('last');
    expect(row(wrapper, 'chat', 'order_status').find('[data-testid="inclamo-ai-persona-locked"]').exists()).toBe(false);
  });

  it('switches a persona at once and shows the agent as the AI service answers it', async () => {
    const wrapper = await mountBlock({ supported: true, agents: [chat()] });
    const after = chat(['parts_finder', 'order_status', 'returns_and_cores', 'handoff'].map(slug => persona(slug, slug === 'order_status' ? { enabled: false } : {})));
    InclamoAPI.switchAiPersonas.mockResolvedValue({ data: { supported: true, agent: after } });

    const box = row(wrapper, 'chat', 'order_status').find('input');
    expect(box.element.checked).toBe(true);
    await box.setValue(false);
    await flush();

    expect(InclamoAPI.switchAiPersonas).toHaveBeenCalledWith({ agent_id: 'auto_parts_chat_m42', enabled: { order_status: false } });
    expect(row(wrapper, 'chat', 'order_status').attributes('data-enabled')).toBe('false');
    expect(row(wrapper, 'chat', 'order_status').find('input').element.checked).toBe(false);
    expect(row(wrapper, 'chat', 'order_status').text()).toContain('Off');
  });

  it("shows the AI service's refusal and keeps the switch as it was", async () => {
    const wrapper = await mountBlock({ supported: true, agents: [chat()] });
    InclamoAPI.switchAiPersonas.mockRejectedValue({
      response: { status: 422, data: { error: 'refused', message: 'At least one persona besides handoff must stay on.', service_error: 'no_persona_left' } },
    });

    const box = row(wrapper, 'chat', 'returns_and_cores').find('input');
    await box.setValue(false);
    await flush();

    expect(wrapper.find('[data-testid="inclamo-ai-personas-error"]').text()).toBe('At least one persona besides handoff must stay on.');
    expect(row(wrapper, 'chat', 'returns_and_cores').attributes('data-enabled')).toBe('true');
    expect(box.element.checked).toBe(true);
  });

  it('says the agent does not support personas, and offers another try when the AI service does not answer', async () => {
    const unsupported = await mountBlock({ supported: false, agents: [] });
    expect(unsupported.find('[data-testid="inclamo-ai-personas-unsupported"]').text()).toBe('This AI agent does not support personas.');
    expect(unsupported.find('input').exists()).toBe(false);

    InclamoAPI.getAiPersonas.mockRejectedValueOnce({ response: { status: 502, data: { error: 'not_answered', message: 'The AI service did not answer.' } } });
    const wrapper = mount(AiPersonas);
    await flush();
    expect(wrapper.find('[data-testid="inclamo-ai-personas-failed"]').text()).toBe('The AI service did not answer. Try again in a moment.');
    InclamoAPI.getAiPersonas.mockResolvedValue({ data: { supported: true, agents: [voice] } });
    await wrapper.find('button').trigger('click');
    await flush();
    expect(row(wrapper, 'voice', 'parts_finder').exists()).toBe(true);
  });
});
