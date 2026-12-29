const express = require('express');
const { protect, optionalProtect } = require('../middleware/auth.middleware');
const { authorize } = require('../middleware/role.middleware');
const ctl = require('../controllers/bundle.controller');

const router = express.Router();
const admin = [protect, authorize('admin')];

router.get('/admin/list', ...admin, ctl.adminList);
router.post('/admin/preview', ...admin, ctl.preview);
router.get('/', optionalProtect, ctl.list);
router.get('/:id', optionalProtect, ctl.getOne);
router.post('/', ...admin, ctl.create);
router.put('/:id', ...admin, ctl.update);
router.delete('/:id', ...admin, ctl.remove);

module.exports = router;
