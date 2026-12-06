const root = document.documentElement;
const time = document.querySelector('#time');
const phase = document.querySelector('#phase');
const rounds = document.querySelector('#rounds');
const play = document.querySelector('#play');
const connection = document.querySelector('#connection');
const fullscreen = document.querySelector('#fullscreen');
const fullscreenHelp = document.querySelector('#fullscreen-help');
const themeColor = document.querySelector('meta[name="theme-color"]');
const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');

for (const button of [play, fullscreen]) {
  button.addEventListener('click', () => {
    if (reducedMotion.matches) return;
    button.animate(
      [{ scale: 0.93 }, { scale: 1.025, offset: 0.65 }, { scale: 1 }],
      { duration: 230, easing: 'ease-out' }
    );
  });
}

let state;
let receivedAt;
let connected = false;
let polling = false;
let changing = false;
let requestNumber = 0;

function renderTime() {
  if (!state) return;
  const elapsed = state.running ? (performance.now() - receivedAt) / 1000 : 0;
  const remaining = Math.max(0, Math.min(state.duration, state.remaining - elapsed));
  const seconds = Math.ceil(remaining);
  const display = `${String(Math.floor(seconds / 60)).padStart(2, '0')}:${String(seconds % 60).padStart(2, '0')}`;
  if (time.textContent !== display) {
    time.textContent = display;
    document.title = `${display} · Flyt`;
  }
  rounds.style.setProperty('--progress', `${100 * (1 - remaining / state.duration)}%`);
}

function applyState(next, sentAt) {
  const updateRounds = !state || ['rounds', 'index', 'started', 'phase'].some(key => state[key] !== next[key]);
  state = next;
  receivedAt = (sentAt + performance.now()) / 2;
  root.dataset.theme = state.theme;
  root.dataset.phase = state.phase;
  root.dataset.running = state.running;
  phase.textContent = state.title;
  play.title = state.running ? 'Pause' : state.started ? 'Resume' : 'Start';
  play.setAttribute('aria-label', play.title);
  if (updateRounds) {
    rounds.setAttribute('aria-label', `Flow ${state.index + 1} of ${state.rounds}`);
    const dots = Array.from({ length: state.rounds }, (_, index) => {
      const dot = document.createElement('span');
      if (state.started && index === state.index) dot.className = 'active';
      else if (index < state.index || (state.phase === 'rest' && index === state.index)) dot.className = 'done';
      return dot;
    });
    rounds.replaceChildren(...dots);
    rounds.hidden = false;
  }
  themeColor.content = getComputedStyle(document.body).backgroundColor;
  renderTime();
}

async function request(action) {
  const number = ++requestNumber;
  const sentAt = performance.now();
  try {
    const response = await fetch(action || 'state', {
      method: action ? 'POST' : 'GET',
      headers: action ? { 'X-Flyt-Control': '1' } : {},
      signal: AbortSignal.timeout(3000)
    });
    if (!response.ok) throw new Error(response.statusText);
    const next = await response.json();
    if (number !== requestNumber) return;
    applyState(next, sentAt);
    connected = true;
    if (connection.textContent) connection.textContent = '';
  } catch {
    if (number !== requestNumber) return;
    connected = false;
    connection.textContent = 'Disconnected from Flyt. Reconnecting…';
  }
  play.disabled = !connected || changing;
}

async function poll() {
  if (polling || changing || document.hidden) return;
  polling = true;
  await request();
  polling = false;
}

play.addEventListener('click', async () => {
  changing = true;
  play.disabled = true;
  await request(state.running ? 'pause' : 'start');
  changing = false;
  play.disabled = !connected;
});

const fullscreenElement = () => document.fullscreenElement || document.webkitFullscreenElement;

function updateFullscreen() {
  fullscreen.title = fullscreenElement() ? 'Exit full screen' : 'Enter full screen';
  fullscreen.setAttribute('aria-label', fullscreen.title);
  fullscreen.querySelector('span').textContent = fullscreenElement() ? '×' : '⛶';
}

fullscreen.addEventListener('click', async () => {
  fullscreenHelp.hidden = true;
  try {
    if (fullscreenElement()) {
      await (document.exitFullscreen || document.webkitExitFullscreen).call(document);
    } else {
      const enter = root.requestFullscreen || root.webkitRequestFullscreen;
      if (!enter) throw new Error('Fullscreen unavailable');
      await enter.call(root);
    }
  } catch {
    fullscreenHelp.textContent = /iPhone|iPad|iPod/.test(navigator.userAgent)
      ? 'Use Share → Add to Home Screen to open Flyt without the browser toolbar.'
      : 'Full screen is unavailable in this browser window.';
    fullscreenHelp.hidden = false;
  }
});
document.addEventListener('fullscreenchange', updateFullscreen);
document.addEventListener('webkitfullscreenchange', updateFullscreen);
fullscreen.hidden = matchMedia('(display-mode: fullscreen)').matches ||
  ((navigator.standalone || matchMedia('(display-mode: standalone)').matches) &&
    !(document.fullscreenEnabled || document.webkitFullscreenEnabled));

document.addEventListener('visibilitychange', poll);
setInterval(renderTime, 100);
setInterval(poll, 1000);
poll();
