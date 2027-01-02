<script setup>
// The voice call of the widget's home screen. Loaded as a chunk of its own
// when the visitor presses "Talk to us" (HomeActions.vue), never before. In
// order: the helpdesk is asked for a session, the media server is joined with
// it, and only then is the microphone turned on, so the browser asks for it
// after the press. From the press on, while the call is being set up and
// while it lasts, the panel says the visitor is talking to an AI agent, or to
// an automated assistant where the account has no store. The orb (VoiceOrb.vue)
// is the call's button, as on inclamo.com: pressed during the call it ends it,
// pressed after the call it calls again. At most one call is alive: a call that
// was ended while it was being set up closes whatever its setup still opens.
// Every refusal is said in words.
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { Room, RoomEvent, Track } from 'livekit-client';
import { requestSession } from './voiceSession';
import { answeredByAssistant, useWidgetWords } from './i18n';
import VoiceOrb from './VoiceOrb.vue';
import { FALLBACK_COLOR, orbColorOf } from './orbColor';

const emit = defineEmits(['close']);
const { t } = useWidgetWords();
// connecting | live | ended | microphone_blocked | unavailable | too_many
const state = ref('connecting');
const retryAfter = ref(0);
const speaking = ref(false);
const level = ref(0);
// Whether the agent has dropped out of a call under way and is waited for.
const agentGone = ref(false);
// Whether the browser holds the agent's voice back until the visitor presses.
const soundBlocked = ref(false);
const BLOCKED = ['NotAllowedError', 'PermissionDeniedError', 'SecurityError'];
// How long the agent may take to join, as LiveKit's own web components wait.
const AGENT_WAIT = 20000;
const panel = ref(null);
const orbColor = ref(FALLBACK_COLOR);
// The call the panel is in, { room, microphone }, or null.
let call = null;
let meter = null;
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
// Nobody listens: the call is being set up, or its agent is gone.
const waiting = computed(() => state.value === 'connecting' || agentGone.value);
const orbState = computed(() => {
  if (waiting.value) return 'connecting';
  if (state.value !== 'live') return 'idle';
  return speaking.value ? 'speaking' : 'listening';
});
const status = computed(() => {
  if (waiting.value) return t('INCLAMO_VOICE.CONNECTING');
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
  const agents = call ? [...call.room.remoteParticipants.values()] : [];
  speaking.value = agents.some(participant => participant.isSpeaking);
  level.value = Math.min(
    1,
    Math.max(0, ...agents.map(participant => participant.audioLevel || 0))
  );
}

// Whether the agent is in the room, now or before it is waited for too long.
function agentJoins(room) {
  if (room.remoteParticipants.size) return true;
  return new Promise(resolve => {
    const late = setTimeout(() => resolve(false), AGENT_WAIT);
    room.once(RoomEvent.ParticipantConnected, () => {
      clearTimeout(late);
      resolve(true);
    });
  });
}

// The microphone goes off first: leaving the room waits for the network.
async function hangUp({ room, microphone }) {
  microphone?.stop();
  await room?.disconnect().catch(() => {});
}

async function leave(next) {
  if (next && active.value) state.value = next;
  stopMeter();
  agentGone.value = false;
  soundBlocked.value = false;
  players.splice(0).forEach(element => element.remove());
  const ended = call;
  call = null;
  if (ended) await hangUp(ended);
}

async function start() {
  const mine = { room: null, microphone: null };
  const over = () => call !== mine;
  call = mine;
  const answer = await requestSession();
  if (over()) return;
  if (answer.refusal) {
    retryAfter.value = answer.retryAfter || 0;
    state.value = answer.refusal;
    return;
  }
  const room = new Room();
  mine.room = room;
  room.on(RoomEvent.TrackSubscribed, track => {
    if (over() || track.kind !== Track.Kind.Audio) return;
    const element = track.attach();
    element.hidden = true;
    document.body.append(element);
    players.push(element);
  });
  const readSound = () => {
    if (!over()) soundBlocked.value = !room.canPlaybackAudio;
  };
  // Until the microphone is there the client also says that the sound is held
  // back while its audio only starts: no sound was refused yet.
  room.on(RoomEvent.AudioPlaybackStatusChanged, () => {
    if (mine.microphone) readSound();
  });
  // An agent that drops out of a call is waited for as at the start: the
  // client says that everybody is gone when it joins the room anew, too. The
  // call stays live meanwhile, since an agent that ends it may leave just
  // before the room closes, and that call has ended.
  room.on(RoomEvent.ParticipantDisconnected, async () => {
    if (over() || state.value !== 'live') return;
    if (agentGone.value || room.remoteParticipants.size) return;
    agentGone.value = true;
    const back = await agentJoins(room);
    if (over()) return;
    agentGone.value = false;
    if (!back) await leave('ended');
  });
  // The client says "disconnected" for a join that failed too, before the join
  // itself is refused: a call that never began has not ended.
  room.on(RoomEvent.Disconnected, () => {
    if (!over()) leave(state.value === 'live' ? 'ended' : 'unavailable');
  });
  try {
    await room.connect(
      answer.session.server_url,
      answer.session.participant_token
    );
  } catch {
    if (!over()) await leave('unavailable');
    return;
  }
  if (over()) {
    await hangUp(mine);
    return;
  }
  try {
    [mine.microphone] = await room.localParticipant.createTracks({
      audio: true,
    });
    if (!over()) await room.localParticipant.publishTrack(mine.microphone);
  } catch (error) {
    if (!over())
      await leave(
        BLOCKED.includes(error?.name) ? 'microphone_blocked' : 'unavailable'
      );
    return;
  }
  if (over()) {
    await hangUp(mine);
    return;
  }
  // A refusal to play is read from the room once it has tried.
  room
    .startAudio()
    .catch(() => {})
    .then(readSound);
  const joined = await agentJoins(room);
  if (over()) return;
  if (!joined) {
    await leave('unavailable');
    return;
  }
  state.value = 'live';
  meter = setInterval(listen, 100);
}

function turnSoundOn() {
  call?.room.startAudio().catch(() => {});
}

function again() {
  if (active.value) return;
  level.value = 0;
  speaking.value = false;
  state.value = 'connecting';
  start();
}

function press() {
  if (active.value) leave('ended');
  else again();
}

function close() {
  leave('ended');
  emit('close');
}

onMounted(() => {
  if (panel.value && typeof getComputedStyle === 'function')
    orbColor.value = orbColorOf(
      getComputedStyle(panel.value).getPropertyValue('--widget-color')
    );
  start();
});
onBeforeUnmount(() => leave());
</script>

<template>
  <section ref="panel" class="inclamo-voice-panel" :aria-label="t('INCLAMO_VOICE.PANEL')">
    <button
      v-if="active || state === 'ended'"
      type="button"
      class="inclamo-voice-orb"
      :class="{ connecting: waiting, speaking }"
      :style="{ '--level': level }"
      :aria-label="t(active ? 'INCLAMO_VOICE.END' : 'INCLAMO_VOICE.AGAIN')"
      :aria-pressed="active"
      @click="press"
    >
      <span class="orb-plate" aria-hidden="true" />
      <span class="orb-light" aria-hidden="true">
        <VoiceOrb :state="orbState" :level="level" :color="orbColor" />
      </span>
      <span class="orb-glyph" aria-hidden="true">
        <svg
          v-if="waiting"
          class="spin"
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          stroke-width="2"
          stroke-linecap="round"
        >
          <path d="M21 12a9 9 0 1 1-6.219-8.56" />
        </svg>
        <svg
          v-else-if="active"
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          stroke-width="2"
          stroke-linejoin="round"
        >
          <rect x="6" y="6" width="12" height="12" rx="2" />
        </svg>
        <svg
          v-else
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          stroke-width="2"
          stroke-linecap="round"
          stroke-linejoin="round"
        >
          <path d="M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3Z" />
          <path d="M19 10v2a7 7 0 0 1-14 0v-2" />
          <line x1="12" x2="12" y1="19" y2="22" />
        </svg>
      </span>
    </button>
    <template v-if="active">
      <p class="inclamo-voice-ai">
        {{
          answeredByAssistant()
            ? t('INCLAMO_VOICE.ASSISTANT')
            : t('INCLAMO_VOICE.AI_AGENT')
        }}
      </p>
      <p role="status" aria-live="polite" class="voice-status">{{ status }}</p>
      <div v-if="soundBlocked" role="alert">
        <button type="button" class="voice-close" @click="turnSoundOn">
          {{ t('INCLAMO_VOICE.SOUND_OFF') }}
        </button>
      </div>
      <p class="voice-hint">{{ t('INCLAMO_VOICE.TAP_TO_END') }}</p>
    </template>
    <template v-else>
      <p role="alert" class="voice-message">{{ message }}</p>
      <button type="button" class="voice-close" @click="close">
        {{ t('INCLAMO_VOICE.CLOSE') }}
      </button>
    </template>
  </section>
</template>

<style scoped>
.inclamo-voice-panel {
  display: grid;
  justify-items: center;
  gap: 6px;
  border-radius: 12px;
  padding: 14px 14px 16px;
  background: #fff;
  box-shadow:
    0 0 0 1px rgba(34, 42, 53, 0.08),
    0 12px 28px -18px rgba(50, 50, 93, 0.35);
  text-align: center;
  font-size: 14px;
}
.inclamo-voice-orb {
  position: relative;
  display: flex;
  align-items: center;
  justify-content: center;
  width: 148px;
  height: 148px;
  margin-bottom: 4px;
  border: 0;
  border-radius: 50%;
  padding: 0;
  background: transparent;
  cursor: pointer;
  transition: transform 150ms ease;
}
.inclamo-voice-orb:hover {
  transform: scale(1.03);
}
.inclamo-voice-orb:active {
  transform: scale(0.98);
}
.inclamo-voice-orb:focus-visible {
  outline: 2px solid var(--widget-color, #1f93ff);
  outline-offset: 3px;
}
.orb-plate {
  position: absolute;
  inset: 0;
  border-radius: 50%;
  background: #fff;
  box-shadow:
    0 0 0 1px rgba(34, 42, 53, 0.08),
    0 30px 45px -30px rgba(50, 50, 93, 0.18);
}
.orb-light {
  position: absolute;
  inset: 6px;
  overflow: hidden;
  border-radius: 50%;
  mask-image: radial-gradient(circle, #000 60%, transparent 72%);
}
.orb-glyph {
  position: relative;
  display: flex;
  align-items: center;
  justify-content: center;
  width: 40px;
  height: 40px;
  border-radius: 50%;
  background: rgba(255, 255, 255, 0.88);
  color: #1f2937;
  box-shadow:
    0 0 0 1px rgba(34, 42, 53, 0.06),
    0 6px 14px -6px rgba(50, 50, 93, 0.3);
  backdrop-filter: blur(4px);
}
.inclamo-voice-orb:hover .orb-glyph {
  background: #fff;
}
.orb-glyph svg {
  width: 18px;
  height: 18px;
}
.spin {
  animation: inclamo-voice-spin 0.9s linear infinite;
}
@keyframes inclamo-voice-spin {
  to {
    transform: rotate(360deg);
  }
}
@media (prefers-reduced-motion: reduce) {
  .spin {
    animation: none;
  }
  .inclamo-voice-orb {
    transition: none;
  }
}
.voice-status {
  font-size: 15px;
  font-weight: 500;
  color: #1f2937;
}
.voice-hint {
  font-size: 12px;
  color: #6b7280;
}
.voice-message {
  max-width: 300px;
  color: #374151;
}
.voice-close {
  margin-top: 6px;
  border: 1px solid
    color-mix(in srgb, var(--widget-color, #1f93ff) 28%, transparent);
  border-radius: 12px;
  padding: 8px 14px;
  background: color-mix(in srgb, var(--widget-color, #1f93ff) 7%, transparent);
  color: inherit;
}
.voice-close:hover {
  background: color-mix(in srgb, var(--widget-color, #1f93ff) 15%, transparent);
}
.voice-close:focus-visible {
  outline: 2px solid var(--widget-color, #1f93ff);
  outline-offset: 2px;
}
</style>
