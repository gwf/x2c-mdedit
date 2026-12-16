// Start an md_edit browser host and report failures in a page element.

export function missingFeature(memory64Required = true) {
  if (typeof WebAssembly !== 'object') return 'WebAssembly';
  // A module that declares one 64-bit memory validates only with Memory64.
  const memory64 = new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0, 5, 3, 1, 4, 1]);
  if (memory64Required && !WebAssembly.validate(memory64)) return 'WebAssembly Memory64';
  if (typeof WebAssembly.Suspending !== 'function' ||
      typeof WebAssembly.promising !== 'function')
    return 'WebAssembly JavaScript Promise Integration (JSPI)';
  if (typeof document === 'object' &&
      !document.createElement('canvas').getContext('webgl2')) return 'WebGL 2';
  return null;
}

// `settings` holds the Emscripten module settings, such as `arguments`.
export async function startEditor(moduleUrl, { canvas, notice, name = 'The editor', memory64Required, onFailure, ...settings }) {
  let stopped = false;
  const fail = (text, cause) => {
    stopped = true;
    notice.hidden = false;
    if (onFailure) onFailure(text, cause);
    else notice.textContent = text;
  };
  const missing = missingFeature(memory64Required);
  if (missing) {
    fail(`${name} needs ${missing}, which this browser does not provide.`);
    return;
  }
  try {
    const { default: start } = await import(new URL(moduleUrl, location.href));
    await start({ ...settings, canvas,
      printErr(text) { console.error(text); },
      onRuntimeInitialized() {
        this._md_install_browser_input();
        notice.hidden = true;
        canvas.focus();
      },
      onAbort(reason) { fail(`${name} stopped.`, reason); },
      onExit(code) {
        stopped = true;
        if (settings.onExit) { settings.onExit(code); return; }
        fail(`${name} stopped (exit code ${code}). Reload the page to restart it.`, code);
      }
    });
  } catch (error) {
    if (!stopped) fail(`${name} could not start.`, error);
  }
}
