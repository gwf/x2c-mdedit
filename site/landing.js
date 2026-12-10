const openView = document.getElementById('open-view');
const back = document.getElementById('back-view');
const frame = document.getElementById('editor');

function setMode(full) {
  document.documentElement.classList.toggle('full-view', full);
  const url = new URL(location.href);
  url.search = full ? 'full' : '';
  history.replaceState(null, '', url);
  if (full) frame.focus({preventScroll:true});
  else document.getElementById('guide-title').focus({preventScroll:true});
}

if (new URLSearchParams(location.search).has('full')) setMode(true);
openView.addEventListener('click', event => {
  if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
  event.preventDefault();
  setMode(true);
});
back.addEventListener('click', () => setMode(false));
