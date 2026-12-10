// Check the assembled site through its browser interface.
// Usage: node tests/site.cjs [URL]. Without a URL, serve builds/site on loopback.
const assert = require('node:assert/strict');
const path = require('node:path');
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
    const box = await frame.locator('#canvas').boundingBox();
    assert(box.width > 600 && box.height > 400, `editor canvas is ${box.width}x${box.height}`);

    // Typed text reaches the editor and marks the note modified.
    await frame.locator('#canvas').click({position:{x:box.width * 0.6, y:box.height * 0.5}});
    await landing.keyboard.type('x');
    await frame.waitForFunction(() => document.title === 'Welcome.md * - MDEdit', null, {timeout:10000});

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
