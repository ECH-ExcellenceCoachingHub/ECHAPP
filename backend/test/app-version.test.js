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

test('announce reaches everyone: topic + Mongo and Firestore tokens + bell + email; dead tokens removed', async () => {
  const User = require('../src/models/User');
  const Notification = require('../src/models/Notification');
  const sent = { topic: [], tokens: [], mail: [] };
  const deps = {
    firebaseReady: () => true,
    messaging: () => ({
      send: async (m) => { sent.topic.push(m); return 'id'; },
      sendEachForMulticast: async (m) => {
        sent.tokens.push(...m.tokens);
        return {
          successCount: m.tokens.filter((t) => t !== 'dead').length,
          failureCount: m.tokens.filter((t) => t === 'dead').length,
          responses: m.tokens.map((t) => (t === 'dead' ? { success: false, error: { code: 'messaging/registration-token-not-registered' } } : { success: true })),
        };
      },
    }),
    firestore: () => ({
      collection: () => ({
        select: () => ({ get: async () => ({ forEach: (fn) => [{ id: 'fb1', t: 'fs-only' }, { id: 'fb2', t: 'mongo-a' }].forEach((d) => fn({ id: d.id, get: () => d.t })) }) }),
        doc: () => ({ update: async () => {} }),
      }),
    }),
    email: () => ({ fromEmail: 'x@example.com', fromName: 'ECH', sgMail: { send: async (m) => { sent.mail.push(...m.personalizations.map((p) => p.to[0].email)); } } }),
  };

  let r = await call((q, s) => ctl.announce(q, s, deps), {});
  assert.equal(r.status, 400, 'needs a saved version first');

  const base = { password: 'Secret123!', role: 'student' };
  await User.create([
    { ...base, fullName: 'A', email: 'a@example.com', fcmToken: 'mongo-a' },
    { ...base, fullName: 'B', email: 'b@example.com', fcmToken: 'dead' },
    { ...base, fullName: 'C', email: 'c@example.com' },
  ]);
  await call(ctl.updateVersion, { body: { android: { latestVersion: '1.8.0+47' }, message: 'Per-course billing' } });
  r = await call((q, s) => ctl.announce(q, s, deps), { waitForAnnounce: true, user: { id: 'admin' } });
  assert.equal(r.status, 202, JSON.stringify(r.body));

  assert.equal(sent.topic.length, 1);
  assert.equal(sent.topic[0].topic, 'general');
  assert.equal(sent.topic[0].data.type, 'app_update');
  assert.equal(sent.topic[0].notification.body, 'Per-course billing');
  assert.deepEqual(sent.tokens.sort(), ['dead', 'fs-only', 'mongo-a'], 'Mongo and Firestore tokens, no duplicates');
  assert.equal(await Notification.countDocuments({ 'data.type': 'app_update' }), 3, 'bell for every user');
  assert.deepEqual(sent.mail.sort(), ['a@example.com', 'b@example.com', 'c@example.com']);
  assert.equal((await User.findOne({ email: 'b@example.com' })).fcmToken, undefined, 'dead token removed');

  const st = await call(ctl.announceStatus, {});
  assert.equal(st.body.data.status, 'done');
  assert.equal(st.body.data.topic, 'sent');
  assert.equal(st.body.data.sent, 2);
  assert.equal(st.body.data.removedTokens, 1);
});
