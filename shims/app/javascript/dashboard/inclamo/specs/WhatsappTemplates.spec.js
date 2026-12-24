// Settings > Templates: an administrator makes a template, sees what Meta says
// of it, reads the list again and deletes one. And the composer's button for them.
import { h, KeepAlive, ref } from 'vue';
import { createStore } from 'vuex';
import { flushPromises, mount, shallowMount } from '@vue/test-utils';
import { emitter } from 'shared/helpers/mitt';
import ReplyBottomPanel from 'dashboard/components/widgets/WootWriter/ReplyBottomPanel.vue';
import TemplatesPage from 'dashboard/routes/dashboard/settings/templates/Index.vue';
import { fieldOf, problemsOf, rejectionOf, variablesOf } from '../whatsapp/templates';
import { setLanguage } from '../i18n';
import en from '../locale/en.json';
import { allById, byId, later, refusal, teachDialog } from './publicationHelpers';

const helpdesk = vi.hoisted(() => ({ inboxes: [], dispatch: null }));
vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ dispatch: (...given) => helpdesk.dispatch(...given) }),
  useMapGetter: () => ({ __v_isRef: true, value: helpdesk.inboxes }),
  useStoreGetters: () => ({}),
}));
vi.mock('dashboard/composables/useUISettings', () => ({ useUISettings: () => ({ setSignatureFlagForInbox: () => {}, fetchSignatureFlagFromUISettings: () => false }) }));

const TEXTS = en.WHATSAPP.TEMPLATES;
const CLOUD = { id: 7, name: 'Example Lamps WhatsApp', channel_type: 'Channel::Whatsapp', provider: 'whatsapp_cloud', provider_config: { business_account_id: '100' } };
const TWILIO = { id: 8, name: 'Twilio number', channel_type: 'Channel::TwilioSms', medium: 'whatsapp' };
const template = (name, overrides = {}) => ({ id: `id-${name}`, name, language: 'en', category: 'UTILITY', status: 'APPROVED', components: [{ type: 'BODY', text: `Text of ${name}` }], ...overrides });

let axios;
let wrapper;
let toasts;
let lists;
let scrolledTo;

// As the settings frame shows it: a page that is left is kept.
const shown = ref(true);
const showPage = async () => {
  shown.value = true;
  wrapper = mount(
    { render: () => h(KeepAlive, shown.value ? h(TemplatesPage) : null) },
    { attachTo: document.body, global: { stubs: { TemplatePreviewDrawer: true, CustomBrandPolicyWrapper: true, 'woot-loading-state': true, TeleportWithDirection: { template: '<div><slot /></div>' } } } }
  );
  await flushPromises();
};
const find = id => byId(wrapper, id);
const names = () => allById(wrapper, 'whatsapp-template').map(row => row.attributes('data-template'));
const row = name => allById(wrapper, 'whatsapp-template').find(one => one.attributes('data-template') === name);
const alerts = () => wrapper.findAll('[role="alert"]').map(alert => alert.text());
const press = async target => {
  await target.trigger('click');
  await flushPromises();
};
const send = async () => {
  await find('whatsapp-template-form').element.closest('form').dispatchEvent(new Event('submit', { cancelable: true }));
  await flushPromises();
};
const write = async ({ name = 'order_shipped', body = 'Order {{1}} is on its way to {{2}}.', samples = ['#1001', 'Berlin'] } = {}) => {
  await press(find('whatsapp-create-template'));
  await find('whatsapp-template-name').setValue(name);
  await find('whatsapp-template-body').setValue(body);
  for (let index = 0; index < samples.length; index += 1) {
    // eslint-disable-next-line no-await-in-loop
    await find(`whatsapp-template-sample-${index + 1}`).setValue(samples[index]);
  }
};

const sentToast = name => TEXTS.CREATED.replace('{name}', name);
const dialogOf = id => find(id).element.closest('dialog');
const confirmDelete = async () => {
  dialogOf('whatsapp-delete-dialog').querySelector('form').dispatchEvent(new Event('submit', { cancelable: true }));
  await flushPromises();
};

beforeEach(async () => {
  teachDialog();
  scrolledTo = [];
  // jsdom does not scroll.
  HTMLElement.prototype.scrollIntoView = function scrollIntoView(options) {
    scrolledTo.push([this, options]);
  };
  helpdesk.inboxes = [CLOUD];
  helpdesk.dispatch = vi.fn(async () => true);
  lists = { 7: [template('order_paid')], 8: [] };
  axios = {
    get: vi.fn(async url => ({ data: { payload: lists[url.match(/inboxes\/(\d+)/)[1]], meta: { last_sync_attempt_at: '2026-12-24T10:00:00Z' } } })),
    post: vi.fn(async () => ({ data: { template: {} } })),
    delete: vi.fn(async () => ({})),
  };
  vi.stubGlobal('axios', axios);
  toasts = [];
  emitter.on('newToastMessage', toast => toasts.push(toast.message));
});
afterEach(() => {
  emitter.all.delete('newToastMessage');
  wrapper?.unmount();
  wrapper = null;
  setLanguage('en');
  vi.unstubAllGlobals();
});

describe('making a template', () => {
  it('sends it to Meta with one example for each variable, and shows it in the list', async () => {
    await showPage();
    await write({ name: 'Order shipped' });
    await find('whatsapp-template-MARKETING').setValue(true);
    lists[7].push(template('order_shipped', { status: 'PENDING' }));
    await send();

    expect(axios.post.mock.calls).toEqual([
      [
        expect.stringMatching(/\/inclamo\/whatsapp_templates$/),
        { inbox_id: 7, name: 'order_shipped', language: 'en', category: 'MARKETING', body: 'Order {{1}} is on its way to {{2}}.', samples: ['#1001', 'Berlin'] },
      ],
    ]);
    expect(names()).toEqual(['order_paid', 'order_shipped']);
    expect(row('order_shipped').text()).toContain('Pending');
    expect(toasts).toEqual([sentToast('order_shipped')]);
    expect(wrapper.find('dialog[open]').exists()).toBe(false);
  });

  it('begins in the language of the person, with the number chosen', async () => {
    setLanguage('uk');
    await showPage();
    await press(find('whatsapp-create-template'));

    expect(find('whatsapp-template-language').element.value).toBe('uk');
    expect(find('whatsapp-template-inbox').element.value).toBe('7');
    expect(document.activeElement).toBe(find('whatsapp-template-name').element);
    expect(wrapper.find('dialog').attributes('aria-labelledby')).toBe(find('whatsapp-template-form').find('h3').attributes('id'));
  });

  it('says every problem at its own field before Meta is asked', async () => {
    await showPage();
    await write({ name: '', body: 'Order {{1}} is here.', samples: [' '] });
    await send();

    expect(axios.post).not.toHaveBeenCalled();
    expect(alerts()).toEqual([TEXTS.ERRORS.invalid_name, TEXTS.ERRORS.invalid_samples]);
    expect(document.activeElement).toBe(find('whatsapp-template-name').element);
    expect(find('whatsapp-template-sample-1').attributes('aria-invalid')).toBe('true');

    await find('whatsapp-template-name').setValue('order_here');
    expect(alerts()).toEqual([TEXTS.ERRORS.invalid_samples]);
  });

  it.each([
    ['duplicate_name', 409, 'whatsapp-template-name', TEXTS.ERRORS.duplicate_name],
    ['invalid_body', 422, 'whatsapp-template-body', TEXTS.ERRORS.invalid_body],
    ['invalid_language', 422, 'whatsapp-template-language', TEXTS.ERRORS.invalid_language],
  ])('says %s at the field and keeps what was written', async (code, status, id, words) => {
    axios.post.mockRejectedValue(refusal(status, { error: code, message: 'words of the server' }));
    await showPage();
    await write();
    await send();

    expect(alerts()).toEqual([words]);
    expect(find(id).attributes('aria-invalid')).toBe('true');
    expect(find(id).attributes('aria-describedby')).toContain(wrapper.find('[role="alert"]').attributes('id'));
    expect(document.activeElement).toBe(find(id).element);
    expect(find('whatsapp-template-body').element.value).toContain('Order {{1}}');
    // Under the field, so in view with it.
    expect(scrolledTo).toEqual([[find(id).element, { block: 'center' }]]);
  });

  it("gives Meta's own words when Meta refuses", async () => {
    axios.post.mockRejectedValue(refusal(422, { error: 'refused_by_meta', message: 'This template has too many variables for its length.' }));
    await showPage();
    await write();
    await send();

    expect(find('whatsapp-template-error').text()).toBe('This template has too many variables for its length.');
  });

  it('is sent once however often the button is pressed', async () => {
    const answer = later();
    axios.post.mockReturnValue(answer.promise);
    await showPage();
    await write();
    await send();
    await send();
    answer.resolve({ data: { template: {} } });
    await flushPromises();

    expect(axios.post).toHaveBeenCalledTimes(1);
  });

  // Meta may take its time, and the administrator may not wait for it.
  describe('whose form was closed before Meta answered', () => {
    let first;
    const sendAndCancel = async () => {
      first = later();
      axios.post.mockReturnValueOnce(first.promise);
      await write({ name: 'one' });
      await send();
      await press(find('whatsapp-template-form').findAll('button').find(button => button.text() === TEXTS.CANCEL));
    };

    it('leaves the form opened after it alone, and says which template was sent', async () => {
      await showPage();
      await sendAndCancel();
      await write({ name: 'two' });
      lists[7].push(template('one', { status: 'PENDING' }));
      first.resolve({ data: { template: {} } });
      await flushPromises();

      expect(dialogOf('whatsapp-template-form').open).toBe(true);
      expect(find('whatsapp-template-name').element.value).toBe('two');
      expect(toasts).toEqual([sentToast('one')]);
      expect(names()).toContain('one');
    });

    it('does not say its problem in the form opened after it', async () => {
      await showPage();
      await sendAndCancel();
      await write({ name: 'two' });
      first.reject(refusal(409, { error: 'duplicate_name', message: 'words' }));
      await flushPromises();

      expect(alerts()).toEqual([]);
      expect(toasts).toEqual([`one: ${TEXTS.ERRORS.duplicate_name}`]);
    });

    it('does not free the button of the form opened after it', async () => {
      const second = later();
      await showPage();
      await sendAndCancel();
      await write({ name: 'two' });
      axios.post.mockReturnValueOnce(second.promise);
      await send();
      first.resolve({ data: { template: {} } });
      await flushPromises();
      await send();

      expect(find('whatsapp-template-submit').text()).toBe(TEXTS.SENDING);
      expect(axios.post.mock.calls.map(([, { name }]) => name)).toEqual(['one', 'two']);
      second.resolve({ data: { template: {} } });
      await flushPromises();
      expect(toasts).toEqual([sentToast('one'), sentToast('two')]);
    });

    it('still says a refusal when no form was opened after it', async () => {
      await showPage();
      await sendAndCancel();
      first.reject(refusal(502, { error: 'unavailable', message: 'words' }));
      await flushPromises();

      expect(toasts).toEqual([`one: ${TEXTS.ERRORS.unavailable}`]);
    });
  });

  it('does not wait open on a page that was left', async () => {
    await showPage();
    await press(find('whatsapp-create-template'));
    const dialog = find('whatsapp-template-form').element.closest('dialog');
    expect(dialog.open).toBe(true);
    shown.value = false;
    await flushPromises();
    shown.value = true;
    await flushPromises();

    expect(dialog.open).toBe(false);
    expect(axios.get).toHaveBeenCalledTimes(2);
  });

  it('is not offered without a number of the Cloud API', async () => {
    helpdesk.inboxes = [TWILIO];
    lists[8] = [{ content_sid: 'HX1', friendly_name: 'greeting', body: 'Hello', language: 'en', status: 'approved' }];
    await showPage();

    expect(names()).toEqual(['greeting']);
    expect(find('whatsapp-create-template').exists()).toBe(false);
    expect(find('whatsapp-delete-template').exists()).toBe(false);
    // Nor promised.
    expect(wrapper.text()).not.toContain(TEXTS.INTRO);
    expect(wrapper.text()).toContain('WHATSAPP_TEMPLATE_MGMT.DESCRIPTION');
  });

  it('is told of where there is a number of the Cloud API', async () => {
    helpdesk.inboxes = [TWILIO, CLOUD];
    await showPage();

    expect(wrapper.text()).toContain(TEXTS.INTRO);
    expect(find('whatsapp-create-template').exists()).toBe(true);
  });
});

describe('the list of templates', () => {
  it("shows Meta's reason of a rejection", async () => {
    lists[7] = [template('sale', { status: 'REJECTED', rejected_reason: 'INCORRECT_CATEGORY' }), template('order_paid')];
    await showPage();

    expect(row('sale').find('[data-testid="whatsapp-rejection"]').text()).toBe('Meta rejected this template: the category does not fit the text.');
    expect(row('order_paid').find('[data-testid="whatsapp-rejection"]').exists()).toBe(false);
  });

  it('is read again at Meta and shown anew', async () => {
    helpdesk.inboxes = [CLOUD, TWILIO];
    await showPage();
    axios.post.mockImplementation(async () => {
      lists[7] = [template('order_paid', { status: 'PAUSED' }), template('welcome')];
      return { data: { templates: [] } };
    });
    await press(find('whatsapp-refresh-templates'));

    expect(axios.post.mock.calls).toEqual([[expect.stringMatching(/\/whatsapp_templates\/refresh$/), { inbox_id: 7 }]]);
    expect(helpdesk.dispatch.mock.calls.filter(([action]) => action === 'inboxes/syncTemplates')).toEqual([['inboxes/syncTemplates', 8]]);
    expect(names()).toEqual(['order_paid', 'welcome']);
    expect(row('order_paid').text()).toContain('Paused');
  });

  it('stays, and the failure is told, when Meta does not answer', async () => {
    await showPage();
    axios.post.mockRejectedValue(refusal(502, { error: 'unavailable', message: 'words' }));
    await press(find('whatsapp-refresh-templates'));

    expect(names()).toEqual(['order_paid']);
    expect(toasts).toEqual([`Example Lamps WhatsApp: ${TEXTS.NOT_REFRESHED}`]);
  });
});

describe('deleting a template', () => {
  it('asks first and names what cannot be undone', async () => {
    await showPage();
    await press(find('whatsapp-delete-template'));

    expect(find('whatsapp-delete-template').attributes('aria-label')).toBe('Delete order_paid');
    expect(find('whatsapp-delete-dialog').element.closest('dialog').getAttribute('aria-label')).toBe(TEXTS.DELETE_TITLE);
    expect(axios.delete).not.toHaveBeenCalled();
    ['order_paid', TEXTS.DELETE_EFFECT, '30 days'].forEach(words => expect(find('whatsapp-delete-dialog').text()).toContain(words));
    expect(find('whatsapp-delete-dialog').text()).not.toContain(TEXTS.DELETE_SURVEY);

    lists[7] = [];
    await confirmDelete();
    expect(axios.delete.mock.calls).toEqual([[expect.stringMatching(/\/inclamo\/whatsapp_templates$/), { params: { inbox_id: 7, id: 'id-order_paid', name: 'order_paid' } }]]);
    expect(names()).toEqual([]);
    expect(toasts).toEqual(['order_paid is deleted.']);
  });

  it('warns when the satisfaction survey of any inbox uses it, and says what then becomes of the survey', async () => {
    helpdesk.inboxes = [CLOUD, { ...CLOUD, id: 9, csat_config: { template: { name: 'customer_satisfaction_survey_9_1' } } }];
    lists[9] = [];
    lists[7] = [template('customer_satisfaction_survey_9_1')];
    await showPage();
    await press(find('whatsapp-delete-template'));

    expect(find('whatsapp-delete-dialog').text()).toContain(TEXTS.DELETE_SURVEY);
    expect(TEXTS.DELETE_SURVEY).toContain("only within 24 hours of the customer's last message");
  });

  // An earlier one may be left at Meta.
  it('does not warn about a template the survey no longer uses', async () => {
    helpdesk.inboxes = [{ ...CLOUD, csat_config: { template: { name: 'customer_satisfaction_survey_7_1' } } }];
    lists[7] = [template('customer_satisfaction_survey_7')];
    await showPage();
    await press(find('whatsapp-delete-template'));

    expect(find('whatsapp-delete-dialog').text()).toContain('customer_satisfaction_survey_7');
    expect(find('whatsapp-delete-dialog').text()).not.toContain(TEXTS.DELETE_SURVEY);
  });

  it.each([
    ['done', answer => answer.resolve({}), 'order_paid is deleted.'],
    ['refused', answer => answer.reject(refusal(502, { error: 'unavailable', message: 'words' })), `order_paid: ${TEXTS.ERRORS.unavailable}`],
  ])('leaves the question about another template alone when the first one is %s', async (_, settle, words) => {
    lists[7] = [template('order_paid'), template('welcome')];
    const answer = later();
    axios.delete.mockReturnValueOnce(answer.promise);
    await showPage();
    await press(row('order_paid').find('[data-testid="whatsapp-delete-template"]'));
    await confirmDelete();
    dialogOf('whatsapp-delete-dialog').close();
    await flushPromises();
    await press(row('welcome').find('[data-testid="whatsapp-delete-template"]'));
    settle(answer);
    await flushPromises();

    expect(dialogOf('whatsapp-delete-dialog').open).toBe(true);
    expect(find('whatsapp-delete-dialog').text()).toContain('welcome');
    expect(alerts()).toEqual([]);
    expect(toasts).toEqual([words]);

    await confirmDelete();
    expect(axios.delete.mock.calls.map(([, { params }]) => params.name)).toEqual(['order_paid', 'welcome']);
  });

  it('keeps the question open with the reason when it did not work', async () => {
    axios.delete.mockRejectedValue(refusal(502, { error: 'unavailable', message: 'words' }));
    await showPage();
    await press(find('whatsapp-delete-template'));
    await confirmDelete();

    expect(alerts()).toEqual([TEXTS.ERRORS.unavailable]);
    expect(names()).toEqual(['order_paid']);
  });
});

it("the composer's button for templates has a name for a screen reader", () => {
  const getters = { getCurrentAccountId: () => 1, 'accounts/isFeatureEnabledonAccount': () => () => false, 'integrations/getUIFlags': () => ({}) };
  wrapper = shallowMount(ReplyBottomPanel, {
    props: { conversationId: 1, portalSlug: '', enableWhatsAppTemplates: true },
    global: { plugins: [createStore({ getters })] },
  });

  expect(wrapper.find('[icon="i-ph-whatsapp-logo"]').attributes('aria-label')).toBe('CONVERSATION.FOOTER.WHATSAPP_TEMPLATES');
});

describe('the rules of a template', () => {
  const problems = given => problemsOf({ name: 'a_name', body: 'Hello', samples: [], ...given });

  it.each([
    [{}, {}],
    [{ name: 'With Capitals' }, { name: 'invalid_name' }],
    [{ name: 'customer_satisfaction_survey_1' }, { name: 'NAME_RESERVED' }],
    [{ body: '  ' }, { body: 'BODY_EMPTY' }],
    [{ body: 'Hello {{name}}, welcome' }, { body: 'BODY_NUMBERS' }],
    [{ body: 'From {{2}} to {{1}} today', samples: ['a', 'b'] }, { body: 'BODY_NUMBERS' }],
    [{ body: 'Hello {{2}} there', samples: ['a'] }, { body: 'BODY_NUMBERS' }],
    [{ body: '{{1}} is here', samples: ['a'] }, { body: 'BODY_EDGES' }],
    [{ body: 'Here is {{1}}', samples: ['a'] }, { body: 'BODY_EDGES' }],
    [{ body: 'Order {{1}}, yes, {{1}} is here', samples: ['a'] }, {}],
    [{ body: 'Order {{1}} to {{2}} today', samples: ['a'] }, { samples: 'invalid_samples' }],
  ])('%j gives %j', (given, expected) => {
    const texts = Object.fromEntries(Object.entries(expected).map(([field, key]) => [field, TEXTS.ERRORS[key].replace('{first}', '{{1}}').replace('{second}', '{{2}}')]));

    expect(problems(given)).toEqual(texts);
  });

  it('counts each variable once, in the order of the text', () => {
    expect(variablesOf('{{2}} {{1}} {{2}} {{x}}')).toEqual([2, 1]);
  });

  it('puts an unknown refusal beside the button', () => {
    expect(fieldOf(refusal(403, { error: 'forbidden' }))).toBe('form');
    expect(fieldOf(new Error('no answer'))).toBe('form');
  });

  it("falls back to Meta's own word for a reason", () => {
    expect(rejectionOf({ status: 'APPROVED', rejected_reason: 'SCAM' })).toBe('');
    expect(rejectionOf({ status: 'REJECTED' })).toBe(TEXTS.REJECTED_PLAIN);
    expect(rejectionOf({ status: 'rejected', rejected_reason: 'SOMETHING_NEW' })).toBe('Meta rejected this template: SOMETHING_NEW');
  });
});
