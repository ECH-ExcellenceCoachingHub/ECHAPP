const express = require('express');

const router = express.Router();

// Keeps one report short and free of control characters so it stays one log line.
const clip = (v, max) =>
  v == null ? undefined : String(v).replace(/[\r\n\t]+/g, ' ').slice(0, max);

// Public: the apps report errors users see (e.g. sign-in failures) so they show
// up in the server logs. No login needed, since most of these happen before sign-in.
// Rate-limited by the /api per-IP limit in server.js. Never send passwords here.
router.post('/', (req, res) => {
  const b = req.body || {};
  const entry = {
    source: clip(b.source, 60) || 'app',
    message: clip(b.message, 1000) || '(no message)',
    shownToUser: clip(b.shownToUser, 300),
    user: clip(b.user, 120),
    platform: clip(b.platform, 40),
    appVersion: clip(b.appVersion, 40),
    userAgent: clip(req.get('user-agent'), 200),
    ip: req.ip,
  };
  console.warn(`[CLIENT-ERROR] ${JSON.stringify(entry)}`);
  res.status(204).end();
});

module.exports = router;
