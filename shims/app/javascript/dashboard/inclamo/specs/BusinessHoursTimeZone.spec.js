// The Business hours page of an inbox whose time zone Chatwoot's list lacks:
// the zone is there to choose, and a save of anything else keeps it.
import { mount, flushPromises } from '@vue/test-utils';
import { createStore } from 'vuex';
import WeeklyAvailability from 'dashboard/routes/dashboard/settings/inbox/components/WeeklyAvailability.vue';
import ChatwootWeeklyAvailability from 'dashboard/routes/dashboard/settings/inbox/components/WeeklyAvailability.chatwoot.vue';
import BusinessDay from 'dashboard/routes/dashboard/settings/inbox/components/BusinessDay.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import { timeZoneOptions } from 'dashboard/routes/dashboard/settings/inbox/helpers/businessHour';

vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));
// The message editor asks for the whole dashboard around it.
vi.mock('dashboard/components/widgets/WootWriter/Editor.vue', () => ({ default: { name: 'WootMessageEditor', render: () => null } }));

const PACIFIC = 'America/Los_Angeles';
const week = [0, 1, 2, 3, 4, 5, 6].map(day => ({
  day_of_week: day,
  closed_all_day: day === 0 || day === 6,
  open_all_day: false,
  open_hour: 9,
  open_minutes: 0,
  close_hour: 17,
  close_minutes: 0,
}));

let saved;

// The page as the inbox's settings show it.
async function open(inbox) {
  saved = [];
  const store = createStore({
    modules: {
      inboxes: {
        namespaced: true,
        getters: { getUIFlags: () => ({ isUpdating: false }) },
        actions: { updateInbox: (_, payload) => saved.push(payload) },
      },
    },
  });
  const wrapper = mount(WeeklyAvailability, {
    props: { inbox: { id: 7, working_hours_enabled: true, out_of_office_message: '', working_hours: week, ...inbox } },
    global: {
      plugins: [store],
      mocks: { $t: key => key },
    },
  });
  await flushPromises();
  return wrapper;
}

const choice = wrapper => wrapper.findComponent(ComboBox);
const zones = wrapper => choice(wrapper).props('options').map(option => option.value);

async function save(wrapper) {
  await wrapper.find('form').trigger('submit');
  await flushPromises();
  return saved.at(-1);
}

describe('the time zone on the Business hours page', () => {
  it.each(['America/Toronto', 'America/Vancouver', 'Asia/Dubai', 'Europe/Oslo', 'Europe/Kyiv'])(
    "offers %s, which Chatwoot's list lacks, and keeps it when something else is saved",
    async timezone => {
      expect(timeZoneOptions().map(option => option.value)).not.toContain(timezone);
      const wrapper = await open({ timezone });

      expect(zones(wrapper)).toEqual([timezone, ...timeZoneOptions().map(option => option.value)]);
      expect(choice(wrapper).props('modelValue')).toBe(timezone);
      expect(choice(wrapper).text()).toContain(timezone);

      await wrapper.setData({ unavailableMessage: 'We answer Monday to Friday.' });
      expect(await save(wrapper)).toMatchObject({ id: 7, timezone, out_of_office_message: 'We answer Monday to Friday.' });
    }
  );

  it('lets the team choose another zone and come back to the first one', async () => {
    const wrapper = await open({ timezone: 'America/Toronto' });

    choice(wrapper).vm.$emit('update:modelValue', 'Asia/Tokyo');
    expect((await save(wrapper)).timezone).toBe('Asia/Tokyo');
    choice(wrapper).vm.$emit('update:modelValue', 'America/Toronto');
    expect((await save(wrapper)).timezone).toBe('America/Toronto');
  });

  it("shows Chatwoot's own list for a zone that is in it", async () => {
    const wrapper = await open({ timezone: 'America/New_York' });

    expect(choice(wrapper).props('options')).toEqual(timeZoneOptions());
    expect((await save(wrapper)).timezone).toBe('America/New_York');
  });

  it('offers UTC once it is the zone of hours that are on, and not for an inbox nobody set hours for', async () => {
    const kept = await open({ timezone: 'UTC' });
    expect((await save(kept)).timezone).toBe('UTC');

    const untouched = await open({ timezone: 'UTC', working_hours_enabled: false });
    await untouched.setData({ isBusinessHoursEnabled: true });
    expect(choice(untouched).props('options')).toEqual(timeZoneOptions());
    expect((await save(untouched)).timezone).toBe(PACIFIC);
  });

  it("is Chatwoot's page in everything else, its scoped styles included", async () => {
    const wrapper = await open({ timezone: 'America/Toronto' });

    expect(ChatwootWeeklyAvailability.__scopeId).toBeTruthy();
    expect(wrapper.attributes(ChatwootWeeklyAvailability.__scopeId)).toBeDefined();
    expect(wrapper.findAllComponents(BusinessDay)).toHaveLength(7);
    expect(wrapper.text()).toContain('INBOX_MGMT.BUSINESS_HOURS.UPDATE');
  });
});
