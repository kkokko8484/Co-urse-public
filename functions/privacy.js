/**
 * 개인정보 정리 (2026-12-08 보안 점검, docs/specs/privacy.md).
 * - 모임에서 나가거나 탈퇴해서 참여 기록이 지워지면: 그 모임의 계산 재료(private/consensus)에서 그 사람의 취향을 빼고,
 *   모임 문서의 후보 코스에 남은 그 사람 몫(만족도·이유·음식 표시)도 뺀다.
 * - 모임이 지워지면: 계산 재료·초대 코드·참여 기록·설문 응답을 함께 지운다.
 * - 탈퇴(로그인 계정 삭제)하면: 카카오 연결 기록·푸시 주소·남은 참여 기록과 응답을 지운다.
 * - 약속 날짜가 30일 지난 모임: 설문 응답·계산 재료·초대 코드를 지우고 후보의 사람별 몫을 뺀다
 *   (확정 코스·일정은 참여자들이 계속 보므로 모임 문서와 참여 기록은 남긴다).
 * - 2026-12-09: 참여 기록이 지워져도 확정 코스는 일정이 남은 사람이 계속 보도록, 지우기 전에 코스의 읽는 사람 명단
 *   (courses.memberIds)을 확정 때 참여자로 채운다. 앱이 코스를 다 읽지 못한 일정을 만나면 repairSchedules가
 *   예전 코스의 명단을 채우거나, 다시 볼 수 없는 일정을 지운다 (빈 일정이 남지 않게, scheduleRepairPlan).
 * 여기 함수는 Firestore 없이 시험할 수 있는 것만. 읽고 쓰는 것은 index.js.
 */

/** 약속 날짜가 지나고 이만큼 뒤에 모임의 개인정보를 지운다 */
const RETENTION_DAYS = 30;

/** 모임 문서에서 사람별 값(uid가 키)이 들어 있는 곳 */
const PER_PERSON_FIELDS = ['candidates', 'opinionResults'];

/** 한 사람의 설문 답이 담긴 코스에만 있는 칸 (FirestoreService.saveCourse가 늘 적는다). 이런 코스는 읽는 사람 명단을 채우지 않는다 */
const PERSONAL_COURSE_FIELDS = ['dietaryRestrictions', 'dietaryNote', 'strictDietary', 'foodTypes', 'courseSlots', 'avoidFactors'];

/**
 * [value] 안의 맵에서 키가 [uids] 중 하나인 항목을 모두 뺀 사본. 바뀐 게 없으면 같은 값을 돌려준다.
 * 배열·맵을 따라 내려간다. Firestore Timestamp 같은 객체(맵이 아닌 클래스)는 그대로 둔다.
 */
function withoutPeople(value, uids) {
  const drop = new Set(uids);
  let changed = false;
  function walk(v) {
    if (Array.isArray(v)) {
      const out = v.map(walk);
      return out.some((x, i) => x !== v[i]) ? out : v;
    }
    if (v && typeof v === 'object' && Object.getPrototypeOf(v) === Object.prototype) {
      const out = {};
      let mine = false;
      for (const [k, x] of Object.entries(v)) {
        if (drop.has(k)) {
          mine = true;
          continue;
        }
        const y = walk(x);
        if (y !== x) mine = true;
        out[k] = y;
      }
      if (mine) {
        changed = true;
        return out;
      }
      return v;
    }
    return v;
  }
  const result = walk(value);
  return changed ? result : value;
}

/** 모임 문서에서 [uids]의 몫을 뺀 바꿀 값 (바꿀 게 없으면 빈 객체) */
function sessionScrub(session, uids) {
  const update = {};
  for (const field of PER_PERSON_FIELDS) {
    if (!(field in (session || {}))) continue;
    const next = withoutPeople(session[field], uids);
    if (next !== session[field]) update[field] = next;
  }
  return update;
}

/** 이 모임이 보관 기간을 넘었는지 (약속 날짜 + [RETENTION_DAYS]일) */
function pastRetention(meetingDate, now = new Date()) {
  if (!(meetingDate instanceof Date) || Number.isNaN(meetingDate.getTime())) return false;
  return now.getTime() - meetingDate.getTime() > RETENTION_DAYS * 24 * 60 * 60 * 1000;
}

/** 지울 기준 시각 (이보다 약속 날짜가 이르면 지운다) */
function retentionCutoff(now = new Date()) {
  return new Date(now.getTime() - RETENTION_DAYS * 24 * 60 * 60 * 1000);
}

/**
 * 확정 코스를 읽는 사람 명단(memberIds)에 더할 uid (2026-12-09).
 * 모임 코스(groupSessionId 있음)만 본다. 확정할 때 적은 참여자(participants[].userId) 중 명단에 아직 없는 사람.
 * 명단이 없던 예전 코스는 모임에서 나가거나 모임이 지워져 참여 기록이 없어지면 그 사람 일정이 빈 '저장된 코스'가 됐다.
 */
function courseMemberIdsToAdd(course) {
  if (!course || !course.groupSessionId || !Array.isArray(course.participants)) return [];
  // '내 일정만' 고쳐 만든 복사 코스(saveCourse가 만든 것)는 모임 정보를 옮겨 받아도 그 사람의 설문 답(못 먹는 음식 등)이
  // 담겨 있어서 남에게 열지 않는다. 확정 코스(group_service _confirm)는 이 칸을 적은 적이 없다.
  if (PERSONAL_COURSE_FIELDS.some((key) => key in course)) return [];
  const have = new Set(Array.isArray(course.memberIds) ? course.memberIds : []);
  const out = [];
  for (const p of course.participants) {
    const uid = p && typeof p.userId === 'string' ? p.userId : '';
    if (uid && !have.has(uid) && !out.includes(uid)) out.push(uid);
  }
  return out;
}

/**
 * [uid]의 일정이 가리키는 코스 중 명단을 채워야 다시 볼 수 있는 것 (repairSchedules).
 * 내가 주인이 아니고, 모임 코스이고, 확정할 때 참여자였는데 명단에 없는 코스만 고른다.
 * (일정에서 '내 일정만' 고쳐 만든 코스는 내가 주인이라 빠진다: 그 코스에는 내 설문 답이 있어서 남에게 열면 안 된다)
 * [courses]: 코스 id → 코스 데이터 (없는 코스는 넣지 않는다). 돌려주는 값: [{courseId, add: [uid…]}]
 */
function coursesToRestore(uid, courses) {
  const out = [];
  for (const [courseId, course] of courses) {
    if (!course || course.userId === uid) continue;
    const add = courseMemberIdsToAdd(course);
    if (add.includes(uid)) out.push({courseId, add});
  }
  return out;
}

/** 장소가 없는 코스라도 막 만든 것은 아직 장소를 쓰는 중일 수 있어서 이만큼 지나야 일정을 지운다 */
const EMPTY_COURSE_GRACE_MS = 10 * 60 * 1000;

/**
 * [uid]의 일정을 고칠 계획 (repairSchedules, 2026-12-09). 코스를 볼 수 없거나 장소가 없는 '빈 일정'이 남지 않게 한다.
 * - restore: 명단(memberIds)을 채우면 다시 보이는 모임 코스 ([coursesToRestore])
 * - remove: 다시 볼 수 없는 일정. 코스 id가 없음, 코스가 없음, 볼 수 있는 사람이 아님(주인·명단·지금 참여자 모두 아님),
 *   장소가 하나도 없는 코스 ([emptyCourseIds], 서버가 센 것)
 * - removeCourses: 지운 일정만 쓰던 내 혼자 코스 중 장소가 없는 것 (FirestoreService.deleteSchedule과 같은 기준)
 * [schedules]: [{id, courseId}], [courses]: 코스 id → 코스 데이터 (있는 것만), [memberOf]: 내가 지금 참여 중인 모임 id
 * (참여 기록이 있으면 명단 없이도 읽는다, firestore.rules isMember)
 */
function scheduleRepairPlan(uid, schedules, courses, memberOf = new Set(), emptyCourseIds = new Set()) {
  const restore = coursesToRestore(uid, courses);
  const restored = new Set(restore.map((r) => r.courseId));
  const canRead = (courseId, course) =>
    course.userId === uid ||
    (Array.isArray(course.memberIds) && course.memberIds.includes(uid)) ||
    restored.has(courseId) ||
    (typeof course.groupSessionId === 'string' && course.groupSessionId !== '' && memberOf.has(course.groupSessionId));

  const remove = [];
  for (const s of schedules) {
    const course = s.courseId ? courses.get(s.courseId) : undefined;
    if (!course || !canRead(s.courseId, course) || emptyCourseIds.has(s.courseId)) remove.push(s.id);
  }
  const removed = new Set(remove);
  const stillUsed = new Set(schedules.filter((s) => !removed.has(s.id)).map((s) => s.courseId));
  const removeCourses = [];
  for (const courseId of new Set(schedules.filter((s) => removed.has(s.id)).map((s) => s.courseId))) {
    const course = courses.get(courseId);
    if (course && emptyCourseIds.has(courseId) && course.userId === uid && !course.groupSessionId && !stillUsed.has(courseId)) {
      removeCourses.push(courseId);
    }
  }
  return {restore, remove, removeCourses};
}

/** 장소가 없는 코스의 일정을 지워도 될 만큼 오래됐는지 (createdAt: Firestore 시각 또는 없음) */
function emptyCourseOldEnough(createdAt, now = Date.now()) {
  const ms = createdAt && typeof createdAt.toMillis === 'function' ? createdAt.toMillis() : 0;
  return now - ms >= EMPTY_COURSE_GRACE_MS;
}

module.exports = {
  RETENTION_DAYS,
  PER_PERSON_FIELDS,
  withoutPeople,
  sessionScrub,
  pastRetention,
  retentionCutoff,
  courseMemberIdsToAdd,
  coursesToRestore,
  scheduleRepairPlan,
  emptyCourseOldEnough,
};
