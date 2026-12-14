/**
 * "A new version of ECH is available": reach every user, every way we can.
 *
 *   1. Push to the FCM topic `general`. Every Android install subscribes to it
 *      on start, logged in or not, old versions included. This is the widest net.
 *   2. Push to every token we know: MongoDB users AND the Firestore `users`
 *      collection. Many older installs saved their token only in Firestore.
 *      The same Android tag is used as for the topic push, so a device that gets
 *      both still shows ONE notification. Dead tokens are cleaned up.
 *   3. In-app notification (the bell) for every active user. This reaches Windows,
 *      where there is no push, and anyone who blocked notifications.
 *   4. Email to every active user with an address (optional).
 *
 * Runs in the background: the admin request returns at once and progress is
 * saved in PlatformSettings.appRelease.lastAnnounce, which the admin screen reads.
 */
const PlatformSettings = require('../models/PlatformSettings');
const User = require('../models/User');
const Notification = require('../models/Notification');

const TOPIC = 'general';
const PLAY_URL = 'https://play.google.com/store/apps/details?id=com.excellencecoachinghub.app';
const MS_URL = 'https://apps.microsoft.com/detail/9NW5V60BNHNN';
const DEAD_TOKEN = new Set([
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
  'messaging/invalid-argument',
]);

let running = null;

function defaultDeps() {
  const admin = require('../config/firebase');
  return {
    firebaseReady: () => admin.apps.length > 0,
    messaging: () => admin.messaging(),
    firestore: () => admin.firestore(),
    email: () => {
      if (!process.env.SENDGRID_API_KEY) return null;
      return require('./email.service');
    },
  };
}

async function saveProgress(patch) {
  const s = (await PlatformSettings.findOne({ key: 'general' })) || (await PlatformSettings.create({ key: 'general' }));
  const cur = s.appRelease?.toObject ? s.appRelease.toObject() : { ...(s.appRelease || {}) };
  cur.lastAnnounce = { ...(cur.lastAnnounce || {}), ...patch };
  s.appRelease = cur;
  s.markModified('appRelease');
  await s.save();
  return cur.lastAnnounce;
}

function pushMessage({ title, body, version }) {
  const tag = `app_update_${version || 'latest'}`;
  return {
    notification: { title, body },
    data: { type: 'app_update', route: '/app-update', version: String(version || ''), click_action: 'FLUTTER_NOTIFICATION_CLICK' },
    android: {
      priority: 'high',
      collapseKey: tag,
      ttl: 7 * 24 * 60 * 60 * 1000, // a week: phones that are off still get it when they come back
      notification: { channelId: 'high_importance_channel', tag, defaultSound: true },
    },
    apns: { headers: { 'apns-priority': '10', 'apns-collapse-id': tag }, payload: { aps: { sound: 'default' } } },
  };
}

/** Every known token: Mongo + Firestore, de-duplicated. Returns [{ token, userId?, firebaseUid? }]. */
async function collectTokens(deps) {
  const byToken = new Map();
  const users = await User.find({ isActive: { $ne: false }, fcmToken: { $nin: [null, ''] } }).select('_id fcmToken').lean();
  for (const u of users) byToken.set(u.fcmToken, { token: u.fcmToken, userId: u._id });
  try {
    const snap = await deps.firestore().collection('users').select('fcmToken').get();
    snap.forEach((doc) => {
      const t = doc.get('fcmToken');
      if (typeof t === 'string' && t && !byToken.has(t)) byToken.set(t, { token: t, firebaseUid: doc.id });
    });
  } catch (e) {
    console.warn('[app-update] could not read Firestore tokens:', e.message);
  }
  return [...byToken.values()];
}

async function forgetTokens(deps, dead) {
  if (!dead.length) return;
  await User.updateMany({ fcmToken: { $in: dead.map((d) => d.token) } }, { $unset: { fcmToken: '' } }).catch(() => {});
  const fsDead = dead.filter((d) => d.firebaseUid);
  if (!fsDead.length) return;
  try {
    const db = deps.firestore();
    const { FieldValue } = require('firebase-admin').firestore;
    for (const d of fsDead) await db.collection('users').doc(d.firebaseUid).update({ fcmToken: FieldValue.delete() }).catch(() => {});
  } catch (_) { /* best effort */ }
}

async function sendPush(deps, msg, report) {
  if (!deps.firebaseReady()) {
    report.pushError = 'Firebase is not set up on the server (FIREBASE_SERVICE_ACCOUNT_BASE64), so no push was sent';
    return;
  }
  const messaging = deps.messaging();
  try {
    await messaging.send({ ...msg, topic: TOPIC });
    report.topic = 'sent';
  } catch (e) {
    report.topic = `failed: ${e.code || e.message}`;
  }

  const tokens = await collectTokens(deps);
  report.devices = tokens.length;
  report.sent = 0;
  report.failed = 0;
  const dead = [];
  for (let i = 0; i < tokens.length; i += 500) {
    const batch = tokens.slice(i, i + 500);
    try {
      const r = await messaging.sendEachForMulticast({ ...msg, tokens: batch.map((b) => b.token) });
      report.sent += r.successCount || 0;
      report.failed += r.failureCount || 0;
      (r.responses || []).forEach((x, j) => { if (!x.success && DEAD_TOKEN.has(x.error?.code)) dead.push(batch[j]); });
    } catch (e) {
      report.failed += batch.length;
      report.pushError = e.code || e.message;
    }
    await saveProgress({ devices: report.devices, sent: report.sent, failed: report.failed });
  }
  report.removedTokens = dead.length;
  await forgetTokens(deps, dead);
}

async function addInApp({ title, body, version }, report) {
  report.inApp = 0;
  const data = { type: 'app_update', route: '/app-update', version: String(version || '') };
  const cursor = User.find({ isActive: { $ne: false } }).select('_id').lean().cursor();
  let batch = [];
  const flush = async () => {
    if (!batch.length) return;
    await Notification.insertMany(batch, { ordered: false }).catch(() => {});
    report.inApp += batch.length;
    batch = [];
  };
  for await (const u of cursor) {
    batch.push({ userId: u._id, title, message: body, type: 'info', data });
    if (batch.length >= 1000) await flush();
  }
  await flush();
}

function emailHtml(body) {
  const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  return `<div style="font-family:Segoe UI,Arial,sans-serif;max-width:560px;margin:auto;padding:24px;color:#333">
  <h2 style="color:#00b09b;margin-top:0">A new version of ECH is available</h2>
  <p style="line-height:1.6">${esc(body)}</p>
  <p style="line-height:1.6">Please update the app to keep everything working:</p>
  <p><a href="${PLAY_URL}" style="display:inline-block;padding:12px 22px;background:#00b09b;color:#fff;text-decoration:none;border-radius:6px;font-weight:bold">Update on Google Play (Android)</a></p>
  <p><a href="${MS_URL}" style="display:inline-block;padding:12px 22px;background:#2563eb;color:#fff;text-decoration:none;border-radius:6px;font-weight:bold">Update on Microsoft Store (Windows)</a></p>
  <p style="color:#888;font-size:12px;margin-top:28px">Excellence Coaching Hub</p></div>`;
}

async function sendEmails(deps, { title, body }, report) {
  const svc = deps.email();
  if (!svc) { report.emailError = 'Email is not set up (SENDGRID_API_KEY)'; return; }
  report.emails = 0;
  const users = await User.find({ isActive: { $ne: false }, email: { $regex: /@/ } }).select('email').lean();
  const addresses = [...new Set(users.map((u) => String(u.email).trim().toLowerCase()))];
  for (let i = 0; i < addresses.length; i += 1000) {
    const chunk = addresses.slice(i, i + 1000);
    try {
      // One personalization per person: each gets their own email, nobody sees the others.
      await svc.sgMail.send({
        personalizations: chunk.map((email) => ({ to: [{ email }] })),
        from: { email: svc.fromEmail, name: svc.fromName },
        subject: title,
        html: emailHtml(body),
      });
      report.emails += chunk.length;
    } catch (e) {
      report.emailError = e.response?.body?.errors?.[0]?.message || e.message;
    }
  }
}

/**
 * Starts the announcement. Returns { started: false, reason } when one is
 * already running. `done` resolves when everything has been sent (tests await it).
 */
function start({ title, body, version, email = true, by = null }, deps = defaultDeps()) {
  if (running) return { started: false, reason: 'An announcement is already being sent' };
  const msg = { title, body, version };
  const report = { status: 'sending', startedAt: new Date(), by, title, body, version: version || null, email: !!email };
  running = (async () => {
    try {
      await saveProgress({ ...report, finishedAt: null, devices: 0, sent: 0, failed: 0, inApp: 0, emails: 0, topic: null, pushError: null, emailError: null, error: null });
      await sendPush(deps, pushMessage(msg), report).catch((e) => { report.pushError = e.message; });
      await saveProgress(report);
      await addInApp(msg, report).catch((e) => { report.error = `in-app: ${e.message}`; });
      await saveProgress(report);
      if (email) await sendEmails(deps, msg, report).catch((e) => { report.emailError = e.message; });
      report.status = 'done';
    } catch (e) {
      report.status = 'failed';
      report.error = e.message;
    } finally {
      report.finishedAt = new Date();
      await saveProgress(report).catch(() => {});
      console.log('[app-update] announcement finished:', JSON.stringify(report));
      running = null;
    }
    return report;
  })();
  return { started: true, done: running };
}

module.exports = { start, pushMessage, TOPIC };
