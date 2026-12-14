/**
 * App versions: the apps ask on start whether a newer version is out.
 *
 *   GET  /api/app/version            public: per platform latest + minimum version and store link
 *   PUT  /api/app/version            super admin: set them after publishing a release
 *   POST /api/app/version/announce   super admin: tell every user (push topic + tokens + bell + email)
 *   GET  /api/app/version/announce   super admin: progress / result of the last announcement
 *
 * Below `minVersion` the app blocks with "Update required"; below
 * `latestVersion` it suggests the update (dismissible).
 * Versions look like "1.8.0" or "1.8.0+47" (build number after +).
 */
const PlatformSettings = require('../models/PlatformSettings');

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
 * POST /api/app/version/announce { title?, message?, email? }
 * Reaches every user by topic push + every known token + in-app bell (+ email).
 * Runs in the background; GET /api/app/version/announce shows progress.
 */
const announce = async (req, res, deps) => {
  try {
    const s = await settingsDoc();
    const v = view(s);
    const version = v.android.latestVersion || v.windows.latestVersion;
    if (!version) {
      return res.status(400).json({ success: false, message: 'Save the newest version first, so the apps know what to update to' });
    }
    const title = String(req.body?.title || 'A new version of ECH is available').trim().slice(0, 120);
    const body = String(req.body?.message || v.message || 'Update the ECH app from the Play Store or Microsoft Store to get the latest features.').trim().slice(0, 300);
    const svc = require('../services/appUpdateAnnounce.service');
    const r = svc.start({ title, body, version, email: req.body?.email !== false, by: req.user?.id || null }, deps);
    if (!r.started) return res.status(409).json({ success: false, message: r.reason });
    if (req.waitForAnnounce) await r.done; // tests
    res.status(202).json({ success: true, message: 'Sending to everyone now. This can take a few minutes.', data: { status: 'sending' } });
  } catch (e) {
    console.error('[app-version] announce failed:', e.message);
    res.status(500).json({ success: false, message: `Could not send the announcement: ${e.message}` });
  }
};

/** GET /api/app/version/announce: result of the last announcement. */
const announceStatus = async (req, res) => {
  try {
    const s = await settingsDoc();
    const r = s.appRelease?.toObject ? s.appRelease.toObject() : (s.appRelease || {});
    res.json({ success: true, data: r.lastAnnounce || null });
  } catch (e) {
    res.status(500).json({ success: false, message: 'Could not read the announcement status' });
  }
};

module.exports = { getVersion, updateVersion, announce, announceStatus, compareVersions, parseVersion };
