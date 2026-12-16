import {startEditor} from './md-host.js';
import {showAppFailure, watchWasmFailures} from './app-support.js';
import {appIdentity} from './app-identity.js';

const canvas = document.querySelector('#canvas');
const notice = document.querySelector('#notice');
const keys = document.querySelector('#keys');
const main = document.querySelector('main');
const sessionKey = appIdentity.id + '.last';
let session;
try { session = localStorage.getItem(sessionKey); } catch {}

const mobile = {
  phone: matchMedia('(any-pointer: coarse)').matches && Math.min(screen.width, screen.height) < 600,
  route(id) {
    try {
      if (id) localStorage.setItem(sessionKey, id);
      else localStorage.removeItem(sessionKey);
    } catch {}
  },
  area(x, y, w, h, naming) {
    this.paper = {x,y,w,h};
    this.naming = naming;
    if (!w && !naming && document.activeElement === keys) keys.blur();
  }
};

// Focus during the tap, while Safari can still show its keyboard. Ignore
// touches on the toolbars, a dialog or the strip beside the open sidebar.
let start;
canvas.addEventListener('touchstart', event => {
  start = event.touches.length === 1 ? event.touches[0] : null;
}, {passive:true});
canvas.addEventListener('touchend', event => {
  const p = event.changedTouches[0], paper = mobile.paper;
  if (!start || !paper || Math.hypot(start.clientX-p.clientX, start.clientY-p.clientY) > 10) return;
  const rect = canvas.getBoundingClientRect();
  const x = p.clientX - rect.left, y = p.clientY - rect.top;
  if (mobile.naming || (x >= paper.x && x < paper.x+paper.w && y >= paper.y && y < paper.y+paper.h))
    keys.focus({preventScroll:true});
}, {passive:true});

// SDL owns hardware shortcuts. The hidden field only submits software input.
for (const type of ['keydown','keypress','keyup'])
  keys.addEventListener(type, event => event.stopPropagation());
const anchor = '\u200b';
keys.onfocus = () => { keys.value = anchor; };
function commit() {
  const text = keys.value.startsWith(anchor) ? keys.value.slice(1) : keys.value;
  keys.value = anchor;
  if (text) mobile.input(0, text);
}
keys.onbeforeinput = event => {
  if (event.isComposing) return;
  if (event.inputType === 'deleteContentBackward') {
    event.preventDefault();
    mobile.input(2);
  } else if (event.inputType === 'insertLineBreak' || event.inputType === 'insertParagraph') {
    event.preventDefault();
    mobile.input(1);
  }
};
keys.oninput = event => { if (!event.isComposing) commit(); };
keys.oncompositionend = commit;
function resize() {
  main.style.height = visualViewport.height + 'px';
  main.style.top = visualViewport.offsetTop + 'px';
  window.dispatchEvent(new Event('resize'));
}
if (window.visualViewport) {
  visualViewport.addEventListener('resize', resize);
  visualViewport.addEventListener('scroll', resize);
  resize();
}
watchWasmFailures(notice, appIdentity);
canvas.addEventListener('keydown', event => {
  if (event.altKey || event.metaKey === event.ctrlKey) return;
  if (['KeyA','KeyS','KeyN','KeyO','KeyW','KeyQ'].includes(event.code) ||
      (event.code === 'KeyB' && event.shiftKey)) event.preventDefault();
}, true);
for (const type of ['copy','paste','cut'])
  canvas.addEventListener(type, () => mobile.input?.(0));
startEditor('./mdedit.js', {
  canvas, notice, mobile, memory64Required:false, name:appIdentity.name,
  arguments:[...(session ? ['--session', session] : []),
    ...(matchMedia('(prefers-color-scheme:dark)').matches ? ['--dark'] : [])],
  onFailure(message, cause) { showAppFailure(notice, appIdentity, message, cause); },
  onExit() {
    keys.disabled = true;
    mobile.input = null;
    notice.hidden = false;
    notice.textContent = 'Reload to reopen MDEdit.';
  }
});
