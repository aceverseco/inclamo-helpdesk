<script setup>
// The personas of the merchant's AI agents on the AI agent page (capability
// agent-personas; docs/ai-connector.md §1.6). They are read from the AI
// service each time the page opens and never kept by the helpdesk. Each agent
// (chat, voice) lists its personas with name, description and state, marks
// the one that opens conversations, and says why a switch that cannot move is
// locked. A switch is saved at once; the AI service's refusal is shown and the
// switch stays as it was. An AI service without the calls is said in words.
import { ref, onMounted } from 'vue';
import InclamoAPI from '../api';
import { t, has } from '../i18n';

const HANDOFF = 'handoff';
const agents = ref([]);
const supported = ref(true);
const loading = ref(true);
const failed = ref('');
const busy = ref('');
const error = ref({ agent: '', text: '' });

const errorText = failure => {
  const data = failure.response?.data || {};
  if (data.error === 'refused' && data.message) return data.message;
  if (data.error && has(`SETTINGS.AI_AGENT.PERSONAS.ERRORS.${data.error}`)) return t(`SETTINGS.AI_AGENT.PERSONAS.ERRORS.${data.error}`);
  return t('SETTINGS.AI_AGENT.PERSONAS.ERRORS.not_answered');
};

const load = async () => {
  loading.value = true;
  failed.value = '';
  try {
    const { data } = await InclamoAPI.getAiPersonas();
    supported.value = data.supported !== false;
    agents.value = data.agents || [];
  } catch (failure) {
    failed.value = errorText(failure);
  } finally {
    loading.value = false;
  }
};

// Why a persona's switch cannot move: `handoff` takes the topics of the
// others; the last persona on besides it stays on; an agent without a
// `handoff` persona, or that routes nothing, has nothing to switch.
const lockOf = (agent, persona) => {
  if (persona.switchable) return '';
  if (persona.slug === HANDOFF) return 'handoff';
  const answering = agent.personas.filter(entry => entry.slug !== HANDOFF);
  const switching = agent.personas.some(entry => entry.slug === HANDOFF) && (answering.length === 1 || agent.personas.some(entry => entry.switchable));
  return switching ? 'last' : 'agent';
};

const toggle = async (agent, persona, event) => {
  const box = event.target;
  if (busy.value || !persona.switchable) {
    box.checked = persona.enabled;
    return;
  }
  busy.value = `${agent.agent_id}:${persona.slug}`;
  error.value = { agent: '', text: '' };
  try {
    const { data } = await InclamoAPI.switchAiPersonas({ agent_id: agent.agent_id, enabled: { [persona.slug]: !persona.enabled } });
    const index = agents.value.findIndex(entry => entry.agent_id === agent.agent_id);
    if (index > -1 && data.agent) agents.value.splice(index, 1, data.agent);
  } catch (failure) {
    error.value = { agent: agent.agent_id, text: errorText(failure) };
    if (failure.response?.data?.error === 'personas_unsupported') supported.value = false;
  } finally {
    busy.value = '';
    // The switch shows the state the AI service holds, whatever was clicked.
    box.checked = (agents.value.find(entry => entry.agent_id === agent.agent_id)?.personas || []).some(entry => entry.slug === persona.slug && entry.enabled);
  }
};

onMounted(load);
</script>

<template>
  <section class="flex flex-col gap-3" data-testid="inclamo-ai-personas">
    <h3 class="font-semibold">{{ t('SETTINGS.AI_AGENT.PERSONAS.TITLE') }}</h3>
    <p class="text-n-slate-11">{{ t('SETTINGS.AI_AGENT.PERSONAS.INTRO') }}</p>
    <p v-if="loading" role="status">{{ t('SETTINGS.AI_AGENT.PERSONAS.LOADING') }}</p>
    <template v-else-if="failed">
      <p role="alert" class="text-n-ruby-11" data-testid="inclamo-ai-personas-failed">{{ failed }}</p>
      <div>
        <button type="button" class="text-n-blue-text" @click="load">{{ t('SETTINGS.AI_AGENT.PERSONAS.RETRY') }}</button>
      </div>
    </template>
    <p v-else-if="!supported" class="p-2 rounded-md bg-n-alpha-black2 text-n-slate-11" data-testid="inclamo-ai-personas-unsupported">
      {{ t('SETTINGS.AI_AGENT.PERSONAS.UNSUPPORTED') }}
    </p>
    <p v-else-if="agents.length === 0" class="text-n-slate-11" data-testid="inclamo-ai-personas-none">{{ t('SETTINGS.AI_AGENT.PERSONAS.NONE') }}</p>
    <template v-else>
      <div
        v-for="agent in agents"
        :key="agent.agent_id"
        class="p-3 border border-n-weak rounded-lg flex flex-col gap-3"
        :data-testid="`inclamo-ai-personas-${agent.channel}`"
        :data-agent="agent.agent_id"
      >
        <h4 class="font-medium">{{ has(`SETTINGS.AI_AGENT.PERSONAS.CHANNEL.${agent.channel}`) ? t(`SETTINGS.AI_AGENT.PERSONAS.CHANNEL.${agent.channel}`) : agent.channel }}</h4>
        <p v-if="error.agent === agent.agent_id" role="alert" class="p-2 rounded-md bg-n-ruby-3 text-n-ruby-11" data-testid="inclamo-ai-personas-error">{{ error.text }}</p>
        <ul class="flex flex-col gap-3">
          <li
            v-for="persona in agent.personas"
            :key="persona.slug"
            class="flex items-start justify-between gap-4"
            :data-testid="`inclamo-ai-persona-${persona.slug}`"
            :data-enabled="String(persona.enabled)"
            :data-starts="String(persona.starts)"
            :data-switchable="String(persona.switchable)"
          >
            <div class="flex flex-col gap-1 min-w-0">
              <span class="flex flex-wrap items-center gap-2">
                <span class="font-medium">{{ persona.name }}</span>
                <span v-if="persona.starts" class="rounded px-1.5 py-0.5 text-xs bg-n-teal-3 text-n-teal-11" data-testid="inclamo-ai-persona-starts">{{ t('SETTINGS.AI_AGENT.PERSONAS.STARTS') }}</span>
              </span>
              <span v-if="persona.description" class="text-n-slate-11">{{ persona.description }}</span>
              <span v-if="lockOf(agent, persona)" class="text-xs text-n-slate-11" data-testid="inclamo-ai-persona-locked" :data-reason="lockOf(agent, persona)">
                {{ t(`SETTINGS.AI_AGENT.PERSONAS.LOCKED.${lockOf(agent, persona)}`) }}
              </span>
            </div>
            <label class="flex items-center gap-2 shrink-0">
              <span class="text-xs text-n-slate-11">
                {{ busy === `${agent.agent_id}:${persona.slug}` ? t('SETTINGS.AI_AGENT.PERSONAS.SAVING') : t(persona.enabled ? 'SETTINGS.AI_AGENT.PERSONAS.ON' : 'SETTINGS.AI_AGENT.PERSONAS.OFF') }}
              </span>
              <input
                type="checkbox"
                role="switch"
                :checked="persona.enabled"
                :aria-checked="String(persona.enabled)"
                :aria-label="persona.name"
                :disabled="!persona.switchable || !!busy"
                @change="toggle(agent, persona, $event)"
              />
            </label>
          </li>
        </ul>
      </div>
    </template>
  </section>
</template>
