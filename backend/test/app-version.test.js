/** App update check: version comparison and the public / admin endpoints. */
const { startDb, stopDb, clearDb, silenceLogs } = require('./helpers/setup');
const test = require('node:test');
const assert = require('node:assert/strict');
const ctl = require('../src/controllers/appVersion.controller');

let restoreLogs;
test.before(async () => { restoreLogs = silenceLogs(); await startDb(); });
test.after(async () => { await stopDb(); restoreLogs(); });
test.beforeEach(clearDb);

function call(handler, req) {
  return new Promise((resolve, reject) => {
    const res = {
      statusCode: 200,
      set() { return this; },
      status(c) { this.statusCode = c; return this; },
      json(b) { resolve({ status: this.statusCode, body: b }); return this; },
    };
    Promise.resolve(handler({ params: {}, body: {}, query: {}, ...req }, res)).catch(reject);
  });
}

test('compareVersions: name first, build number only when both have one', () => {
  const c = ctl.compareVersions;
  assert.equal(c('1.7.2', '1.8.0'), -1);
  assert.equal(c('1.10.0', '1.9.9'), 1);
  assert.equal(c('1.7.2+46', '1.7.2+47'), -1);
  assert.equal(c('1.7.2', '1.7.2+47'), 0);
  assert.equal(c('2', '1.9'), 1);
  assert.equal(ctl.parseVersion('abc'), null);
});

test('admin sets versions; the app learns whether an update is required or available', async () => {
  let r = await call(ctl.updateVersion, { body: { android: { latestVersion: '1.8.0+47', minVersion: '1.9.0' } } });
  assert.equal(r.status, 400, 'min newer than latest');
  r = await call(ctl.updateVersion, { body: { android: { latestVersion: 'x' } } });
  assert.equal(r.status, 400);
  r = await call(ctl.updateVersion, { body: { android: { latestVersion: '1.8.0+47', minVersion: '1.7.0' }, windows: { latestVersion: '1.8.0' }, message: 'Per-course billing' } });
  assert.equal(r.status, 200, JSON.stringify(r.body));

  r = await call(ctl.getVersion, { query: { platform: 'android', version: '1.7.2+46' } });
  assert.deepEqual(r.body.data.update, { platform: 'android', current: '1.7.2+46', required: false, available: true });
  assert.match(r.body.data.android.storeUrl, /play\.google\.com/);
  assert.equal(r.body.data.message, 'Per-course billing');
  r = await call(ctl.getVersion, { query: { platform: 'android', version: '1.6.9+40' } });
  assert.equal(r.body.data.update.required, true);
  r = await call(ctl.getVersion, { query: { platform: 'windows', version: '1.8.0+48' } });
  assert.equal(r.body.data.update.available, false);
  assert.match(r.body.data.windows.storeUrl, /^ms-windows-store:/);
});
