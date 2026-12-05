/**
 * App versions: the apps ask on start whether a newer version is out.
 *
 *   GET  /api/app/version            public: per platform latest + minimum version and store link
 *   PUT  /api/app/version            super admin: set them after publishing a release
 *   POST /api/app/version/announce   super admin: push "update available" to every device
 *                                    (reaches old installs that do not ask yet)
 *
 * Below `minVersion` the app blocks with "Update required"; below
 * `latestVersion` it suggests the update (dismissible).
 * Versions look like "1.8.0" or "1.8.0+47" (build number after +).
 */
const PlatformSettings = require('../models/PlatformSettings');
const User = require('../models/User');

const PLATFORMS = ['android', 'windows', 'ios'];
const DEFAULT_STORE = {
  android: process.env.APP_STORE_URL_ANDROID || 'https://play.google.com/store/apps/details?id=com.excellencecoachinghub.app',
  windows: process.env.APP_STORE_URL_WINDOWS || 'ms-windows-store://pdp/?productid=9NW5V60BNHNN',
  ios: process.env.APP_STORE_URL_IOS || '',
};
const WEB_STORE = {
  android: 'https://play.google.com/store/apps/details?id=com.excellencecoachinghub.app',
  windows: 'https://apps.microsoft.com/detail/9NW5V60BNHNN',
  ios: '',
};
const VERSION = /^\d{1,4}(\.\d{1,4}){0,3}(\+\d{1,7})?$/;

/** [major, minor, patch, build] for comparisons; null when not a version. */
function parseVersion(v) {
  const s = String(v || '').trim();
  if (!VERSION.test(s)) return null;
  const [name, build] = s.split('+');
  const parts = name.split('.').map(Number);
  while (parts.length < 3) parts.push(0);
  return [...parts.slice(0, 3), build ? Number(build) : null];
}

/** -1 / 0 / 1. A missing build number on either side compares by name only. */
function compareVersions(a, b) {
  const x = parseVersion(a);
  const y = parseVersion(b);
  if (!x || !y) return 0;
  for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] < y[i] ? -1 : 1;
  if (x[3] == null || y[3] == null || x[3] === y[3]) return 0;
  return x[3] < y[3] ? -1 : 1;
}

async function settingsDoc() {
  return (await PlatformSettings.findOne({ key: 'general' })) || PlatformSettings.create({ key: 'general' });
}

function view(s) {
  const r = s?.appRelease?.toObject ? s.appRelease.toObject() : (s?.appRelease || {});
  const out = { message: r.message || '', updatedAt: r.updatedAt || null };
  for (const p of PLATFORMS) {
    const v = r[p] || {};
    out[p] = {
      latestVersion: v.latestVersion || null,
      minVersion: v.minVersion || null,
      storeUrl: v.storeUrl || DEFAULT_STORE[p] || null,
      webStoreUrl: WEB_STORE[p] || null,
    };
  }
  return out;
}

/** GET /api/app/version[?platform=android&version=1.7.2+46] — adds `update` for that platform/version. */
const getVersion = async (req, res) => {
  try {
    const data = view(await settingsDoc());
    const platform = String(req.query.platform || '').toLowerCase();
    const current = String(req.query.version || '');
    if (PLATFORMS.includes(platform) && current) {
      const p = data[platform];
      const required = p.minVersion && compareVersions(current, p.minVersion) < 0;
      const available = p.latestVersion && compareVersions(current, p.latestVersion) < 0;
      data.update = { platform, current, required: !!required, available: !!(required || available) };
    }
    res.set('Cache-Control', 'public, max-age=300');
    res.json({ success: true, data });
  } catch (e) {
    res.status(500).json({ success: false, message: 'Could not read app versions' });
  }
};

/** PUT /api/app/version { android: { latestVersion, minVersion, storeUrl }, windows: {...}, message } */
const updateVersion = async (req, res) => {
  try {
    const b = req.body || {};
    const s = await settingsDoc();
    const cur = s.appRelease?.toObject ? s.appRelease.toObject() : (s.appRelease || {});
    for (const p of PLATFORMS) {
      if (!b[p]) continue;
      const next = { ...(cur[p] || {}) };
      for (const f of ['latestVersion', 'minVersion']) {
        if (b[p][f] === undefined) continue;
        const v = b[p][f] == null ? '' : String(b[p][f]).trim();
        if (v && !parseVersion(v)) return res.status(400).json({ success: false, message: `${p}: "${v}" is not a version like 1.8.0 or 1.8.0+47` });
        next[f] = v || null;
      }
      if (b[p].storeUrl !== undefined) {
        const u = String(b[p].storeUrl || '').trim();
        if (u && !/^(https:\/\/|market:\/\/|ms-windows-store:\/\/|itms-apps:\/\/)/.test(u)) {
          return res.status(400).json({ success: false, message: `${p}: the store link must start with https://` });
        }
        next.storeUrl = u || null;
      }
      if (next.latestVersion && next.minVersion && compareVersions(next.minVersion, next.latestVersion) > 0) {
        return res.status(400).json({ success: false, message: `${p}: the minimum version cannot be newer than the latest version` });
      }
      cur[p] = next;
    }
    if (b.message !== undefined) cur.message = String(b.message || '').trim().slice(0, 500);
    cur.updatedAt = new Date();
    s.appRelease = cur;
    s.markModified('appRelease');
    await s.save();
    res.json({ success: true, message: 'App versions saved', data: view(s) });
  } catch (e) {
    res.status(500).json({ success: false, message: 'Could not save app versions' });
  }
};

/**
 * POST /api/app/version/announce { title?, message? } — push to every device
 * with a token, in batches of 500 (FCM multicast limit).
 */
const announce = async (req, res) => {
  try {
    const admin = require('../config/firebase');
    const title = String(req.body?.title || 'A new version of ECH is available').slice(0, 120);
    const body = String(req.body?.message || 'Update the ECH app from the Play Store or Microsoft Store to get the latest features.').slice(0, 300);
    const users = await User.find({ isActive: { $ne: false }, fcmToken: { $nin: [null, ''] } }).select('fcmToken').lean();
    const tokens = [...new Set(users.map((u) => u.fcmToken).filter(Boolean))];
    let sent = 0;
    let failed = 0;
    for (let i = 0; i < tokens.length; i += 500) {
      const r = await admin.messaging().sendEachForMulticast({
        tokens: tokens.slice(i, i + 500),
        notification: { title, body },
        data: { type: 'app_update', click_action: 'FLUTTER_NOTIFICATION_CLICK' },
      });
      sent += r.successCount || 0;
      failed += r.failureCount || 0;
    }
    res.json({ success: true, message: `Sent to ${sent} device${sent === 1 ? '' : 's'}`, data: { devices: tokens.length, sent, failed } });
  } catch (e) {
    console.error('[app-version] announce failed:', e.message);
    res.status(500).json({ success: false, message: 'Could not send the announcement' });
  }
};

module.exports = { getVersion, updateVersion, announce, compareVersions, parseVersion };
