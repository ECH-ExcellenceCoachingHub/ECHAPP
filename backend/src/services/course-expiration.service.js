/**
 * Access periods of paid courses (private learners).
 *
 * When access ends the enrollment is KEPT: progress, completed lessons and
 * certificates stay, and the content endpoints refuse access because
 * accessExpirationDate is past. Renewing (paying again) reopens it where the
 * learner left off. (Before 2026-12-29 expired enrollments were deleted.)
 *
 * Reminders, once per end date: "ends in 5 days", "ends tomorrow", "ended".
 */
const Enrollment = require('../models/Enrollment');

const DAY = 24 * 3600 * 1000;
const WARN_DAYS = [5, 1];

function notifier() {
  return require('../controllers/notification.controller').NotificationController;
}

/** Reminder state for the enrollment's current end date (reset when it changed). */
function remindersFor(e) {
  const r = e.expiryReminders || {};
  const same = r.for && e.accessExpirationDate && new Date(r.for).getTime() === new Date(e.accessExpirationDate).getTime();
  return same ? { for: r.for, warnedDays: [...(r.warnedDays || [])], endedAt: r.endedAt || null } : { for: e.accessExpirationDate, warnedDays: [], endedAt: null };
}

class CourseExpirationService {
  /** Learners whose access ended: one "access ended, renew" notice each. Nothing is deleted. */
  static async notifyEnded(now = new Date()) {
    const ended = await Enrollment.find({
      accessExpirationDate: { $ne: null, $lt: now, $gt: new Date(now.getTime() - 30 * DAY) },
      viaBundle: null, // pack courses: one notice for the pack (passReminders)
    }).populate('courseId', 'title price');
    let sent = 0;
    for (const e of ended) {
      const r = remindersFor(e);
      if (r.endedAt || !e.courseId) continue;
      try {
        await notifier().createCourseExpirationNotification(e.userId, e.courseId.title, e.courseId._id);
        sent++;
      } catch (err) {
        console.error('[expiry] ended notice failed:', err.message);
      }
      r.endedAt = now;
      await Enrollment.updateOne({ _id: e._id }, { $set: { expiryReminders: r } });
    }
    return sent;
  }

  /** "Ends in 5 days" / "ends tomorrow", once each per end date. */
  static async sendExpirationWarnings(now = new Date()) {
    const soon = await Enrollment.find({
      accessExpirationDate: { $gt: now, $lte: new Date(now.getTime() + Math.max(...WARN_DAYS) * DAY) },
      viaBundle: null,
    }).populate('courseId', 'title');
    let sent = 0;
    for (const e of soon) {
      if (!e.courseId) continue;
      const left = Math.max(1, Math.ceil((new Date(e.accessExpirationDate) - now) / DAY));
      const r = remindersFor(e);
      // The smallest reminder that applies; the larger ones count as sent.
      const due = WARN_DAYS.filter((d) => left <= d && !r.warnedDays.includes(d));
      if (!due.length) continue;
      const days = Math.min(...due);
      try {
        await notifier().createCourseExpirationWarning(e.userId, e.courseId.title, left, e.courseId._id);
        sent++;
      } catch (err) {
        console.error('[expiry] warning failed:', err.message);
      }
      r.warnedDays = [...new Set([...r.warnedDays, ...WARN_DAYS.filter((d) => d >= days)])];
      await Enrollment.updateOne({ _id: e._id }, { $set: { expiryReminders: r } });
    }
    return sent;
  }

  /** Course packs: "ends in 5 days", "ends tomorrow", "ended", once each per end date. */
  static async passReminders(now = new Date()) {
    const BundlePass = require('../models/BundlePass');
    const passes = await BundlePass.find({
      endsAt: { $ne: null, $gt: new Date(now.getTime() - 30 * DAY), $lte: new Date(now.getTime() + Math.max(...WARN_DAYS) * DAY) },
    }).populate('bundleId', 'title');
    let ended = 0;
    let warned = 0;
    for (const p of passes) {
      if (!p.bundleId) continue;
      const r = remindersFor({ expiryReminders: p.expiryReminders, accessExpirationDate: p.endsAt });
      const name = `${p.bundleId.title} (course pack)`;
      try {
        if (p.endsAt <= now) {
          if (r.endedAt) continue;
          await notifier().createCourseExpirationNotification(p.userId, name, null);
          r.endedAt = now;
          ended++;
        } else {
          const left = Math.max(1, Math.ceil((p.endsAt - now) / DAY));
          const due = WARN_DAYS.filter((d) => left <= d && !r.warnedDays.includes(d));
          if (!due.length) continue;
          const days = Math.min(...due);
          await notifier().createCourseExpirationWarning(p.userId, name, left, null);
          r.warnedDays = [...new Set([...r.warnedDays, ...WARN_DAYS.filter((d) => d >= days)])];
          warned++;
        }
      } catch (err) {
        console.error('[expiry] pack reminder failed:', err.message);
      }
      await BundlePass.updateOne({ _id: p._id }, { $set: { expiryReminders: r } });
    }
    return { ended, warned };
  }

  /** One pass (also the admin "check now" button). */
  static async checkExpiredEnrollments(now = new Date()) {
    const packs = await this.passReminders(now);
    const ended = (await this.notifyEnded(now)) + packs.ended;
    const warned = (await this.sendExpirationWarnings(now)) + packs.warned;
    return { success: true, processedCount: ended, warned, message: `${ended} ended notice(s), ${warned} reminder(s) sent` };
  }

  static scheduleExpirationChecks(intervalMinutes = 60) {
    const run = () => this.checkExpiredEnrollments().catch((e) => console.error('[expiry] check failed:', e.message));
    setTimeout(run, 60 * 1000).unref?.();
    setInterval(run, intervalMinutes * 60 * 1000).unref?.();
  }
}

module.exports = CourseExpirationService;
