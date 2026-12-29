// Common symbols for the navigation, simulated desktop and feature illustrations.
const paths = {
  apple: '<path fill="currentColor" stroke="none" d="M17 1c.1 1.3-.4 2.6-1.2 3.6s-2 1.8-3.5 1.7c-.2-1.4.5-2.7 1.2-3.5A5.6 5.6 0 0 1 17 1ZM21 17.2c-.4 1.2-1 2.4-1.8 3.5-1 1.4-1.9 2.4-3.3 2.3-1.3 0-1.8-.8-3.5-.8s-2.2.8-3.5.8c-1.4 0-2.4-1.2-3.4-2.5C2.8 16.6 1.8 10.4 5 7.9a5.5 5.5 0 0 1 3.6-1.4c1.4 0 2.8.9 3.7.9s2.7-1.1 4.4-1a5.3 5.3 0 0 1 4.1 2.2c-3.9 2.5-3.6 6.8.2 8.6Z"/>',
  github: '<path stroke="none" fill="currentColor" d="M12 .8a11.5 11.5 0 0 0-3.6 22.4c.6.1.8-.2.8-.6v-2.2c-3.2.7-3.9-1.3-3.9-1.3-.5-1.3-1.3-1.7-1.3-1.7-1-.7 0-.7 0-.7 1.2.1 1.8 1.2 1.8 1.2 1 1.8 2.7 1.3 3.4 1 .1-.8.4-1.3.8-1.6-2.6-.3-5.3-1.3-5.3-5.7 0-1.3.5-2.3 1.2-3.1-.1-.3-.5-1.5.1-3.1 0 0 .9-.3 3.2 1.2a11 11 0 0 1 5.8 0c2.2-1.5 3.2-1.2 3.2-1.2.6 1.6.2 2.8.1 3.1.8.8 1.2 1.8 1.2 3.1 0 4.4-2.7 5.4-5.3 5.7.4.4.8 1.1.8 2.2v3.1c0 .4.2.7.8.6A11.5 11.5 0 0 0 12 .8Z"/>',
  globe:'<circle cx="12" cy="12" r="10"/><ellipse cx="12" cy="12" rx="4.4" ry="10"/><path d="M2 12h20"/>',
  star:'<path d="m12 2 3 6.5 7 .9-5.2 5 .9 7-5.7-3.3-6 3.3 1.2-7L2 9.4l7-1Z"/>',
  arrow:'<path d="M6 18 18 6M6 6h12v12"/>',
  plus:'<path d="M5 12h14M12 5v14"/>',
  play:'<path fill="currentColor" stroke="none" d="M6 4a1 1 0 0 1 1.5-.9l13 8a1 1 0 0 1 0 1.8l-13 8A1 1 0 0 1 6 20Z"/>',
  pause:'<g fill="currentColor" stroke="none"><rect x="5" y="3" width="5" height="18" rx="1.4"/><rect x="14" y="3" width="5" height="18" rx="1.4"/></g>',
  next:'<path stroke="none" fill="currentColor" d="M4 5.2a1 1 0 0 1 1.6-.9L16 11V5.1a1 1 0 0 1 1-1h2a1 1 0 0 1 1 1V19a1 1 0 0 1-1 1h-2a1 1 0 0 1-1-1v-6L5.6 19.7a1 1 0 0 1-1.6-.9Z"/>',
  todo:'<circle cx="5" cy="6" r="3"/><path d="m4 6 1 1 2-3M12 6h10M12 18h10"/><circle cx="5" cy="18" r="3"/>',
  files:'<path d="M2 12 6 5h12l4 7v6a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2ZM2 12h6l1.5 3h5l1.5-3h6M8 9h8"/>',
  codex:'<path fill="currentColor" d="M6 19c-5 0-6-7-3-9C3 5 9 2 13 5c4-1 8 2 8 6 3 4-1 9-5 8-3 2-8 2-10 0Z"/><path stroke="#15151b" stroke-width="2" d="m7 9 3 3-3 3m6-1h4"/>',
  pin:'<path d="M7 3h10m-9 0v6l-3 4v2h14v-2l-3-4V3m-4 12v6"/>',
  timer:'<path d="M12 3a9 9 0 1 1-6.3 2.6M12 7v5l3 2"/>',
  check:'<path d="m5 12 4.5 4.5L19 7" stroke-width="2.3"/>',
  wifi:'<path d="M2 8q10-8 20 0M5 12q7-6 14 0M8 16q4-4 8 0M11.7 19h.6" stroke-width="2.5"/>',
  battery:'<rect x="1" y="6.5" width="19" height="11" rx="2.5"/><rect x="3" y="8.5" width="14" height="7" rx="1" stroke="none" fill="currentColor"/><path d="M23 11v2"/>',
  search:'<circle cx="10" cy="10" r="7"/><path d="m16 16 5 5" stroke-width="2.3"/>',
  cc:'<rect x="2" y="3" width="20" height="7" rx="3.5"/><rect x="2" y="14" width="20" height="7" rx="3.5"/><circle cx="6" cy="6.5" r="1.1" fill="currentColor"/><circle cx="18" cy="17.5" r="1.1" fill="currentColor"/>',
  music:'<path d="M9 18V6l12-3v13M9 10l12-3"/><ellipse cx="6" cy="19" rx="3" ry="2.5"/><ellipse cx="18" cy="16" rx="3" ry="2.5"/>',
  scan:'<path d="M3 8V5q0-2 2-2h3m8 0h3q2 0 2 2v3M3 16v3q0 2 2 2h3m8 0h3q2 0 2-2v-3M7 9h10M7 12h10M7 15h6"/>',
  chevron:'<path d="m6 9 6 6 6-6"/>',
  headphones:'<path d="M3 15v-3a9 9 0 0 1 18 0v3M6 12v8a3 3 0 0 1-3-3v-2a3 3 0 0 1 3-3Zm12 0v8a3 3 0 0 0 3-3v-2a3 3 0 0 0-3-3Z"/>'
}

export function icon(name) {
  if (!paths[name]) throw new Error('Unknown icon ' + name)
  return `<svg class="i i-${name}" aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${paths[name]}</svg>`
}
