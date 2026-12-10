// 모임 푸시 규칙 확인: cd functions && npm test
const test = require('node:test');
const assert = require('node:assert/strict');
const {pushesFor, toMessage} = require('./messages');

const base = {title: '토요일 모임', status: 'collecting', round: 0, courseVersion: 0, editProposals: []};
const kinds = (before, after) => pushesFor(before, after).map((p) => p.kind);

test('투표 시작, 다시 투표는 알리고 그대로면 알리지 않는다', () => {
  const voting = {...base, status: 'voting', round: 1};
  assert.deepEqual(kinds(base, voting), ['vote']);
  assert.deepEqual(kinds(voting, {...voting, round: 2}), ['vote']);
  assert.deepEqual(kinds(voting, {...voting}), []);
});

test('후보 만들기(generating)를 거쳐 새 라운드가 되면 알린다', () => {
  const generating = {...base, status: 'generating', round: 0};
  assert.deepEqual(kinds(generating, {...generating, status: 'voting', round: 1}), ['vote']);
  const regenerating = {...base, status: 'generating', round: 1};
  assert.deepEqual(kinds(regenerating, {...regenerating, status: 'voting', round: 2}), ['vote']);
});

test('재추천이 실패해 투표 중으로 되돌아가면(라운드 그대로) 다시 알리지 않는다', () => {
  const regenerating = {...base, status: 'generating', round: 1};
  assert.deepEqual(kinds(regenerating, {...regenerating, status: 'voting', round: 1}), []);
  // 실패를 여러 번 되풀이해도 마찬가지
  const voting = {...base, status: 'voting', round: 1};
  assert.deepEqual(kinds(voting, regenerating), []);
  assert.deepEqual(kinds(regenerating, voting), []);
});

test('과반 없음은 이번 라운드에서 처음 멈췄을 때 한 번만', () => {
  const voting = {...base, status: 'voting', round: 1};
  const stalled = {...voting, voteStalledRound: 1};
  assert.deepEqual(kinds(voting, stalled), ['stalled']);
  assert.deepEqual(kinds(stalled, {...stalled}), []);
  assert.deepEqual(kinds(voting, {...voting, voteStalledRound: 0}), []); // 지난 라운드 값
});

test('확정은 코스 이름과 함께', () => {
  const voting = {...base, status: 'voting', round: 1};
  const confirmed = {
    ...voting,
    status: 'confirmed',
    confirmedCandidateId: 'b',
    candidates: [{id: 'a', title: '성수 코스'}, {id: 'b', title: '을지로 코스'}],
  };
  const pushes = pushesFor(voting, confirmed);
  assert.deepEqual(pushes.map((p) => p.kind), ['confirmed']);
  assert.equal(pushes[0].body, '토요일 모임 · 을지로 코스');
});

test('새 수정 요청은 올린 사람을 빼고, 이미 있던 요청·끝난 요청은 다시 알리지 않는다', () => {
  const confirmed = {...base, status: 'confirmed', courseVersion: 1};
  const p1 = {id: 'p1', byUserId: 'u1', byNickname: '민지', status: 'open', changes: ['카페: A → B']};
  const withP1 = {...confirmed, editProposals: [p1]};
  const pushes = pushesFor(confirmed, withP1);
  assert.deepEqual(pushes.map((p) => p.kind), ['edit']);
  assert.deepEqual(pushes[0].except, ['u1']);
  assert.match(pushes[0].body, /민지님: 카페: A → B/);

  assert.deepEqual(kinds(withP1, {...withP1, editProposals: [{...p1, approvals: ['u2']}]}), []);
  const closed = {id: 'p2', byUserId: 'u2', status: 'cancelled', changes: []};
  assert.deepEqual(kinds(withP1, {...withP1, editProposals: [p1, closed]}), []);
});

test('확정 뒤 수정이 반영되면 알린다 (처음 확정할 때는 아님)', () => {
  const confirmed = {...base, status: 'confirmed', courseVersion: 1};
  assert.deepEqual(
    kinds(confirmed, {...confirmed, courseVersion: 2, lastEditChanges: ['1번: 식당 → 다른 식당']}),
    ['edited'],
  );
  const voting = {...base, status: 'voting', round: 1};
  assert.deepEqual(kinds(voting, {...voting, status: 'confirmed', courseVersion: 1}), ['confirmed']);
});

test('의견 받기 모임(2026-12-03): 코스가 나오면 의견을 내 달라고, 수정 제안은 방장에게만', () => {
  const voting = {...base, status: 'voting', round: 1, opinionFlow: true};
  const pushes = pushesFor(base, voting);
  assert.deepEqual(pushes.map((p) => p.kind), ['opinion']);
  assert.equal(pushes[0].only, null);

  const confirmed = {...base, status: 'confirmed', courseVersion: 1, opinionFlow: true, hostId: 'h'};
  const p1 = {id: 'p1', byUserId: 'u1', byNickname: '민지', status: 'open', changes: ['카페: A → B']};
  const withP1 = pushesFor(confirmed, {...confirmed, editProposals: [p1]});
  assert.deepEqual(withP1.map((p) => p.kind), ['proposal']);
  assert.deepEqual(withP1[0].only, ['h']);
  assert.match(withP1[0].body, /민지님: 카페: A → B\. 받을지 정해 주세요/);
  // 방장 것은 제안이 아니다 (방장은 바로 고친다)
  const byHost = {id: 'p2', byUserId: 'h', status: 'open', changes: []};
  assert.deepEqual(kinds(confirmed, {...confirmed, editProposals: [byHost]}), []);
  // 방장이 받아서 반영되면 모두에게 '수정됐어요'
  assert.deepEqual(
    kinds(confirmed, {...confirmed, courseVersion: 2, lastEditChanges: ['카페: A → B']}),
    ['edited'],
  );
});

test('예약 담당(2026-12-07): 예약을 마치면 마친 사람을 빼고 한 번만 알린다', () => {
  const confirmed = {...base, status: 'confirmed', reservations: {}};
  const doing = {...confirmed, reservations: {p1: {userId: 'u1', nickname: '민수', place: '방탈출카페', status: 'doing'}}};
  const done = {...confirmed, reservations: {p1: {userId: 'u1', nickname: '민수', place: '방탈출카페', status: 'done'}}};
  // 하기로만 한 건 알리지 않는다
  assert.deepEqual(kinds(confirmed, doing), []);
  const pushes = pushesFor(doing, done);
  assert.deepEqual(pushes.map((p) => p.kind), ['reserved']);
  assert.equal(pushes[0].title, '예약을 마쳤어요');
  assert.equal(pushes[0].body, '토요일 모임 · 민수님이 방탈출카페 예약을 마쳤어요');
  assert.deepEqual(pushes[0].except, ['u1']);
  // 그대로면 다시 알리지 않는다 (다른 필드가 바뀌어도)
  assert.deepEqual(kinds(done, {...done, honoreeId: 'u2'}), []);
  // 완료 취소 뒤 다시 마치면 다시 알린다, 다른 곳을 마쳐도 알린다
  assert.deepEqual(kinds(doing, done), ['reserved']);
  const two = {...done, reservations: {...done.reservations, p2: {userId: 'u2', nickname: '', place: '', status: 'done'}}};
  const second = pushesFor(done, two);
  assert.deepEqual(second.map((p) => p.kind), ['reserved']);
  assert.equal(second[0].body, '토요일 모임 · 참여자님이 가게 예약을 마쳤어요');
  // 예전 모임(필드 없음)·이상한 값은 무시
  assert.deepEqual(kinds(confirmed, {...confirmed, reservations: null}), []);
  assert.deepEqual(kinds({...confirmed, reservations: 'x'}, {...confirmed, reservations: {p1: null}}), []);
  // 확정 전에는 보지 않는다
  assert.deepEqual(kinds({...base, status: 'voting', round: 1}, {...done, status: 'voting', round: 1}), []);
});

test('취소', () => {
  assert.deepEqual(kinds(base, {...base, status: 'cancelled'}), ['cancelled']);
});

test('문서가 새로 생기거나 지워질 때는 보내지 않는다', () => {
  assert.deepEqual(pushesFor(undefined, base), []);
  assert.deepEqual(pushesFor(base, undefined), []);
});

test('메시지: 모임 id를 담고, 같은 모임 알림은 덮는다', () => {
  const msg = toMessage({kind: 'vote', title: 't', body: 'b'}, 's1', ['tok']);
  assert.deepEqual(msg.data, {sessionId: 's1', kind: 'vote'});
  assert.equal(msg.android.notification.tag, 's1');
  assert.equal(msg.android.notification.channelId, 'group');
});
