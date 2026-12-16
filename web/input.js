const keys = document.querySelector('#keys');
const main = document.querySelector('main');
const mobile = {
  phone: /iPhone|iPad|iPod/.test(navigator.userAgent) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1),
  area(x, y, w, h) {
    this.paper = {x,y,w,h};
    if (!w && document.activeElement === keys) canvas.focus({preventScroll:true});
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
  if (x >= paper.x && x < paper.x+paper.w && y >= paper.y && y < paper.y+paper.h)
    keys.focus({preventScroll:true});
}, {passive:true});

// Keep text and composition in the software keyboard. Route physical shortcuts
// and selection through the same canvas listeners as the desktop editor.
for (const type of ['keydown','keyup']) {
  keys.addEventListener(type, event => {
    event.stopPropagation();
    if (event.isComposing) return;
    if (event.metaKey || event.ctrlKey || event.key.startsWith('Arrow') ||
        ['Meta','Control','Shift','Home','End','Escape'].includes(event.key)) {
      if (!canvas.dispatchEvent(new KeyboardEvent(type, event))) event.preventDefault();
    }
  });
}
keys.addEventListener('keypress', event => event.stopPropagation());
for (const type of ['copy','paste','cut']) {
  canvas.addEventListener(type, () => mobile.input?.(0));
  keys.addEventListener(type, event => {
    if (!canvas.dispatchEvent(new ClipboardEvent(type, event))) event.preventDefault();
  });
}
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
