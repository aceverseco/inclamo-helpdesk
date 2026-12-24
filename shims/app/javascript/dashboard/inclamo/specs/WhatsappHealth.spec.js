// The health tab of a WhatsApp number: whether it can send, why not and what to
// do, above what Chatwoot shows.
import { mount } from '@vue/test-utils';
import AccountHealth from 'dashboard/routes/dashboard/settings/inbox/components/AccountHealth.vue';
import ChatwootAccountHealth from 'dashboard/routes/dashboard/settings/inbox/components/AccountHealth.chatwoot.vue';
import en from '../locale/en.json';
import { byId } from './publicationHelpers';

const TEXTS = en.WHATSAPP.HEALTH;
const entity = (type, overrides = {}) => ({ entity_type: type, id: '1', can_send_message: 'AVAILABLE', errors: [], additional_info: [], ...overrides });
const health = (sending, entities = [], overrides = {}) => ({
  business_account_id: 'waba-1',
  business_portfolio_id: 'business-1',
  health_status: sending && { can_send_message: sending, entities },
  ...overrides,
});

const show = (healthData, props = {}, attrs = {}) => mount(AccountHealth, { props: { healthData, ...props }, attrs, shallow: true, global: { stubs: { HealthNotice: false } } });
const notice = wrapper => byId(wrapper, 'whatsapp-health');
const chatwoot = wrapper => wrapper.findComponent(ChatwootAccountHealth);

describe('the health of a WhatsApp number', () => {
  it('says in one line that a healthy number can send', () => {
    const wrapper = show(health('AVAILABLE', [entity('PHONE_NUMBER'), entity('WABA')]));

    expect(notice(wrapper).text()).toBe(TEXTS.SENDING.AVAILABLE);
    expect(notice(wrapper).find('a').exists()).toBe(false);
  });

  it("gives Meta's reason, its code and what to do when the number cannot send", () => {
    const wrapper = show(
      health('BLOCKED', [
        entity('PHONE_NUMBER'),
        entity('WABA', { can_send_message: 'BLOCKED', errors: [{ error_code: 141006, error_description: 'There is an error with the payment method.', possible_solution: 'Add a payment method in WhatsApp Manager.' }] }),
      ])
    );

    const reasons = wrapper.findAll('[data-testid="whatsapp-health-reason"]');
    expect(notice(wrapper).attributes('data-sending')).toBe('BLOCKED');
    expect(notice(wrapper).text()).toContain(TEXTS.SENDING.BLOCKED);
    expect(reasons).toHaveLength(1);
    ['WhatsApp Business account:', 'There is an error with the payment method.', '(code 141006)', 'What to do:', 'Add a payment method in WhatsApp Manager.'].forEach(words =>
      expect(reasons[0].text()).toContain(words)
    );
    expect(notice(wrapper).find('a').attributes('href')).toBe('https://business.facebook.com/latest/whatsapp_manager/phone_numbers/?business_id=business-1&asset_id=waba-1');
  });

  it('tells the limits of a number that can send', () => {
    const wrapper = show(health('LIMITED', [entity('PHONE_NUMBER', { can_send_message: 'LIMITED', additional_info: ['Your display name has not been approved yet.'] })]));

    expect(notice(wrapper).text()).toContain(TEXTS.SENDING.LIMITED);
    expect(byId(wrapper, 'whatsapp-health-reason').text()).toContain('Your display name has not been approved yet.');
  });

  it('points to WhatsApp Manager when Meta gives no reason', () => {
    const wrapper = show(health('BLOCKED', [], { business_portfolio_id: null }));

    expect(notice(wrapper).text()).toContain(TEXTS.NO_REASON);
    expect(notice(wrapper).find('a').attributes('href')).toBe('https://business.facebook.com/wa/manage/home/');
  });

  it('names a number of the WhatsApp Business app as a problem, not as a good state', () => {
    const wrapper = show(health('AVAILABLE', [], { is_on_biz_app: true, platform_type: 'CLOUD_API' }));

    expect(byId(wrapper, 'whatsapp-coexistence').text()).toBe(TEXTS.COEXISTENCE);
    expect(chatwoot(wrapper).props('healthData').is_on_biz_app).toBeUndefined();
  });

  it.each([
    ['Meta does not say', health(null), {}],
    ['nothing is read yet', null, {}],
    ['the health could not be read', health('BLOCKED'), { healthError: { type: 'authorization', message: 'words' } }],
  ])("leaves the page as Chatwoot's when %s", (_, data, props) => {
    const wrapper = show(data, props);

    expect(notice(wrapper).exists()).toBe(false);
    expect(chatwoot(wrapper).props()).toMatchObject({ healthData: data, healthError: props.healthError || null });
  });

  it("hands Chatwoot's component its other props and its events", () => {
    const onRegisterWebhook = vi.fn();
    const wrapper = show(health(null), {}, { isRegisteringWebhook: true, onRegisterWebhook });

    expect(chatwoot(wrapper).props('isRegisteringWebhook')).toBe(true);
    chatwoot(wrapper).vm.$emit('registerWebhook');
    expect(onRegisterWebhook).toHaveBeenCalledTimes(1);
  });
});
