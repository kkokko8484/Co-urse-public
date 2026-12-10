/**
 * 마감·약속 알림 (docs/specs/push.md 5절). index.js의 pushReminders가 10분마다 부른다.
 *
 * 1. 마감 1시간 전: 응답(설문)·투표·의견 마감이 1시간 안으로 다가오면 아직 안 한 사람에게
 * 2. 마감 지남: 마감이 지났는데 모임이 그대로면(대기실을 연 사람이 없어 진행이 멈춤) 앱을 열어 달라고.
 *    모임 진행은 앱이 한다 (group_service.dart advanceIfReady). 누군가 열면 그 앱이 코스를 만들거나 확정한다.
 * 3. 약속 전날 저녁 8시부터: 내일 일정(혼자·모임 모두, schedules)의 시각·만나는 곳·날씨
 *
 * 같은 알림은 한 번만 보낸다: push_reminders/{key}를 create()로 먼저 만들고, 이미 있으면 보내지 않는다.
 * 마감·약속 시각을 바꾸면 key가 달라져 새 시각에 맞춰 다시 알린다.
 * 정하는 부분(plan*)은 Firebase와 상관없는 순수 함수라 reminders.test.js로 확인한다.
 */
const {toMessage, deadTokenCodes} = require('./messages');
const {toKst, fromKst, startOfDay, courseWeather, weatherText, HOUR_MS, DAY_MS} = require('./weather');

const MINUTE_MS = 60 * 1000;

/** 마감 몇 분 전부터 "곧 마감" 알림을 보내나 (10분마다 도니 실제로는 50~60분 전). 10분도 안 남았으면 보내지 않는다 */
const SOON_MAX_MIN = 60;
const SOON_MIN_MIN = 10;

/** 마감이 지나고 이만큼 뒤부터 "마감 지남" (그 사이 대기실을 연 앱이 진행하면 보낼 필요가 없다). 이보다 오래되면 보내지 않는다 */
const CLOSED_AFTER_MIN = 2;
const CLOSED_WITHIN_MIN = 40;

/** 모임을 만들거나 후보가 나온 지 얼마 안 됐으면 "곧 마감"을 보내지 않는다 (만들자마자 재촉하지 않게) */
const QUIET_MIN = 30;

/** 약속 전날 몇 시부터 "내일 일정" 알림 (한국 시각) */
const EVENING_HOUR = 20;

/** 일정을 저장한 지 얼마 안 됐으면 "내일 일정"을 보내지 않는다 (방금 저장한 사람에게 또 알리지 않게) */
const FRESH_SCHEDULE_MIN = 60;

const WEEK = ['일', '월', '화', '수', '목', '금', '토'];
const pad = (n) => String(n).padStart(2, '0');

/** 실제 시각 → "19:30" (한국 시각) */
function hm(instant) {
  const k = toKst(instant);
  return `${pad(k.getUTCHours())}:${pad(k.getUTCMinutes())}`;
}

const minutesBetween = (a, b) => (b.getTime() - a.getTime()) / MINUTE_MS;

/** 마감이 "곧"인지: 지금부터 10분 넘게 ~ 60분 안 */
function isSoon(deadline, now) {
  const left = minutesBetween(now, deadline);
  return left > SOON_MIN_MIN && left <= SOON_MAX_MIN;
}

/** 마감이 막 지났는지: 2분 ~ 40분 전 */
function isJustClosed(deadline, now) {
  const past = minutesBetween(deadline, now);
  return past >= CLOSED_AFTER_MIN && past <= CLOSED_WITHIN_MIN;
}

/** 시작한 지 [QUIET_MIN]분이 지났는지 (모르면 지났다고 본다) */
function quietOver(since, now) {
  return !since || minutesBetween(since, now) >= QUIET_MIN;
}

const voted = (m, round) => m.voteRound === round && m.votes.length > 0;
const gaveOpinion = (m, round) => m.opinionRound === round;

/**
 * 마감 알림을 정한다.
 * @param {object[]} sessions sessionOf()로 바꾼 모임들
 * @param {Map<string, object[]>} membersOf 모임 id → memberOf()로 바꾼 참여자들
 * @param {Date} now
 * @returns {{key: string, sessionId: string, kind: string, title: string, body: string, to: string[]}[]}
 */
function planDeadlineReminders(sessions, membersOf, now) {
  const out = [];
  for (const s of sessions) {
    const members = (membersOf.get(s.id) || []).filter((m) => m.userId);
    if (members.length === 0) continue;
    const name = s.title || '모임';
    const add = (kind, title, body, to, at) => {
      const ids = [...new Set(to.map((m) => m.userId))];
      if (ids.length === 0) return;
      out.push({key: `${s.id}_${kind}_${s.round}_${at.getTime()}`, sessionId: s.id, kind, title, body, to: ids});
    };

    // ── 응답(설문) 마감 ──
    if (s.status === 'collecting' && s.deadline) {
      if (isSoon(s.deadline, now) && quietOver(s.scheduleSetAt || s.createdAt, now)) {
        add('surveySoon', '응답 마감까지 1시간도 안 남았어요',
          `${name} · ${hm(s.deadline)}에 마감돼요. 취향을 알려 주면 코스에 반영해요`,
          members.filter((m) => !m.isCompleted), s.deadline);
      } else if (isJustClosed(s.deadline, now)) {
        // group_service.dart surveyStep: 마감이 지나고 2명 이상 응답했으면 응답한 사람 기준으로 만든다
        const done = members.filter((m) => m.isCompleted).length;
        if (done >= 2) {
          add('surveyClosed', '응답이 마감됐어요',
            `${name} · 응답한 ${done}명의 취향으로 코스를 만들어요. 앱을 열면 바로 시작해요`,
            members, s.deadline);
        } else {
          add('surveyClosed', '응답 마감이 지났어요',
            done === 0
              ? `${name} · 아직 아무도 응답하지 않았어요. 응답이 있어야 코스를 만들 수 있어요`
              : `${name} · 아직 ${done}명만 응답했어요. 지금 응답하면 바로 코스를 만들어요`,
            members.filter((m) => !m.isCompleted), s.deadline);
        }
      }
    }

    // ── 투표·의견 마감 (방장이 마감을 켰을 때만. 끈 모임은 약속 30분 전에 앱이 정한다) ──
    if (s.status === 'voting' && s.voteDeadlineEnabled && s.voteDeadline && !s.mergingAt) {
      const round = s.round;
      if (isSoon(s.voteDeadline, now) && quietOver(s.generatingAt, now)) {
        if (s.opinionFlow) {
          // GroupSession.opinionVotersAmong: 설문을 낸 사람 + 이번 코스에 의견을 낸 사람 (아무도 없으면 모두)
          const voters = members.filter((m) => m.isCompleted || gaveOpinion(m, round));
          add('opinionSoon', '의견 마감까지 1시간도 안 남았어요',
            `${name} · ${hm(s.voteDeadline)}에 마감돼요. 바꾸고 싶은 곳이 있으면 그 전에 알려 주세요`,
            (voters.length ? voters : members).filter((m) => !gaveOpinion(m, round)), s.voteDeadline);
        } else {
          // GroupSession.votersAmong: 설문을 낸 사람 + 이번 라운드에 투표한 사람 (아무도 없으면 모두)
          const voters = members.filter((m) => m.isCompleted || voted(m, round));
          add('voteSoon', '투표 마감까지 1시간도 안 남았어요',
            `${name} · ${hm(s.voteDeadline)}에 마감돼요. 마음에 드는 코스에 투표해 주세요`,
            (voters.length ? voters : members).filter((m) => !voted(m, round)), s.voteDeadline);
        }
      } else if (isJustClosed(s.voteDeadline, now)) {
        if (s.opinionFlow) {
          add('opinionClosed', '의견 받기가 끝났어요',
            `${name} · 앱을 열면 모은 의견으로 코스를 정해요`, members, s.voteDeadline);
        } else {
          add('voteClosed', '투표가 끝났어요',
            `${name} · 앱을 열면 표를 세어 코스를 정해요`, members, s.voteDeadline);
        }
      }
    }
  }
  return out;
}

/** 'HH:mm' → 분 (잘못되면 null) */
function minutesOf(text) {
  const m = /^(\d{1,2}):(\d{2})$/.exec(String(text || '').trim());
  if (!m) return null;
  const h = Number(m[1]);
  const min = Number(m[2]);
  return h < 24 && min < 60 ? h * 60 + min : null;
}

/** 지금이 "내일 일정" 알림을 보낼 때인지 (한국 시각 저녁 8시 ~ 자정) */
function isTomorrowTime(now) {
  return toKst(now).getUTCHours() >= EVENING_HOUR;
}

/** 내일 0시 (실제 시각). schedules.date는 그날 한국 0시로 저장된다 (Kst.timestamp) */
function tomorrowStart(now) {
  return fromKst(new Date(startOfDay(toKst(now)).getTime() + DAY_MS));
}

/**
 * 내일 일정 알림을 정한다. 날씨는 runReminders가 붙인다.
 * @param {object[]} schedules scheduleOf()로 바꾼 일정들
 * @param {Map<string, object>} coursesById 코스 id → courseOf()로 바꾼 코스
 * @param {Date} now
 */
function planTomorrowReminders(schedules, coursesById, now) {
  if (!isTomorrowTime(now)) return [];
  const day = startOfDay(toKst(tomorrowStart(now)));
  const out = [];
  for (const s of schedules) {
    if (!s.userId || !s.date) continue;
    const course = coursesById.get(s.courseId);
    if (!course) continue; // 코스를 지운 일정
    if (startOfDay(toKst(s.date)).getTime() !== day.getTime()) continue;
    if (s.createdAt && minutesBetween(s.createdAt, now) < FRESH_SCHEDULE_MIN) continue;
    const startMin = minutesOf(s.startTime);
    if (startMin == null) continue;
    let endMin = minutesOf(s.endTime);
    if (endMin == null) endMin = startMin + 60 * (course.durationHours || 3);
    else if (endMin <= startMin) endMin += 24 * 60; // 자정을 넘기는 일정
    const start = new Date(day.getTime() + startMin * MINUTE_MS);
    const end = new Date(day.getTime() + endMin * MINUTE_MS);
    const place = course.meetingName;
    out.push({
      key: `${s.id}_tomorrow_${s.date.getTime()}_${pad(Math.floor(startMin / 60))}${pad(startMin % 60)}`,
      scheduleId: s.id,
      courseId: s.courseId,
      userId: s.userId,
      kind: 'tomorrow',
      title: `내일 ${pad(Math.floor(startMin / 60))}:${pad(startMin % 60)} 일정이 있어요`,
      lead: place ? `${place}에서 ${course.group ? '만나요' : '시작해요'}` : '',
      courseTitle: course.title,
      lat: course.lat,
      lng: course.lng,
      start,
      end,
    });
  }
  return out;
}

/** 내일 일정 알림 본문: "경복궁역에서 만나요 · 비 70%, 3~6° · 우산을 챙기세요" (날씨를 모르면 코스 이름) */
function tomorrowBody(plan, weather) {
  const tail = weatherText(weather) || plan.courseTitle || '';
  return [plan.lead, tail].filter(Boolean).join(' · ') || '일정 탭에서 코스를 확인해 보세요';
}

/** 일정 알림 FCM 메시지 (누르면 일정 탭에서 그 일정을 연다: lib/services/push_service.dart) */
function toScheduleMessage(push, tokens) {
  return {
    tokens,
    notification: {title: push.title, body: push.body},
    data: {kind: push.kind, scheduleId: push.scheduleId, courseId: push.courseId || ''},
    android: {
      priority: 'high',
      notification: {channelId: 'schedule', tag: `schedule_${push.scheduleId}`, color: '#FF7A29'},
    },
  };
}

// ── Firestore 문서 → 순수 값 ──

const dateOf = (v) => (v && typeof v.toDate === 'function' ? v.toDate() : v instanceof Date ? v : null);

function sessionOf(id, d) {
  return {
    id,
    title: d.title || '모임',
    status: d.status,
    deadline: dateOf(d.deadline),
    voteDeadline: dateOf(d.voteDeadline),
    voteDeadlineEnabled: d.voteDeadlineEnabled !== false,
    round: typeof d.round === 'number' ? d.round : 0,
    opinionFlow: d.opinionFlow === true,
    mergingAt: dateOf(d.mergingAt),
    scheduleSetAt: dateOf(d.scheduleSetAt),
    createdAt: dateOf(d.createdAt),
    generatingAt: dateOf(d.generatingAt),
  };
}

function memberOf(d) {
  const opinion = d.opinion;
  const validOpinion = opinion && (opinion.kind === 'like' || opinion.kind === 'change');
  // 2026-12-07 'AI에게 수정 요청하기': 요청을 낸 사람도 응답한 사람이다 (가장 최근 코스의 요청)
  const requestRounds = (Array.isArray(d.requests) ? d.requests : [])
    .map((r) => (r && typeof r.round === 'number' ? r.round : null))
    .filter((r) => r !== null);
  const requestRound = requestRounds.length ? Math.max(...requestRounds) : null;
  const opinionRound = validOpinion ? (typeof opinion.round === 'number' ? opinion.round : 0) : null;
  return {
    userId: d.userId || '',
    isCompleted: d.isCompleted === true,
    votes: Array.isArray(d.votes) ? d.votes : [],
    voteRound: typeof d.voteRound === 'number' ? d.voteRound : -1,
    opinionRound: opinionRound !== null && (requestRound === null || opinionRound >= requestRound) ? opinionRound : requestRound,
  };
}

function scheduleOf(id, d) {
  return {
    id,
    userId: d.userId || '',
    courseId: d.courseId || '',
    date: dateOf(d.date),
    startTime: d.startTime || '',
    endTime: d.endTime || '',
    createdAt: dateOf(d.createdAt),
  };
}

function courseOf(d) {
  const loc = d.meetingLocation && typeof d.meetingLocation === 'object' ? d.meetingLocation : {};
  const lng = typeof loc.x === 'number' ? loc.x : null;
  const lat = typeof loc.y === 'number' ? loc.y : null;
  return {
    title: d.headerTitle || '',
    meetingName: (loc.displayName || loc.name || '').toString().trim(),
    lat,
    lng,
    group: d.mode === 'friends' || Boolean(d.groupSessionId),
    durationHours: typeof d.durationHours === 'number' ? d.durationHours : null,
  };
}

// ── 실행 ──

/** 이미 보낸 알림이면 false. 처음이면 표시를 남기고 true (동시에 두 번 돌아도 한 번만) */
async function claim(db, key, info, now) {
  try {
    await db.collection('push_reminders').doc(key).create({
      ...info,
      sentAt: now,
      // 오래된 표시는 필요 없다 (TTL 정책을 켜면 저절로 지워진다)
      expireAt: new Date(now.getTime() + 30 * DAY_MS),
    });
    return true;
  } catch (e) {
    if (e && (e.code === 6 || e.code === 'already-exists' || /ALREADY_EXISTS/.test(String(e.message)))) return false;
    throw e;
  }
}

async function tokenDocsOf(db, userIds) {
  const docs = [];
  for (let i = 0; i < userIds.length; i += 30) { // 'in' 조건은 한 번에 30개까지
    const snap = await db.collection('push_tokens').where('userId', 'in', userIds.slice(i, i + 30)).get();
    docs.push(...snap.docs);
  }
  return docs;
}

/** 보내고 지워진 폰(토큰)은 정리한다. 보낸 수를 돌려준다 */
async function sendTo(messaging, tokenDocs, message) {
  if (tokenDocs.length === 0) return {success: 0, failure: 0};
  const res = await messaging.sendEachForMulticast({...message, tokens: tokenDocs.map((d) => d.id)});
  const dead = tokenDocs.filter((_, i) => {
    const r = res.responses[i];
    return r && !r.success && r.error && deadTokenCodes.includes(r.error.code);
  });
  await Promise.all(dead.map((d) => d.ref.delete()));
  return {success: res.successCount, failure: res.failureCount};
}

/**
 * 한 번 돌기: 정하고, 처음 보내는 것만 보낸다.
 * @param {{db: object, messaging: object, now?: Date, fetchImpl?: Function, log?: Function}} deps
 */
async function runReminders({db, messaging, now = new Date(), fetchImpl = fetch, log = () => {}}) {
  const stats = {planned: 0, sent: 0, failed: 0, skipped: 0};

  // 1·2. 마감 (응답 마감, 투표·의견 마감). 범위 조건 하나라 따로 색인이 필요 없다.
  const from = new Date(now.getTime() - CLOSED_WITHIN_MIN * MINUTE_MS);
  const to = new Date(now.getTime() + SOON_MAX_MIN * MINUTE_MS);
  const sessions = new Map();
  for (const field of ['deadline', 'voteDeadline']) {
    const snap = await db.collection('group_sessions').where(field, '>=', from).where(field, '<=', to).get();
    for (const doc of snap.docs) sessions.set(doc.id, sessionOf(doc.id, doc.data()));
  }
  const live = [...sessions.values()].filter((s) => s.status === 'collecting' || s.status === 'voting');
  const membersOf = new Map();
  for (const s of live) {
    const snap = await db.collection('group_members').where('sessionId', '==', s.id).get();
    membersOf.set(s.id, snap.docs.map((d) => memberOf(d.data())));
  }
  for (const push of planDeadlineReminders(live, membersOf, now)) {
    stats.planned++;
    if (!(await claim(db, push.key, {kind: push.kind, sessionId: push.sessionId}, now))) {
      stats.skipped++;
      continue;
    }
    const tokens = await tokenDocsOf(db, push.to);
    const r = await sendTo(messaging, tokens, toMessage(push, push.sessionId, []));
    stats.sent += r.success;
    stats.failed += r.failure;
    log(`모임 ${push.sessionId} ${push.kind}: ${push.to.length}명, ${r.success}건 보냄`);
  }

  // 3. 내일 일정 (저녁 8시부터)
  if (isTomorrowTime(now)) {
    const start = tomorrowStart(now);
    const snap = await db.collection('schedules')
      .where('date', '>=', start)
      .where('date', '<', new Date(start.getTime() + DAY_MS))
      .get();
    const schedules = snap.docs.map((d) => scheduleOf(d.id, d.data()));
    const courses = new Map();
    for (const id of new Set(schedules.map((s) => s.courseId).filter(Boolean))) {
      const doc = await db.collection('courses').doc(id).get();
      if (doc.exists) courses.set(id, courseOf(doc.data()));
    }
    const weatherCache = new Map();
    for (const plan of planTomorrowReminders(schedules, courses, now)) {
      stats.planned++;
      if (!(await claim(db, plan.key, {kind: plan.kind, scheduleId: plan.scheduleId}, now))) {
        stats.skipped++;
        continue;
      }
      let weather = null;
      if (plan.lat != null && plan.lng != null) {
        const cacheKey = `${plan.lat.toFixed(2)},${plan.lng.toFixed(2)}|${plan.start.getTime()}|${plan.end.getTime()}`;
        if (!weatherCache.has(cacheKey)) {
          weatherCache.set(cacheKey, await courseWeather({
            lat: plan.lat, lng: plan.lng, from: plan.start, to: plan.end, now, fetchImpl,
          }));
        }
        weather = weatherCache.get(cacheKey);
      }
      const push = {...plan, body: tomorrowBody(plan, weather)};
      const tokens = await tokenDocsOf(db, [plan.userId]);
      const r = await sendTo(messaging, tokens, toScheduleMessage(push, []));
      stats.sent += r.success;
      stats.failed += r.failure;
      log(`일정 ${plan.scheduleId} 내일 알림: ${r.success}건 보냄${weather ? '' : ' (날씨 없음)'}`);
    }
  }
  return stats;
}

module.exports = {
  planDeadlineReminders,
  planTomorrowReminders,
  tomorrowBody,
  toScheduleMessage,
  sessionOf,
  memberOf,
  scheduleOf,
  courseOf,
  minutesOf,
  isTomorrowTime,
  tomorrowStart,
  runReminders,
  HOUR_MS,
};
