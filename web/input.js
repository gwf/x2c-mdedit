const keys = document.querySelector('#keys');
const main = document.querySelector('main');
const mobile = {
  phone: /iPhone|iPad|iPod/.test(navigator.userAgent) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1),
  area(x, y, w, h, collectionDivider, gx, gy, gw, gh) {
    this.paper = {x,y,w,h,collectionDivider,gx,gy,gw,gh};
    if (!w && document.activeElement === keys) canvas.focus({preventScroll:true});
  }
};

// SDL turns a finger down into a mouse press. Defer that press on the
// document and notes list so a swipe cannot select text or open a note.
// For a horizontal drag near the divider, press the split itself.
let gesture;
function point(type, p, buttons = 0) {
  canvas.dispatchEvent(new MouseEvent(type, {
    bubbles:true, cancelable:true, clientX:p.clientX, clientY:p.clientY, buttons
  }));
}
function press(g) {
  g.mode = 'drag';
  point('mousemove', g.start);
  point('mousedown', g.start, 1);
}
function handleTouch(event) {
  if (event.type === 'touchstart' && !gesture) {
    const paper = mobile.paper;
    if (!paper?.w || event.touches.length !== 1) return;
    const p = event.touches[0], rect = canvas.getBoundingClientRect();
    const x = p.clientX - rect.left, y = p.clientY - rect.top;
    const documentArea = x >= paper.x + (paper.x ? 10 : 0) && x < paper.x + paper.w
      && y >= paper.y && y < paper.y + paper.h;
    const notes = x < paper.x - 10 && y >= 50;
    // The editor extends to the right edge. Dialog inputs do not.
    const divider = paper.x > 0 && paper.x + paper.w >= rect.width - 2 &&
      Math.abs(x - paper.x) <= 16 ? rect.left + paper.x - 1 : 0;
    // The narrow grip column reorders pins. The rest of each pin scrolls.
    if (x >= paper.gx && x < paper.gx + paper.gw &&
        y >= paper.gy && y < paper.gy + paper.gh) return;
    // Keep vertical drags on the horizontal split out of list scrolling.
    if (notes && !divider && paper.collectionDivider &&
        Math.abs(y - paper.collectionDivider) <= 4) return;
    if (!documentArea && !notes && !divider) return;
    gesture = {start:p, last:p, divider, documentArea, mode:'pending', time:performance.now()};
  }
  const g = gesture;
  if (!g) return;
  event.preventDefault();
  event.stopImmediatePropagation();
  const p = Array.from(event.changedTouches).find(t => t.identifier === g.start.identifier);
  if (!p) return;
  if (event.type === 'touchstart') return;
  if (event.type === 'touchmove') {
    const dx = p.clientX - g.start.clientX, dy = p.clientY - g.start.clientY;
    if (g.mode === 'pending') {
      if (Math.hypot(dx, dy) < 8) return;
      if (g.divider && Math.abs(dx) > Math.abs(dy)) {
        // Preserve the finger offset so the divider does not jump to it.
        // Start above the scrolling list. Its scrollbar can otherwise
        // capture the same press. Only x affects a vertical divider.
        const origin = {clientX:g.divider, clientY:canvas.getBoundingClientRect().top + 20};
        point('mousemove', origin);
        point('mousedown', origin, 1);
        g.mode = 'resize';
      }
      // Drag across a line directly, or hold before dragging across lines.
      else if (Math.abs(dx) > Math.abs(dy) || performance.now() - g.time >= 400) press(g);
      else {
        g.mode = 'scroll';
        point('mousemove', g.start);
      }
    }
    if (g.mode === 'resize') point('mousemove', {clientX:g.divider + dx, clientY:p.clientY}, 1);
    else if (g.mode === 'drag') point('mousemove', p, 1);
    // Keep the wheel over the original pane even if the swipe leaves it.
    else canvas.dispatchEvent(new WheelEvent('wheel', {
      bubbles:true, cancelable:true, clientX:g.start.clientX, clientY:g.start.clientY,
      deltaY:(g.last.clientY - p.clientY) * 2
    }));
    g.last = p;
  } else {
    gesture = null;
    const tap = event.type === 'touchend' && g.mode === 'pending';
    if (tap) press(g);
    if (g.mode === 'drag' || g.mode === 'resize') point('mouseup', p);
    if (tap && g.documentArea) keys.focus({preventScroll:true});
  }
}
for (const type of ['touchstart','touchmove','touchend','touchcancel'])
  canvas.addEventListener(type, handleTouch, {capture:true, passive:false});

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
