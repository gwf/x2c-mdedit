import {startEditor} from './md-host.js';
import {showAppFailure, watchWasmFailures} from './app-support.js';
import {appIdentity} from './app-identity.js';

const canvas = document.querySelector('#canvas');
const notice = document.querySelector('#notice');
const sessionKey = appIdentity.id + '.last';
let session;
try { session = localStorage.getItem(sessionKey); } catch {}

/* input */
mobile.route = function(id) {
    try {
      if (id) localStorage.setItem(sessionKey, id);
      else localStorage.removeItem(sessionKey);
    } catch {}
};
watchWasmFailures(notice, appIdentity);
canvas.addEventListener('keydown', event => {
  if (event.altKey || event.metaKey === event.ctrlKey) return;
  if (['KeyA','KeyS','KeyN','KeyO','KeyW','KeyQ'].includes(event.code) ||
      (event.code === 'KeyB' && event.shiftKey)) event.preventDefault();
}, true);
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
