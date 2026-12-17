// Check the assembled site through its browser interface.
// Usage: node tests/site.cjs [URL]. Without a URL, serve builds/site on loopback.
const assert = require('node:assert/strict');
const path = require('node:path');
const {setTimeout: delay} = require('node:timers/promises');
const {spawn} = require('node:child_process');
const {chromium} = require('playwright');

async function localSite() {
  const site = path.resolve(__dirname, '../builds/site');
  const server = spawn('python3', [path.resolve(__dirname, '../tools/serve.py'), '--port', '0', site],
    {stdio:['ignore', 'pipe', 'inherit']});
  const url = await new Promise((resolve, reject) => {
    server.stdout.once('data', data => resolve(String(data).trim()));
    server.once('exit', code => reject(Error(`tools/serve.py exited with ${code}`)));
  });
  return {url, close: () => server.kill()};
}

async function checkIcon(page, root) {
  const icon = new URL('app-icon.png', root).href;
  const manifest = new URL('app.webmanifest', root).href;
  assert.equal(await page.locator('link[rel="icon"]').evaluate(link => link.href), icon);
  assert.equal(await page.locator('link[rel="manifest"]').evaluate(link => link.href), manifest);
  const data = await page.evaluate(async url => {
    const response = await fetch(url);
    if (!response.ok) throw Error(url + ' returned ' + response.status);
    return response.json();
  }, manifest);
  assert.equal(data.name, 'MDEdit');
  assert.equal(new URL(data.start_url, manifest).href, root.href);
  assert.equal(data.icons.length, 1);
  assert.equal(new URL(data.icons[0].src, manifest).href, icon);
  assert.equal(data.icons[0].sizes, '1024x1024');
  assert.equal(data.icons[0].type, 'image/png');
  assert.deepEqual(await page.evaluate(async url => {
    const image = new Image();
    image.src = url;
    await image.decode();
    return [image.naturalWidth, image.naturalHeight];
  }, icon), [1024, 1024]);
}

async function run() {
  const local = process.argv[2] ? null : await localSite();
  const root = new URL(process.argv[2] || local.url);
  const browser = await chromium.launch({channel:'chrome'});
  const errors = [];
  try {
    const ctx = await browser.newContext({viewport:{width:1100, height:850}});
    const landing = await ctx.newPage();
    landing.on('pageerror', e => errors.push(e.message));
    landing.on('response', r => { if (r.status() >= 400) errors.push(r.status() + ' ' + r.url()); });
    assert.equal((await landing.goto(root.href)).status(), 200);
    assert.equal(await landing.locator('h1').innerText(), 'MDEdit');
    assert.equal(await landing.locator('#guide h3').count(), 3);
    assert(await landing.locator('.intro + .forms + #stage > #editor').isVisible());
    assert.deepEqual(await landing.locator('.forms strong').allInnerTexts(),
      ['WebAssembly app', 'Native app', 'x2c component']);
    const install = landing.locator('#guide + #install');
    for (const [heading, file] of [['Install on macOS', 'mdedit-macos-arm64.zip'],
                                   ['Install on Ubuntu', 'mdedit-linux-amd64.deb']]) {
      const platform = install.locator('section').filter({has:landing.getByRole('heading', {name:heading})});
      const download = platform.locator(`a[download][href="https://flake.org/downloads/mdedit/${file}"]`);
      assert(await download.isVisible(), file);
      const steps = platform.locator('ol');
      assert.equal(await download.getAttribute('aria-describedby'), await steps.getAttribute('id'));
      assert.equal(await steps.locator('li').count(), 3);
    }
    const source = install.locator('section').filter({has:landing.getByRole('heading', {name:'Get the source'})});
    assert.equal(await source.getByRole('link').getAttribute('href'), 'https://github.com/gwf/x2c-mdedit');

    // The editor seeds the empty library and opens Welcome.md.
    const frame = await (await landing.locator('#editor').elementHandle()).contentFrame();
    await frame.waitForFunction(() => document.title === 'Welcome.md - MDEdit', null, {timeout:60000});
    assert(await frame.locator('#notice').isHidden());
    await checkIcon(landing, root);
    await checkIcon(frame, root);
    const box = await frame.locator('#canvas').boundingBox();
    assert(box.width > 600 && box.height > 400, `editor canvas is ${box.width}x${box.height}`);

    // A collapsed iframe must keep processing timers so it can resize again.
    // Bound this in Node because a stuck renderer cannot run its own timeout.
    const collapse = landing.locator('#editor').evaluate(async editor => {
      const view = editor.contentWindow;
      const width = view.innerWidth;
      editor.style.width = '0px';
      const initial = view.innerWidth;
      await new Promise(resolve => view.setTimeout(resolve, 250));
      const collapsed = view.innerWidth;
      editor.style.removeProperty('width');
      return {width, initial, collapsed, restored:view.innerWidth};
    });
    const sizes = await Promise.race([collapse, delay(5000, null, {ref:false})]);
    assert(sizes, 'zero-width iframe did not respond within 5 seconds');
    assert(sizes.width > 0);
    assert.equal(sizes.initial, 0);
    assert.equal(sizes.collapsed, 0);
    assert.equal(sizes.restored, sizes.width);
    console.log('Editor widths before, at collapse, after 250 ms and after restore', sizes);

    // Typed text reaches the editor and marks the note modified.
    await frame.locator('#canvas').click({position:{x:box.width * 0.6, y:box.height * 0.5}});
    await landing.keyboard.type('x');
    await frame.waitForFunction(() => document.title === 'Welcome.md * - MDEdit', null, {timeout:10000});

    // Wait for the edited generation, then reload the actual embedded app.
    const checkpointed = await frame.evaluate(async () => {
      const readDirty = session => new Promise(resolve => {
        const open = indexedDB.open('MDEdit.sessions.v1', 1);
        open.onerror = () => resolve(false);
        open.onsuccess = () => {
          const database = open.result;
          const read = database.transaction('sessions').objectStore('sessions').get(session);
          read.onerror = () => { database.close(); resolve(false); };
          read.onsuccess = () => {
            const dirty = read.result && new Uint8Array(read.result.metadata)[0] === 1;
            database.close();
            resolve(!!dirty);
          };
        };
      });
      const deadline = performance.now() + 10000;
      while (performance.now() < deadline) {
        const session = new URL(location.href).searchParams.get('session');
        if (session && await readDirty(session)) return true;
        await new Promise(resolve => setTimeout(resolve, 25));
      }
      return false;
    });
    assert(checkpointed, 'the edited checkpoint committed');
    const resumeUrl = await frame.evaluate(() => location.href);
    await Promise.all([
      landing.waitForEvent('framenavigated', {predicate: candidate => candidate === frame}),
      frame.evaluate(() => setTimeout(() => location.reload(), 0)),
    ]);
    try {
      await frame.waitForFunction(() => document.title === 'Welcome.md * - MDEdit', null, {timeout:10000});
    } catch (error) {
      throw new Error(`Reload from ${resumeUrl} ended at ${frame.url()} with title ${await frame.title()}`, {cause:error});
    }
    await frame.locator('#canvas').click({position:{x:box.width * 0.6, y:box.height * 0.5}});
    const primary = await frame.evaluate(() => navigator.platform.includes('Mac') ? 'Meta' : 'Control');
    await landing.keyboard.press(primary + '+z');
    await frame.waitForFunction(() => document.title === 'Welcome.md - MDEdit', null, {timeout:10000});

    // A later visit opens Welcome.md again, although the library already has notes.
    const again = await ctx.newPage();
    again.on('pageerror', e => errors.push(e.message));
    await again.goto(root.href);
    const second = await (await again.locator('#editor').elementHandle()).contentFrame();
    await second.waitForFunction(() => document.title === 'Welcome.md - MDEdit', null, {timeout:60000});
    await again.close();

    // Full page fills the window below the back bar and returns to the guide.
    await landing.locator('#open-view').click();
    assert.equal(new URL(landing.url()).search, '?full');
    assert(await landing.locator('#back-view').isVisible());
    assert(await landing.locator('#guide').isHidden());
    const full = await landing.locator('#stage').boundingBox();
    assert(full.width === 1100 && full.y >= 40 && full.y + full.height === 850, JSON.stringify(full));
    await landing.locator('#back-view').click();
    assert.equal(new URL(landing.url()).search, '');
    assert(await landing.locator('#guide').isVisible());

    // A ?full link opens directly in the full-page layout.
    const direct = await ctx.newPage();
    await direct.goto(new URL('?full', root).href);
    assert(await direct.locator('#back-view').isVisible());
    assert.deepEqual(errors, []);
    console.log(`Site checks passed: ${root.href}`);
  } finally {
    await browser.close();
    local?.close();
  }
}

run().catch(error => { console.error(error); process.exit(1); });
