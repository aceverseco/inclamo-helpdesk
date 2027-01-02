import { config, mount, flushPromises } from '@vue/test-utils';
import { vi, describe, it, expect, beforeEach, afterEach } from 'vitest';
import { createI18n } from 'vue-i18n';
import VoicePanel from '../VoicePanel.vue';
import { pageOrigin } from '../voiceSession';
import { orbColorOf } from '../orbColor';

// The widget's dictionary as the widget starts it, in English, here without
// Chatwoot's texts: the panel adds its own words.
const i18n = createI18n({
  legacy: false,
  locale: 'en',
  messages: {},
  missingWarn: false,
  fallbackWarn: false,
});
config.global.plugins = [i18n];
const AI_LINE = "You're talking to an AI agent.";

// A fake media room in place of the LiveKit client: it records the order of
// the calls and fails, or waits, where a test asks it to. The agent is in the
// room unless a test keeps it out.
const fake = vi.hoisted(() => {
  const state = {
    calls: [],
    rooms: [],
    microphones: [],
    connect: null,
    disconnectedFirst: false,
    microphone: null,
    beforeMicrophone: null,
    agentAway: false,
    soundRefused: false,
    soundStartsLate: false,
    waits: {},
  };
  class Room {
    constructor() {
      this.handlers = {};
      this.joined = false;
      this.canPlaybackAudio = true;
      this.remoteParticipants = new Map();
      if (!state.agentAway) this.remoteParticipants.set('agent', {});
      this.localParticipant = {
        createTracks: async options => {
          state.beforeMicrophone?.();
          state.calls.push(['microphone', options.audio]);
          await state.waits.microphone;
          if (state.microphone) throw state.microphone;
          const track = { on: true };
          track.stop = () => {
            track.on = false;
          };
          state.microphones.push(track);
          return [track];
        },
        publishTrack: async () => {
          state.calls.push(['publish']);
          await state.waits.publish;
        },
      };
      state.rooms.push(this);
    }

    on(event, handler) {
      this.handlers[event] = handler;
      return this;
    }

    once(event, handler) {
      return this.on(event, (...args) => {
        delete this.handlers[event];
        handler(...args);
      });
    }

    async connect(url, token) {
      state.calls.push(['connect', url, token]);
      if (state.soundStartsLate) {
        this.canPlaybackAudio = false;
        this.handlers.AudioPlaybackStatusChanged?.();
      }
      if (state.connect) {
        if (state.disconnectedFirst) this.handlers.Disconnected?.();
        throw state.connect;
      }
      await state.waits.connect;
      this.joined = true;
    }

    async startAudio() {
      state.calls.push(['audio']);
      if (this.canPlaybackAudio === state.soundRefused) {
        this.canPlaybackAudio = !state.soundRefused;
        this.handlers.AudioPlaybackStatusChanged?.();
      }
      if (state.soundRefused) throw new Error('NotAllowedError');
    }

    async disconnect() {
      state.calls.push(['disconnect']);
      await state.waits.disconnect;
      this.joined = false;
      this.handlers.Disconnected?.();
    }
  }
  return { state, Room, post: vi.fn() };
});
vi.mock('livekit-client', () => ({
  Room: fake.Room,
  RoomEvent: {
    TrackSubscribed: 'TrackSubscribed',
    Disconnected: 'Disconnected',
    ParticipantConnected: 'ParticipantConnected',
    ParticipantDisconnected: 'ParticipantDisconnected',
    AudioPlaybackStatusChanged: 'AudioPlaybackStatusChanged',
  },
  Track: { Kind: { Audio: 'audio' } },
}));
vi.mock('widget/helpers/axios', () => ({ API: { post: fake.post } }));

const session = {
  server_url: 'wss://media.example.test',
  participant_token: 'session-token-for-tests',
  room: 'web-room-1',
};
const refusal = (status, data = {}) =>
  Object.assign(new Error('refused'), { response: { status, data } });
const text = wrapper => wrapper.text().replace(/\s+/g, ' ');
const joined = () => fake.state.rooms.filter(room => room.joined);
const listening = () => fake.state.microphones.filter(track => track.on);
// The media client's word that the agent is in the room, or gone from it.
const agentComes = room => {
  room.remoteParticipants.set('agent', {});
  room.handlers.ParticipantConnected?.();
};
const agentGoes = room => {
  room.remoteParticipants.delete('agent');
  room.handlers.ParticipantDisconnected?.();
};

beforeEach(() => {
  fake.state.calls = [];
  fake.state.rooms = [];
  fake.state.microphones = [];
  fake.state.agentAway = false;
  fake.state.soundRefused = false;
  fake.state.soundStartsLate = false;
  fake.state.waits = {};
  fake.state.connect = null;
  fake.state.disconnectedFirst = false;
  fake.state.microphone = null;
  fake.state.beforeMicrophone = null;
  i18n.global.locale.value = 'en';
  fake.post.mockReset();
  fake.post.mockImplementation(async (...args) => {
    fake.state.calls.push(['session', ...args]);
    await fake.state.waits.session;
    return { data: session };
  });
});
afterEach(() => {
  vi.useRealTimers();
  delete window.chatwootWebChannel;
});

describe('Voice panel of the widget', () => {
  it('asks its helpdesk for a session, joins it, and only then turns the microphone on', async () => {
    const wrapper = mount(VoicePanel);
    expect(text(wrapper)).toContain('Connecting…');
    await flushPromises();

    expect(fake.state.calls.map(call => call[0])).toEqual([
      'session',
      'connect',
      'microphone',
      'publish',
      'audio',
    ]);
    const [, url, body] = fake.state.calls[0];
    expect(url).toBe(
      `/api/v1/widget/inclamo/voice_sessions${window.location.search}`
    );
    expect(body).toEqual({
      page_origin: expect.any(String),
      time_zone: expect.any(String),
    });
    expect(fake.state.calls[1]).toEqual([
      'connect',
      'wss://media.example.test',
      'session-token-for-tests',
    ]);
    expect(fake.state.calls[2]).toEqual(['microphone', true]);
    expect(text(wrapper)).toContain('Listening…');
    const orb = wrapper.find('button.inclamo-voice-orb');
    expect(orb.attributes('aria-label')).toBe('End call');
    expect(orb.attributes('aria-pressed')).toBe('true');
    expect(text(wrapper)).toContain('Tap the orb to end the call.');
  });

  it('says the visitor is talking to an AI agent before the microphone is asked for', async () => {
    let wrapper;
    let shownAtMicrophone = '';
    fake.state.beforeMicrophone = () => {
      shownAtMicrophone = text(wrapper);
    };
    wrapper = mount(VoicePanel);
    expect(wrapper.find('.inclamo-voice-ai').text()).toBe(AI_LINE);
    await flushPromises();

    expect(fake.state.calls.map(call => call[0])).toContain('microphone');
    expect(shownAtMicrophone).toContain(AI_LINE);
    expect(text(wrapper)).toContain(AI_LINE);
  });

  it('names an automated assistant on the site of an account without a store', () => {
    window.chatwootWebChannel = { withoutStore: true };
    const said = () => mount(VoicePanel).find('.inclamo-voice-ai').text();
    expect(said()).toBe("You're talking to an automated assistant.");
    i18n.global.locale.value = 'uk';
    expect(said()).toBe('Ви розмовляєте з автоматичним помічником.');
  });

  it('says the microphone is blocked when the browser refuses it, and leaves the call', async () => {
    fake.state.microphone = Object.assign(new Error('denied'), {
      name: 'NotAllowedError',
    });
    const wrapper = mount(VoicePanel);
    await flushPromises();

    expect(wrapper.find('[role="alert"]').text()).toContain(
      'The microphone is blocked'
    );
    expect(fake.state.calls.at(-1)).toEqual(['disconnect']);
    await wrapper.find('button').trigger('click');
    expect(wrapper.emitted('close')).toHaveLength(1);
  });

  it('says when to try again after a cap, without joining anything', async () => {
    fake.post.mockRejectedValue(refusal(429, { retry_after: 120 }));
    const wrapper = mount(VoicePanel);
    await flushPromises();

    expect(wrapper.find('[role="alert"]').text()).toBe(
      'Too many calls right now. Try again in 120 s.'
    );
    expect(fake.state.rooms).toHaveLength(0);
  });

  it('says voice is not available after a refusal, a failed join or another microphone error', async () => {
    fake.post.mockRejectedValue(refusal(403, { error: 'foreign_site' }));
    let wrapper = mount(VoicePanel);
    await flushPromises();
    expect(wrapper.find('[role="alert"]').text()).toContain(
      'Voice is not available now'
    );
    expect(fake.state.rooms).toHaveLength(0);

    fake.post.mockResolvedValue({ data: session });
    fake.state.connect = new Error('could not reach the media server');
    wrapper = mount(VoicePanel);
    await flushPromises();
    expect(wrapper.find('[role="alert"]').text()).toContain(
      'Voice is not available now'
    );
    expect(fake.state.calls.some(call => call[0] === 'microphone')).toBe(false);

    fake.state.connect = null;
    fake.state.microphone = Object.assign(new Error('busy'), {
      name: 'NotReadableError',
    });
    wrapper = mount(VoicePanel);
    await flushPromises();
    expect(wrapper.find('[role="alert"]').text()).toContain(
      'Voice is not available now'
    );
  });

  it('says voice is not available when the room reports a failed join as a disconnection', async () => {
    fake.state.connect = new Error('could not reach the media server');
    fake.state.disconnectedFirst = true;
    const wrapper = mount(VoicePanel);
    await flushPromises();

    expect(wrapper.find('[role="alert"]').text()).toContain(
      'Voice is not available now'
    );
    expect(fake.state.calls.some(call => call[0] === 'microphone')).toBe(false);
  });

  it('says the call has ended when a call under way is cut off', async () => {
    const wrapper = mount(VoicePanel);
    await flushPromises();
    fake.state.rooms[0].handlers.Disconnected();
    await flushPromises();

    expect(wrapper.find('[role="alert"]').text()).toBe('The call has ended.');
  });

  it('ends the call with the orb, calls again with it, and leaves the call when the panel goes away', async () => {
    const wrapper = mount(VoicePanel);
    await flushPromises();
    expect(listening()).toHaveLength(1);
    // The microphone goes off even while the media server is slow to answer.
    fake.state.waits.disconnect = new Promise(() => {});
    await wrapper.find('button.inclamo-voice-orb').trigger('click');
    await flushPromises();

    expect(listening()).toHaveLength(0);
    expect(fake.state.calls.at(-1)).toEqual(['disconnect']);
    expect(wrapper.find('[role="alert"]').text()).toBe('The call has ended.');
    const orb = wrapper.find('button.inclamo-voice-orb');
    expect(orb.attributes('aria-label')).toBe('Call again');
    expect(orb.attributes('aria-pressed')).toBe('false');

    fake.state.calls = [];
    await orb.trigger('click');
    expect(text(wrapper)).toContain('Connecting…');
    await flushPromises();
    expect(fake.state.calls.map(call => call[0])).toEqual([
      'session',
      'connect',
      'microphone',
      'publish',
      'audio',
    ]);
    expect(text(wrapper)).toContain('Listening…');
    expect(fake.state.rooms).toHaveLength(2);

    fake.state.calls = [];
    const other = mount(VoicePanel);
    await flushPromises();
    other.unmount();
    expect(fake.state.calls.at(-1)).toEqual(['disconnect']);
    wrapper.unmount();
  });

  it.each(['session', 'connect', 'microphone', 'publish'])(
    'leaves one call at most when a call is ended waiting for its %s and called again at once',
    async step => {
      let go;
      fake.state.waits[step] = new Promise(resolve => {
        go = resolve;
      });
      const wrapper = mount(VoicePanel);
      await flushPromises();
      const orb = wrapper.find('button.inclamo-voice-orb');
      await orb.trigger('click');
      expect(text(wrapper)).toContain('The call has ended.');
      delete fake.state.waits[step];
      await orb.trigger('click');
      await flushPromises();
      go();
      await flushPromises();

      expect(text(wrapper)).toContain('Listening…');
      expect(joined()).toHaveLength(1);
      expect(joined()[0]).toBe(fake.state.rooms.at(-1));
      expect(listening()).toHaveLength(1);

      await orb.trigger('click');
      await flushPromises();
      expect(joined()).toHaveLength(0);
      expect(listening()).toHaveLength(0);
    }
  );

  it('says it listens only once the agent is in the room', async () => {
    fake.state.agentAway = true;
    const wrapper = mount(VoicePanel);
    await flushPromises();
    expect(text(wrapper)).toContain('Connecting…');

    const [room] = fake.state.rooms;
    room.remoteParticipants.set('agent', {});
    room.handlers.ParticipantConnected();
    await flushPromises();
    expect(text(wrapper)).toContain('Listening…');
  });

  it('leaves and says voice is not available when the agent does not join', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
    fake.state.agentAway = true;
    const wrapper = mount(VoicePanel);
    await vi.advanceTimersByTimeAsync(19000);
    expect(text(wrapper)).toContain('Connecting…');
    await vi.advanceTimersByTimeAsync(1000);

    expect(wrapper.find('[role="alert"]').text()).toContain(
      'Voice is not available now'
    );
    expect(joined()).toHaveLength(0);
    expect(listening()).toHaveLength(0);
  });

  it('waits for an agent that drops out of a call, and goes on when it is back', async () => {
    const wrapper = mount(VoicePanel);
    await flushPromises();
    expect(text(wrapper)).toContain('Listening…');

    // As at a full reconnect too: everybody is gone first, then back.
    const [room] = fake.state.rooms;
    for (let times = 0; times < 2; times += 1) {
      agentGoes(room);
      // eslint-disable-next-line no-await-in-loop
      await flushPromises();
      expect(text(wrapper)).toContain('Connecting…');
      expect(text(wrapper)).not.toContain('Listening…');
      expect(joined()).toEqual([room]);
      expect(listening()).toHaveLength(1);

      agentComes(room);
      // eslint-disable-next-line no-await-in-loop
      await flushPromises();
      expect(text(wrapper)).toContain('Listening…');
    }
    expect(fake.state.rooms).toHaveLength(1);
    wrapper.unmount();
  });

  it('ends the call when the agent that dropped out does not come back', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
    const wrapper = mount(VoicePanel);
    await vi.advanceTimersByTimeAsync(0);
    agentGoes(fake.state.rooms[0]);
    await vi.advanceTimersByTimeAsync(19000);
    expect(text(wrapper)).toContain('Connecting…');
    await vi.advanceTimersByTimeAsync(1000);

    expect(wrapper.find('[role="alert"]').text()).toBe('The call has ended.');
    expect(joined()).toHaveLength(0);
    expect(listening()).toHaveLength(0);
  });

  it('says the call has ended when the agent is gone just before the room closes', async () => {
    const wrapper = mount(VoicePanel);
    await flushPromises();
    const [room] = fake.state.rooms;
    agentGoes(room);
    await flushPromises();
    room.handlers.Disconnected();
    await flushPromises();
    expect(wrapper.find('[role="alert"]').text()).toBe('The call has ended.');

    // The next call begins anew, whatever the last one waited for.
    await wrapper.find('button.inclamo-voice-orb').trigger('click');
    await flushPromises();
    expect(text(wrapper)).toContain('Listening…');
    wrapper.unmount();
  });

  it('says when the browser holds the sound back, and turns it on with a press', async () => {
    fake.state.soundRefused = true;
    const wrapper = mount(VoicePanel);
    await flushPromises();
    const sound = () => wrapper.find('[role="alert"] button');
    expect(text(wrapper)).toContain('Listening…');
    expect(sound().text()).toBe('The sound is off. Press to turn it on.');

    fake.state.soundRefused = false;
    await sound().trigger('click');
    await flushPromises();
    expect(sound().exists()).toBe(false);
    expect(text(wrapper)).toContain('Listening…');
  });

  it('does not say that the sound is off while the sound only starts', async () => {
    fake.state.soundStartsLate = true;
    let go;
    fake.state.waits.microphone = new Promise(resolve => {
      go = resolve;
    });
    const wrapper = mount(VoicePanel);
    await flushPromises();
    expect(text(wrapper)).toContain('Connecting…');
    expect(text(wrapper)).not.toContain('The sound is off');

    go();
    await flushPromises();
    expect(text(wrapper)).toContain('Listening…');
    expect(text(wrapper)).not.toContain('The sound is off');
    wrapper.unmount();
  });

  it('says that the sound is off when it was held back from the start and is refused after the microphone', async () => {
    fake.state.soundStartsLate = true;
    // The client has said it already, so it does not say it again.
    fake.state.soundRefused = true;
    const wrapper = mount(VoicePanel);
    await flushPromises();
    expect(text(wrapper)).toContain('The sound is off. Press to turn it on.');
    wrapper.unmount();
  });

  it('shows no orb after a refusal, only the words and a way to close', async () => {
    fake.post.mockRejectedValue(refusal(403, { error: 'foreign_site' }));
    const wrapper = mount(VoicePanel);
    await flushPromises();
    expect(wrapper.find('.inclamo-voice-orb').exists()).toBe(false);
    expect(wrapper.find('button').text()).toBe('Close');
  });

  it("swells the orb with the agent's voice", async () => {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    const wrapper = mount(VoicePanel);
    await flushPromises();
    fake.state.rooms[0].remoteParticipants.set('agent', {
      audioLevel: 0.8,
      isSpeaking: true,
    });
    vi.advanceTimersByTime(100);
    await flushPromises();

    expect(wrapper.find('.inclamo-voice-orb').attributes('style')).toContain(
      '--level: 0.8'
    );
    expect(text(wrapper)).toContain('Speaking…');
    wrapper.unmount();
  });

  it('speaks Ukrainian in a Ukrainian widget', async () => {
    i18n.global.locale.value = 'uk';
    const live = mount(VoicePanel);
    expect(live.find('.inclamo-voice-ai').text()).toBe(
      'Ви розмовляєте із ШІ-агентом.'
    );
    await flushPromises();
    live.unmount();

    fake.post.mockRejectedValue(refusal(429, { retry_after: 30 }));
    const wrapper = mount(VoicePanel);
    await flushPromises();

    expect(wrapper.find('[role="alert"]').text()).toBe(
      'Забагато дзвінків зараз. Спробуйте ще раз через 30 с.'
    );
    expect(wrapper.find('button').text()).toBe('Закрити');
  });

  it('speaks English in a widget whose language has no voice words', async () => {
    i18n.global.locale.value = 'de';
    const wrapper = mount(VoicePanel);
    expect(text(wrapper)).toContain('Connecting…');
    expect(text(wrapper)).toContain(AI_LINE);
    await flushPromises();
    expect(
      wrapper.find('button.inclamo-voice-orb').attributes('aria-label')
    ).toBe('End call');
  });
});

describe('The colour of the orb', () => {
  it("is the widget's colour, or the Inclamo blue for a grey or dark one", () => {
    expect(orbColorOf('#1f93ff')).toBe('#1f93ff');
    expect(orbColorOf(' #E4572E ')).toBe('#E4572E');
    expect(orbColorOf('#1F2937')).toBe('#3e8fd6');
    expect(orbColorOf('#000000')).toBe('#3e8fd6');
    expect(orbColorOf('#ffffff')).toBe('#3e8fd6');
    expect(orbColorOf('rgb(1, 2, 3)')).toBe('#3e8fd6');
    expect(orbColorOf('')).toBe('#3e8fd6');
  });
});

describe('The page the widget is framed in', () => {
  it('is the first ancestor the browser lists, else the referrer', () => {
    expect(
      pageOrigin(
        { location: { ancestorOrigins: ['https://shop.example.test'] } },
        { referrer: 'https://elsewhere.example.test/page' }
      )
    ).toBe('https://shop.example.test');
    expect(
      pageOrigin(
        { location: {} },
        { referrer: 'https://shop.example.test/products/1?x=1' }
      )
    ).toBe('https://shop.example.test');
    expect(pageOrigin({ location: {} }, { referrer: '' })).toBe('');
    expect(pageOrigin({ location: {} }, { referrer: 'not a url' })).toBe('');
  });
});
