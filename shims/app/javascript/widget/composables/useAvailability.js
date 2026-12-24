// Stands in for Chatwoot's useAvailability.js (kept as
// useAvailability.chatwoot.js), which knows the team's people and their hours.
// Where the account's AI agent answers in the inbox
// (custom/app/views/widgets/show.html.erb), the header and the home screen's
// card, which use this one, are online at any hour, as the agent is. The hours
// stay the team's: what goes by them, such as a campaign for business hours
// only, asks Chatwoot's own composable (App.vue).
import { computed } from 'vue';
import { useAvailability as useTeamAvailability } from './useAvailability.chatwoot';

export function useAvailability(agents = []) {
  const team = useTeamAvailability(agents);
  const aiAgentAnswers = computed(
    () => team.channelConfig.value.aiAgentAnswers === true
  );

  return {
    ...team,
    isOnline: computed(() => aiAgentAnswers.value || team.isOnline.value),
    isInWorkingHours: computed(
      () => aiAgentAnswers.value || team.isInWorkingHours.value
    ),
  };
}
