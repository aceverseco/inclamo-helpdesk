<script>
// Stands in for Chatwoot's WeeklyAvailability.vue (kept beside this file as
// WeeklyAvailability.chatwoot.vue), the Business hours page, and is that page
// with one more time zone to choose: the inbox's own, when Chatwoot's list
// lacks it (America/Toronto, Europe/Kyiv). Without it the page shows Pacific
// Time for such an inbox and saves that with any other change.
import WeeklyAvailability from './WeeklyAvailability.chatwoot.vue';

// What every inbox is made with: nobody's choice while its hours are off, so
// the page suggests Chatwoot's own first zone, as before.
const UNCHOSEN = 'UTC';

export default {
  name: 'InclamoWeeklyAvailability',
  extends: WeeklyAvailability,
  // The page's own scoped styles.
  __scopeId: WeeklyAvailability.__scopeId,
  computed: {
    timeZones() {
      const listed = WeeklyAvailability.computed.timeZones.call(this);
      const { timezone: own, working_hours_enabled: hoursAreOn } = this.inbox;
      const chosen = own && (own !== UNCHOSEN || hoursAreOn);
      if (!chosen || listed.some(zone => zone.value === own)) return listed;
      return [{ label: own, value: own }, ...listed];
    },
  },
};
</script>
