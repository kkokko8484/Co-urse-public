const test = require('node:test');
const assert = require('node:assert/strict');
const {
  withoutPeople, sessionScrub, pastRetention, retentionCutoff, RETENTION_DAYS, courseMemberIdsToAdd, coursesToRestore,
  scheduleRepairPlan, emptyCourseOldEnough,
} = require('./privacy');

test('withoutPeople: 사람별 맵에서 그 사람 몫만 뺀다', () => {
  const candidates = [
    {
      id: 'A',
      satisfaction: {u1: 0.7, u2: 0.6},
      reasons: {u1: '좋아요', u2: '괜찮아요'},
      stops: [{name: '식당', tasteMarks: {u1: ['돈가스'], u2: ['족발']}}, {name: '노래방'}],
    },
  ];
  const out = withoutPeople(candidates, ['u2']);
  assert.deepEqual(out[0].satisfaction, {u1: 0.7});
  assert.deepEqual(out[0].reasons, {u1: '좋아요'});
  assert.deepEqual(out[0].stops[0].tasteMarks, {u1: ['돈가스']});
  // 안 바뀐 부분은 같은 객체 그대로
  assert.equal(out[0].stops[1], candidates[0].stops[1]);
  // 원본은 그대로
  assert.deepEqual(Object.keys(candidates[0].satisfaction), ['u1', 'u2']);
});

test('withoutPeople: 바꿀 게 없으면 같은 값', () => {
  const v = [{satisfaction: {u1: 1}}];
  assert.equal(withoutPeople(v, ['nobody']), v);
});

test('withoutPeople: Timestamp 같은 클래스 객체는 건드리지 않는다', () => {
  class Ts {
    constructor() {
      this.u1 = 'x';
    }
  }
  const ts = new Ts();
  const v = {at: ts, satisfaction: {u1: 1}};
  const out = withoutPeople(v, ['u1']);
  assert.equal(out.at, ts);
  assert.deepEqual(out.satisfaction, {});
});

test('sessionScrub: 후보·의견 결과만 보고, 바뀐 것만 돌려준다', () => {
  const session = {
    hostId: 'u1',
    title: '모임',
    candidates: [{satisfaction: {u1: 0.5, u2: 0.9}}],
    opinionResults: [],
  };
  assert.deepEqual(sessionScrub(session, ['u2']), {candidates: [{satisfaction: {u1: 0.5}}]});
  assert.deepEqual(sessionScrub(session, ['u3']), {});
  // hostId 같은 값은 키가 아니라 값이라 건드리지 않는다
  assert.equal(sessionScrub({hostId: 'u2'}, ['u2']).hostId, undefined);
});

const groupCourse = (extra = {}) => ({
  userId: 'host',
  groupSessionId: 'S1',
  participants: [{userId: 'host', nickname: '방장'}, {userId: 'u1', nickname: '친구1'}, {userId: 'u2', nickname: '친구2'}],
  ...extra,
});

test('courseMemberIdsToAdd: 확정 때 참여자 중 명단에 없는 사람', () => {
  assert.deepEqual(courseMemberIdsToAdd(groupCourse()), ['host', 'u1', 'u2']);
  assert.deepEqual(courseMemberIdsToAdd(groupCourse({memberIds: ['host', 'u1']})), ['u2']);
  assert.deepEqual(courseMemberIdsToAdd(groupCourse({memberIds: ['host', 'u1', 'u2']})), []);
  // 혼자 코스·참여자 정보가 없는 코스·이상한 값은 건드리지 않는다
  assert.deepEqual(courseMemberIdsToAdd({userId: 'me', participants: [{userId: 'me'}]}), []);
  assert.deepEqual(courseMemberIdsToAdd({userId: 'host', groupSessionId: 'S1'}), []);
  assert.deepEqual(courseMemberIdsToAdd(groupCourse({participants: [{nickname: '이름만'}, null, {userId: 'u1'}, {userId: 'u1'}]})), ['u1']);
  assert.deepEqual(courseMemberIdsToAdd(null), []);
  // 설문 답이 담긴 복사 코스는 빈 목록이어도 열지 않는다
  assert.deepEqual(courseMemberIdsToAdd(groupCourse({userId: 'u1', dietaryRestrictions: []})), []);
  assert.deepEqual(courseMemberIdsToAdd(groupCourse({userId: 'u1', courseSlots: ['카페']})), []);
});

test('coursesToRestore: 내가 확정 때 참여자였던 남의 모임 코스만 명단을 채운다', () => {
  const courses = new Map([
    ['left', groupCourse()], // 나간 모임: 되살린다 (명단은 모두 채운다)
    ['filled', groupCourse({memberIds: ['host', 'u1', 'u2']})], // 이미 명단에 있다
    ['mine', groupCourse({userId: 'u1'})], // 내가 주인 ('내 일정만' 고쳐 만든 코스 포함): 남에게 열지 않는다
    ['other', groupCourse({participants: [{userId: 'host'}, {userId: 'u2'}]})], // 참여자가 아니었다
    // 남(u2)이 '내 일정만' 고쳐 만든 복사 코스: 모임 정보를 옮겨 받았지만 u2의 설문 답이 있다.
    // 내 일정을 이 코스로 바꿔 놓고 불러도 열지 않는다
    ['copy', groupCourse({userId: 'u2', dietaryRestrictions: ['갑각류'], foodTypes: [], courseSlots: ['식당']})],
    ['solo', {userId: 'host'}],
  ]);
  assert.deepEqual(coursesToRestore('u1', courses), [{courseId: 'left', add: ['host', 'u1', 'u2']}]);
  assert.deepEqual(coursesToRestore('stranger', courses), []);
});

test('scheduleRepairPlan: 다시 볼 수 없는 일정은 지우고, 예전 모임 코스는 되살린다 (빈 일정이 남지 않게)', () => {
  const courses = new Map([
    ['solo', {userId: 'u1', dietaryRestrictions: []}], // 내 혼자 코스
    ['left', groupCourse()], // 나간 모임의 예전 확정 코스 (명단 없음): 되살린다
    ['filled', groupCourse({memberIds: ['host', 'u1']})], // 명단에 있다
    ['current', groupCourse({participants: [{userId: 'host'}]})], // 참여자는 아니었지만 지금 참여 중 (참여 기록으로 읽는다)
    ['stranger', groupCourse({participants: [{userId: 'host'}, {userId: 'u2'}]})], // 나와 상관없는 모임 코스
    ['copy', groupCourse({userId: 'u2', dietaryRestrictions: ['갑각류']})], // 남이 '내 일정만' 고친 복사 코스
  ]);
  const schedules = [
    {id: 's-solo', courseId: 'solo'},
    {id: 's-left', courseId: 'left'},
    {id: 's-filled', courseId: 'filled'},
    {id: 's-current', courseId: 'current'},
    {id: 's-stranger', courseId: 'stranger'},
    {id: 's-copy', courseId: 'copy'},
    {id: 's-gone', courseId: 'deleted'}, // 코스가 지워졌다
    {id: 's-blank', courseId: ''}, // 코스 id가 없다
  ];
  const memberOf = new Set(['S1']);
  const plan = scheduleRepairPlan('u1', schedules, courses, new Set(), new Set());
  assert.deepEqual(plan.restore, [{courseId: 'left', add: ['host', 'u1', 'u2']}]);
  assert.deepEqual(plan.remove, ['s-current', 's-stranger', 's-copy', 's-gone', 's-blank']);
  assert.deepEqual(plan.removeCourses, []);

  // 지금 그 모임 참여자면 명단이 없어도 읽으므로 남긴다
  const asMember = scheduleRepairPlan('u1', schedules, courses, memberOf, new Set());
  assert.deepEqual(asMember.remove, ['s-gone', 's-blank']);
});

test('scheduleRepairPlan: 장소가 없는 코스의 일정은 지우고, 그 일정만 쓰던 내 혼자 코스도 지운다', () => {
  const courses = new Map([
    ['emptySolo', {userId: 'u1', dietaryRestrictions: []}],
    ['emptyGroup', groupCourse({memberIds: ['host', 'u1', 'u2']})],
    ['emptyOthers', {userId: 'u2'}], // 남의 코스 (볼 수도 없다)
    ['full', {userId: 'u1'}],
  ]);
  const schedules = [
    {id: 'a', courseId: 'emptySolo'},
    {id: 'b', courseId: 'emptySolo'}, // 같은 빈 코스를 쓰는 내 다른 일정
    {id: 'c', courseId: 'emptyGroup'},
    {id: 'd', courseId: 'full'},
    {id: 'e', courseId: 'emptyOthers'},
  ];
  const plan = scheduleRepairPlan('u1', schedules, courses, new Set(), new Set(['emptySolo', 'emptyGroup', 'emptyOthers']));
  assert.deepEqual(plan.remove, ['a', 'b', 'c', 'e']);
  // 모임 코스는 다른 사람도 쓰고, 남의 코스는 내 것이 아니라 지우지 않는다
  assert.deepEqual(plan.removeCourses, ['emptySolo']);
});

test('emptyCourseOldEnough: 막 만든 코스(10분 안)는 아직 장소를 쓰는 중일 수 있어 기다린다', () => {
  const now = Date.parse('2026-12-09T03:00:00Z');
  const at = (iso) => ({toMillis: () => Date.parse(iso)});
  assert.equal(emptyCourseOldEnough(at('2026-12-09T02:55:00Z'), now), false);
  assert.equal(emptyCourseOldEnough(at('2026-12-09T02:49:00Z'), now), true);
  assert.equal(emptyCourseOldEnough(undefined, now), true); // 만든 시각이 없는 예전 코스
});

test('보관 기간: 약속 날짜 + 30일이 지나야 지운다', () => {
  const now = new Date('2026-12-08T00:00:00Z');
  assert.equal(RETENTION_DAYS, 30);
  assert.equal(pastRetention(new Date('2026-11-01T00:00:00Z'), now), true);
  assert.equal(pastRetention(new Date('2026-11-20T00:00:00Z'), now), false);
  assert.equal(pastRetention(null, now), false);
  assert.equal(retentionCutoff(now).toISOString(), '2026-11-08T00:00:00.000Z');
});
