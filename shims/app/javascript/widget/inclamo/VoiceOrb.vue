<script setup>
// The orb of the voice call: a ring of light in the widget's colour, drawn
// with WebGL, that breathes while the call connects, drifts while the agent
// listens and swirls with the agent's voice while it speaks. Our own shader
// (no third-party visualizer code). Without WebGL it is a plain gradient
// circle that swells with the voice, as before.
import { onBeforeUnmount, onMounted, ref, watch } from 'vue';

const props = defineProps({
  // idle | connecting | listening | speaking
  state: { type: String, default: 'idle' },
  // The agent's voice level, 0..1.
  level: { type: Number, default: 0 },
  // #rrggbb
  color: { type: String, default: '#3e8fd6' },
});

const canvas = ref(null);
const fallback = ref(false);

const VERTEX = `
attribute vec2 aPos;
void main() { gl_Position = vec4(aPos, 0.0, 1.0); }
`;

// Twenty strands around a circle, close together, so they read as one soft
// band of light. Each strand's radius wobbles with three sine waves over the
// angle at its own phase; where the strands bunch up the band is dense and
// deep, where they spread it is thin and light. Written premultiplied, so the
// orb sits on any light background.
const FRAGMENT = `
precision highp float;
uniform vec2 uRes;
uniform float uTime;
uniform float uScale;
uniform float uAmp;
uniform float uBright;
uniform vec3 uColor;

vec3 hueShift(vec3 c, float shift) {
  const vec3 k = vec3(0.57735);
  float cosA = cos(shift);
  return c * cosA + cross(k, c) * sin(shift) + k * dot(k, c) * (1.0 - cosA);
}

void main() {
  vec2 p = (gl_FragCoord.xy - 0.5 * uRes) / min(uRes.x, uRes.y);
  float r = length(p);
  float a = atan(p.y, p.x);
  float density = 0.0;
  vec3 tint = vec3(0.0);
  for (int i = 0; i < 20; i++) {
    float f = float(i) / 19.0;
    float wave = 0.6 * sin(a * 3.0 + uTime * 1.1 + f * 2.4)
      + 0.4 * sin(a * 5.0 - uTime * 1.4 + f * 4.1)
      + 0.3 * sin(a * 2.0 + uTime * 0.7 + f * 1.3);
    float radius = uScale + uAmp * 0.032 * wave + (f - 0.5) * 0.05;
    float d = abs(r - radius);
    float line = 1.0 - smoothstep(0.0, 0.028, d);
    density += line;
    tint += hueShift(uColor, (f - 0.5) * 0.35) * line;
  }
  vec3 color = density > 0.0 ? tint / density : uColor;
  density /= 20.0;
  float alpha = clamp(density * 2.6 * uBright, 0.0, 1.0);
  // Thin parts of the band fade to a lighter shade of the colour.
  color = mix(mix(color, vec3(1.0), 0.45), color, clamp(alpha * 1.3, 0.0, 1.0));
  float edge = 1.0 - smoothstep(0.44, 0.5, r);
  alpha *= edge;
  gl_FragColor = vec4(color * alpha, alpha);
}
`;

// What each state aims at; the drawn values ease towards it every frame.
function target(state, level, time) {
  switch (state) {
    case 'connecting':
      return {
        speed: 1.4,
        scale: 0.29,
        amp: 0.5,
        bright: 0.85 + 0.35 * Math.sin(time * 4.2),
      };
    case 'listening':
      return {
        speed: 0.8,
        scale: 0.32,
        amp: 0.9,
        bright: 1.1 + 0.12 * Math.sin(time * 2.2),
      };
    case 'speaking':
      return {
        speed: 2.2,
        scale: 0.32 + 0.05 * level,
        amp: 1.1 + 2.2 * level,
        bright: 1.25 + 0.3 * level,
      };
    default:
      return { speed: 0.35, scale: 0.31, amp: 0.6, bright: 0.85 };
  }
}

function rgb(hex) {
  const match = /^#?([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(hex || '');
  return match
    ? match.slice(1).map(part => parseInt(part, 16) / 255)
    : [0.243, 0.561, 0.839];
}

let gl = null;
let frame = 0;
let uniforms = {};
let last = 0;
let clock = 0;
let phase = 0;
const drawn = { speed: 0.35, scale: 0.29, amp: 0.6, bright: 0.85 };
const still =
  typeof window !== 'undefined' &&
  window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;

function compile(type, source) {
  const shader = gl.createShader(type);
  gl.shaderSource(shader, source);
  gl.compileShader(shader);
  return gl.getShaderParameter(shader, gl.COMPILE_STATUS) ? shader : null;
}

function setup() {
  const element = canvas.value;
  try {
    gl =
      element?.getContext('webgl', {
        premultipliedAlpha: true,
        alpha: true,
        antialias: true,
      }) || null;
  } catch {
    gl = null;
  }
  if (!gl) return false;
  const vertex = compile(gl.VERTEX_SHADER, VERTEX);
  const fragment = compile(gl.FRAGMENT_SHADER, FRAGMENT);
  if (!vertex || !fragment) return false;
  const program = gl.createProgram();
  gl.attachShader(program, vertex);
  gl.attachShader(program, fragment);
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return false;
  gl.useProgram(program);
  const buffer = gl.createBuffer();
  gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
  gl.bufferData(
    gl.ARRAY_BUFFER,
    new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]),
    gl.STATIC_DRAW
  );
  const position = gl.getAttribLocation(program, 'aPos');
  gl.enableVertexAttribArray(position);
  gl.vertexAttribPointer(position, 2, gl.FLOAT, false, 0, 0);
  ['uRes', 'uTime', 'uScale', 'uAmp', 'uBright', 'uColor'].forEach(name => {
    uniforms[name] = gl.getUniformLocation(program, name);
  });
  gl.enable(gl.BLEND);
  gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
  return true;
}

function draw(now) {
  frame = requestAnimationFrame(draw);
  const element = canvas.value;
  if (!gl || !element) return;
  const dt = last ? Math.min((now - last) / 1000, 0.1) : 0;
  last = now;
  clock += dt;
  const aim = target(props.state, props.level, clock);
  const ease = 1 - Math.exp(-dt * 7);
  Object.keys(drawn).forEach(key => {
    drawn[key] += (aim[key] - drawn[key]) * ease;
  });
  if (!still) phase += dt * drawn.speed;

  const ratio = Math.min(window.devicePixelRatio || 1, 2);
  const width = Math.round(element.clientWidth * ratio);
  const height = Math.round(element.clientHeight * ratio);
  if (element.width !== width || element.height !== height) {
    element.width = width;
    element.height = height;
  }
  gl.viewport(0, 0, width, height);
  gl.clearColor(0, 0, 0, 0);
  gl.clear(gl.COLOR_BUFFER_BIT);
  gl.uniform2f(uniforms.uRes, width, height);
  gl.uniform1f(uniforms.uTime, phase);
  gl.uniform1f(uniforms.uScale, drawn.scale);
  gl.uniform1f(uniforms.uAmp, drawn.amp);
  gl.uniform1f(uniforms.uBright, drawn.bright);
  gl.uniform3fv(uniforms.uColor, rgb(props.color));
  gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
}

onMounted(() => {
  if (typeof requestAnimationFrame !== 'function' || !setup()) {
    fallback.value = true;
    return;
  }
  frame = requestAnimationFrame(draw);
});

watch(
  () => props.state,
  () => {
    // A fresh state starts its pulse from the top.
    clock = 0;
  }
);

onBeforeUnmount(() => {
  cancelAnimationFrame(frame);
  gl?.getExtension('WEBGL_lose_context')?.loseContext();
  gl = null;
});
</script>

<template>
  <span
    v-if="fallback"
    class="voice-orb-fallback"
    :style="{ '--level': level, '--orb': color }"
    aria-hidden="true"
  />
  <canvas v-else ref="canvas" class="voice-orb-canvas" aria-hidden="true" />
</template>

<style scoped>
.voice-orb-canvas {
  display: block;
  width: 100%;
  height: 100%;
}
.voice-orb-fallback {
  display: block;
  width: 62%;
  height: 62%;
  margin: 19%;
  border-radius: 50%;
  background: radial-gradient(
    circle at 35% 30%,
    #fff 0%,
    color-mix(in srgb, var(--orb) 55%, #fff) 35%,
    var(--orb) 100%
  );
  transform: scale(calc(1 + var(--level, 0) * 0.3));
  transition: transform 90ms linear;
}
</style>
