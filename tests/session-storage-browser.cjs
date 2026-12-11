// Exercise the actual browser FileStore implementation against a fresh origin.
const assert = require('node:assert/strict');
const {createReadStream} = require('node:fs');
const {createServer} = require('node:http');
const path = require('node:path');
const {chromium} = require('playwright');

async function run() {
  const app = process.argv.includes('--app');
  const suite = app ? 'session-app-tests' : 'session-storage-tests';
  const assets = {
    [`/${suite}.html`]: 'text/html',
    [`/${suite}.js`]: 'text/javascript',
    [`/${suite}.wasm`]: 'application/wasm',
  };
  const server = createServer((req, res) => {
    const name = new URL(req.url, 'http://localhost').pathname;
    if (!Object.hasOwn(assets, name)) {
      res.writeHead(404).end();
      return;
    }
    const stream = createReadStream(path.join(__dirname, '../builds/web', name));
    stream.once('error', () => res.writeHead(500).end());
    stream.once('open', () => {
      res.writeHead(200, {'Content-Type': assets[name], 'Cache-Control': 'no-store'});
      stream.pipe(res);
    });
  });
  await new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(0, '127.0.0.1', resolve);
  });
  let browser;
  try {
    browser = await chromium.launch({channel: 'chrome'});
    const page = await browser.newPage();
    const root = `http://127.0.0.1:${server.address().port}/${suite}.html`;
    async function finish(phase) {
      await page.waitForFunction(() => window.mdDocumentFinished || window.mdDocumentError,
        null, {timeout: 120000});
      console.log(await page.locator('#output').innerText());
      assert.equal(await page.evaluate(() => window.mdDocumentError), undefined);
      assert.equal(await page.evaluate(() => window.mdDocumentResult), 0, phase);
    }
    await page.goto(root + '?phase=prepare');
    await finish('prepare');
    await page.evaluate(() => history.replaceState(null, '', '?phase=recover'));
    await page.reload();
    await finish('recover after reload');
    if (app) {
      await page.goto(root + '?phase=save-as');
      await finish('interrupted Save As');
      await page.evaluate(() => history.replaceState(null, '', '?phase=recover-intent'));
      await page.reload();
      await finish('recover interrupted Save As');
      await page.goto(root + '?phase=untitled');
      await finish('untitled recovery and first Save As');
      await page.goto(root + '?phase=store');
      await finish('production storage limits and concurrent writes');
      await page.goto(root + '?phase=trash');
      await finish('moving a dirty note to Trash');
      await page.goto(root + '?phase=restore-trash');
      await finish('restoring saved bytes and undo history after reload');
      return;
    }
    await page.goto(root + '?phase=stress');
    await finish('stress');
    await page.goto(root + '?phase=oversize');
    await finish('oversize');
    await page.evaluate(() => history.replaceState(null, '', '?phase=recover-oversize'));
    await page.reload();
    await finish('oversize after reload');
  } finally {
    if (browser) await browser.close();
    server.close();
  }
}

run().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
