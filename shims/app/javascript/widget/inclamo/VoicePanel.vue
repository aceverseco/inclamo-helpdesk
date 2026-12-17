<script setup>
// The voice call of the widget's home screen. Loaded as a chunk of its own
// when the visitor presses "Talk to us" (HomeActions.vue), never before. In
// order: the helpdesk is asked for a session, the media server is joined with
// it, and only then is the microphone turned on, so the browser asks for it
// after the press. From the press on, while the call is being set up and
// while it lasts, the panel says the visitor is talking to an AI agent. The
// orb is ours: a circle in the widget's colour that swells with the agent's
// voice. Every refusal is said in words.
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { Room, RoomEvent, Track } from 'livekit-client';
import { requestSession } from './voiceSession';
import { useWidgetWords } from './i18n';

const emit = defineEmits(['close']);
const { t } = useWidgetWords();
// connecting | live | ended | microphone_blocked | unavailable | too_many
const state = ref('connecting');
const retryAfter = ref(0);
const speaking = ref(false);
const level = ref(0);
const BLOCKED = ['NotAllowedError', 'PermissionDeniedError', 'SecurityError'];
let room = null;
let meter = null;
let left = false;
const players = [];

const SAID = {
  ended: 'INCLAMO_VOICE.ENDED',
  microphone_blocked: 'INCLAMO_VOICE.MICROPHONE_BLOCKED',
  unavailable: 'INCLAMO_VOICE.UNAVAILABLE',
};
const message = computed(() => {
  if (state.value === 'too_many')
    return t('INCLAMO_VOICE.TOO_MANY', { seconds: retryAfter.value });
  return SAID[state.value] ? t(SAID[state.value]) : '';
});
const active = computed(() => ['connecting', 'live'].includes(state.value));
const status = computed(() => {
  if (state.value === 'connecting') return t('INCLAMO_VOICE.CONNECTING');
  return t(
    speaking.value ? 'INCLAMO_VOICE.SPEAKING' : 'INCLAMO_VOICE.LISTENING'
  );
});

function stopMeter() {
  if (meter) clearInterval(meter);
  meter = null;
}

// The agent's voice level, for the orb.
function listen() {
  const agents = room ? [...room.remoteParticipants.values()] : [];
  speaking.value = agents.some(participant => participant.isSpeaking);
  level.value = Math.min(
    1,
    Math.max(0, ...agents.map(participant => participant.audioLevel || 0))
  );
}

async function leave(next) {
  if (next && active.value) state.value = next;
  left = true;
  stopMeter();
  players.splice(0).forEach(element => element.remove());
  const current = room;
  room = null;
  if (current) await current.disconnect().catch(() => {});
}

async function start() {
  const answer = await requestSession();
  if (left) return;
  if (answer.refusal) {
    retryAfter.value = answer.retryAfter || 0;
    state.value = answer.refusal;
    return;
  }
  room = new Room();
  room.on(RoomEvent.TrackSubscribed, track => {
    if (track.kind !== Track.Kind.Audio) return;
    const element = track.attach();
    element.hidden = true;
    document.body.append(element);
    players.push(element);
  });
  room.on(RoomEvent.Disconnected, () => {
    if (!left) leave('ended');
  });
  try {
    await room.connect(
      answer.session.server_url,
      answer.session.participant_token
    );
  } catch {
    await leave('unavailable');
    return;
  }
  if (left) return;
  try {
    await room.localParticipant.setMicrophoneEnabled(true);
  } catch (error) {
    await leave(
      BLOCKED.includes(error?.name) ? 'microphone_blocked' : 'unavailable'
    );
    return;
  }
  if (left) return;
  await room.startAudio().catch(() => {});
  state.value = 'live';
  meter = setInterval(listen, 100);
}

function close() {
  leave('ended');
  emit('close');
}

onMounted(start);
onBeforeUnmount(() => leave());
</script>

<template>
  <section class="inclamo-voice-panel" :aria-label="t('INCLAMO_VOICE.PANEL')">
    <div
      v-if="active"
      class="inclamo-voice-orb"
      :class="{ connecting: state === 'connecting', speaking }"
      :style="{ '--level': level }"
      aria-hidden="true"
    />
    <p v-if="active" class="inclamo-voice-ai">
      {{ t('INCLAMO_VOICE.AI_AGENT') }}
    </p>
    <p v-if="active" role="status" aria-live="polite">{{ status }}</p>
    <p v-else role="alert">{{ message }}</p>
    <button v-if="active" type="button" @click="leave('ended')">
      {{ t('INCLAMO_VOICE.END') }}
    </button>
    <button v-else type="button" @click="close">
      {{ t('INCLAMO_VOICE.CLOSE') }}
    </button>
  </section>
</template>

<style scoped>
.inclamo-voice-panel {
  display: grid;
  justify-items: center;
  gap: 12px;
  border: 1px solid
    color-mix(in srgb, var(--widget-color, #1f93ff) 28%, transparent);
  border-radius: 12px;
  padding: 18px 14px;
  text-align: center;
  font-size: 14px;
}
.inclamo-voice-orb {
  width: 72px;
  height: 72px;
  border-radius: 50%;
  background: radial-gradient(
    circle at 35% 30%,
    #fff 0%,
    color-mix(in srgb, var(--widget-color, #1f93ff) 55%, #fff) 35%,
    var(--widget-color, #1f93ff) 100%
  );
  box-shadow: 0 0 calc(12px + var(--level, 0) * 28px)
    color-mix(in srgb, var(--widget-color, #1f93ff) 55%, transparent);
  transform: scale(calc(1 + var(--level, 0) * 0.35));
  transition:
    transform 90ms linear,
    box-shadow 90ms linear;
}
.inclamo-voice-orb.connecting {
  animation: inclamo-voice-breathe 1.6s ease-in-out infinite;
}
@keyframes inclamo-voice-breathe {
  50% {
    transform: scale(0.9);
    opacity: 0.7;
  }
}
@media (prefers-reduced-motion: reduce) {
  .inclamo-voice-orb {
    transition: none;
    animation: none;
  }
}
button {
  border: 1px solid
    color-mix(in srgb, var(--widget-color, #1f93ff) 28%, transparent);
  border-radius: 12px;
  padding: 10px 14px;
  background: color-mix(in srgb, var(--widget-color, #1f93ff) 7%, transparent);
  color: inherit;
}
button:focus-visible {
  outline: 2px solid var(--widget-color, #1f93ff);
  outline-offset: 2px;
}
</style>
