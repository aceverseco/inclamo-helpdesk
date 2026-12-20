// The widget's colour, unless it is close to grey (a dark or neutral header
// colour makes a smoky orb): then the Inclamo blue of inclamo.com's orb.
export const FALLBACK_COLOR = '#3e8fd6';
export function orbColorOf(value) {
  const match = /^#?([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(
    String(value || '').trim()
  );
  if (!match) return FALLBACK_COLOR;
  const [r, g, b] = match.slice(1).map(part => parseInt(part, 16) / 255);
  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const saturation = max === 0 ? 0 : (max - min) / max;
  return saturation < 0.3 || max < 0.25
    ? FALLBACK_COLOR
    : `#${match.slice(1).join('')}`;
}
