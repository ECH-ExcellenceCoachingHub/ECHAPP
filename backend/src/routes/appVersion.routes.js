const express = require('express');
const { protect } = require('../middleware/auth.middleware');
const { authorize } = require('../middleware/role.middleware');
const ctl = require('../controllers/appVersion.controller');

const router = express.Router();

// Public: the apps ask on start whether they must or may update.
router.get('/version', ctl.getVersion);
// Super admin: set versions after a release; push "update available" to every device.
router.put('/version', protect, authorize('admin'), ctl.updateVersion);
router.post('/version/announce', protect, authorize('admin'), (req, res) => ctl.announce(req, res));
router.get('/version/announce', protect, authorize('admin'), ctl.announceStatus);

module.exports = router;
