<script setup>
// The people the account invited who have not answered yet: the address, the
// role, the last day of the link and whether the letter has not gone yet. An
// administrator sends it again or withdraws the invitation. Not there when nobody
// is waited for.
import { onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useStore } from 'dashboard/composables/store';
import Button from 'dashboard/components-next/button/Button.vue';
import InclamoAPI from '../api';
import { date } from '../format';
import { t } from '../i18n';

const { t: chatwoot } = useI18n();

const invitations = ref([]);
const failed = ref(false);
const busy = ref(null);

const load = async () => {
  try {
    const { data } = await InclamoAPI.getInvitations();
    invitations.value = data.invitations;
    failed.value = false;
  } catch {
    failed.value = true;
  }
};

// The helpdesk says itself why a letter does not go: the account is full or has
// used up its letters of the day, or no mail can leave the helpdesk.
const refusal = ({ response } = {}) => ([402, 429, 503].includes(response?.status) && response.data?.error) || t('WAITING_INVITATIONS.FAILED');

const act = async (id, request, said) => {
  busy.value = id;
  try {
    const { data } = await request(id);
    useAlert(said || data.message);
  } catch (error) {
    useAlert(refusal(error));
  }
  await load();
  busy.value = null;
};

const sendAgain = id => act(id, key => InclamoAPI.sendInvitationAgain(key));
const withdraw = id => act(id, key => InclamoAPI.withdrawInvitation(key), t('WAITING_INVITATIONS.WITHDRAWN'));

const place = ({ role, expires_at: until, letter_waits: letterWaits }) =>
  [
    chatwoot(`AGENT_MGMT.AGENT_TYPES.${role.toUpperCase()}`),
    t('WAITING_INVITATIONS.UNTIL', { date: date(until) }),
    ...(letterWaits ? [t('WAITING_INVITATIONS.LETTER_WAITS')] : []),
  ].join(' · ');

onMounted(load);
// The dialog above has just invited somebody (store/modules/agents.js).
const stopListening = useStore().subscribeAction({
  error: ({ type }, _state, error) => {
    if (type === 'agents/create' && error.invited) load();
  },
});
onBeforeUnmount(stopListening);
</script>

<template>
  <section v-if="invitations.length || failed" class="flex flex-col gap-2 font-inter" aria-labelledby="waiting-invitations">
    <h2 id="waiting-invitations" class="text-heading-2 text-n-slate-12">{{ t('WAITING_INVITATIONS.TITLE') }}</h2>
    <p v-if="failed" class="text-body-main text-n-slate-11" role="alert">{{ t('WAITING_INVITATIONS.LOAD_FAILED') }}</p>
    <template v-else>
      <p class="text-body-main text-n-slate-11">{{ t('WAITING_INVITATIONS.INTRO') }}</p>
      <ul class="divide-y divide-n-weak border-t border-n-weak">
        <li v-for="invitation in invitations" :key="invitation.id" class="flex flex-wrap items-center justify-between gap-4 py-4">
          <div class="flex flex-col gap-1 min-w-0">
            <span class="text-heading-3 text-n-slate-12 break-all">{{ invitation.email }}</span>
            <span class="text-body-main text-n-slate-11">{{ place(invitation) }}</span>
          </div>
          <div class="flex gap-3">
            <Button :label="t('WAITING_INVITATIONS.SEND_AGAIN')" slate faded sm :disabled="busy !== null" @click="sendAgain(invitation.id)" />
            <Button :label="t('WAITING_INVITATIONS.WITHDRAW')" ruby faded sm :disabled="busy !== null" @click="withdraw(invitation.id)" />
          </div>
        </li>
      </ul>
    </template>
  </section>
</template>
