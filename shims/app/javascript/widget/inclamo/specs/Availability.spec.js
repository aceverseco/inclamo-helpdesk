import { mount } from '@vue/test-utils';
import { vi, describe, it, expect, beforeEach } from 'vitest';
import App from 'widget/App.vue';
import AvailabilityContainer from 'widget/components/Availability/AvailabilityContainer.vue';

vi.mock('vue-router', () => ({ useRouter: () => ({}) }));
vi.mock('widget/composables/useDarkMode', () => ({ useDarkMode: () => ({}) }));
vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));
vi.mock('dashboard/composables/store.js', () => ({
  useMapGetter: () => ({ value: '' }),
}));

const teammate = { id: 1, name: 'Alex Example', avatar_url: '' };

// A day the team does not work, whatever the day the tests run on.
const closedWeek = [0, 1, 2, 3, 4, 5, 6].map(day => ({
  day_of_week: day,
  closed_all_day: true,
  open_all_day: false,
}));

const openWidget = ({ agents = [], ...channel } = {}) => {
  window.chatwootWebChannel = {
    workingHoursEnabled: true,
    workingHours: closedWeek,
    timezone: 'UTC',
    utcOffset: '+00:00',
    replyTime: 'in_a_day',
    ...channel,
  };
  return mount(AvailabilityContainer, {
    props: { agents },
    global: { stubs: { GroupedAvatars: true } },
  }).text();
};

// What the widget goes by when it decides on campaigns for business hours only.
const campaignHours = () =>
  mount({ setup: App.setup, render: () => null }).vm.isInWorkingHours;

describe('The widget says who is here now', () => {
  beforeEach(() => {
    window.chatwootWebChannel = {};
  });

  it('is online outside business hours where the AI agent answers', () => {
    const text = openWidget({ aiAgentAnswers: true });

    expect(text).toContain('TEAM_AVAILABILITY.ONLINE');
    expect(text).toContain('REPLY_TIME.IN_A_DAY');
  });

  it('is online with nobody of the team there where the AI agent answers', () => {
    const text = openWidget({
      aiAgentAnswers: true,
      workingHoursEnabled: false,
    });

    expect(text).toContain('TEAM_AVAILABILITY.ONLINE');
    expect(text).toContain('REPLY_TIME.IN_A_DAY');
  });

  it('shows the team and its hours where the AI agent does not answer', () => {
    expect(openWidget({ aiAgentAnswers: false, agents: [teammate] })).toContain(
      'TEAM_AVAILABILITY.OFFLINE'
    );
    expect(openWidget({ workingHoursEnabled: false })).toContain(
      'TEAM_AVAILABILITY.OFFLINE'
    );
    expect(
      openWidget({ workingHoursEnabled: false, agents: [teammate] })
    ).toContain('TEAM_AVAILABILITY.ONLINE');
  });

  it('keeps the hours of campaigns the hours of the team', () => {
    openWidget({ aiAgentAnswers: true });
    expect(campaignHours()).toBe(false);

    openWidget({
      aiAgentAnswers: true,
      workingHours: closedWeek.map(day => ({
        ...day,
        closed_all_day: false,
        open_all_day: true,
      })),
    });
    expect(campaignHours()).toBe(true);
  });
});
