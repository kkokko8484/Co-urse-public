// Co:urse firestore.rules 점검 (2026-11-24 버그 점검 H10). 앱이 실제로 하는 읽기·쓰기를 흉내 낸다.
// 실행: firebase emulators:exec --only firestore --project demo-course "node rules.test.cjs <rules 경로>"
const fs = require('node:fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, getDoc, setDoc, updateDoc, collection, query, where, getDocs, writeBatch, runTransaction, serverTimestamp } = require('firebase/firestore');

const rulesPath = process.argv[2];
let pass = 0;
let fail = 0;

async function check(name, expectAllow, fn) {
  try {
    if (expectAllow) await assertSucceeds(fn());
    else await assertFails(fn());
    pass++;
    console.log('ok   ' + name);
  } catch (e) {
    fail++;
    console.log('FAIL ' + name + ' - ' + String((e && e.message) || e).split('\n')[0]);
  }
}

(async () => {
  const env = await initializeTestEnvironment({
    projectId: 'demo-course',
    firestore: { rules: fs.readFileSync(rulesPath, 'utf8'), host: '127.0.0.1', port: 8181 },
  });

  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'group_sessions/S1'), { hostId: 'A', inviteCode: 'ABC123', status: 'confirmed', expectedCount: 2 });
    await setDoc(doc(db, 'group_members/S1_A'), { sessionId: 'S1', userId: 'A', isHost: true });
    await setDoc(doc(db, 'group_members/S1_B'), { sessionId: 'S1', userId: 'B', isHost: false });
    await setDoc(doc(db, 'group_preferences/S1_A'), { sessionId: 'S1', userId: 'A', avoidFactors: ['peanut'] });
    await setDoc(doc(db, 'group_preferences/S1_B'), { sessionId: 'S1', userId: 'B', avoidFactors: [] });
    await setDoc(doc(db, 'courses/CG'), { userId: 'A', groupSessionId: 'S1' });
    await setDoc(doc(db, 'courses/CA'), { userId: 'A' });
    await setDoc(doc(db, 'courses/CB'), { userId: 'B' });
    await setDoc(doc(db, 'course_places/P1'), { courseId: 'CG', userId: 'A', order: 0 });
    await setDoc(doc(db, 'course_places/P2'), { courseId: 'CA', userId: 'A', order: 0 });
    await setDoc(doc(db, 'course_places/P3'), { courseId: 'CB', userId: 'B', order: 0 });
    await setDoc(doc(db, 'schedules/SA'), { userId: 'A', courseId: 'CA', title: 'a' });
    await setDoc(doc(db, 'schedules/SBG'), { userId: 'B', courseId: 'CG', title: 'g' });
  });

  const A = env.authenticatedContext('A').firestore();
  const B = env.authenticatedContext('B').firestore();
  const C = env.authenticatedContext('C').firestore();
  const anon = env.authenticatedContext('G1', { firebase: { sign_in_provider: 'anonymous' } }).firestore();
  const nobody = env.unauthenticatedContext().firestore();

  // 코스 장소 (일정 화면)
  await check('member: group course places (courseId ==)', true, () => getDocs(query(collection(B, 'course_places'), where('courseId', '==', 'CG'))));
  await check('member: places courseId in [group, own] (schedule list live query)', true, () => getDocs(query(collection(B, 'course_places'), where('courseId', 'in', ['CG', 'CB']))));
  await check('host: places courseId in [own solo, group]', true, () => getDocs(query(collection(A, 'course_places'), where('courseId', 'in', ['CA', 'CG']))));
  await check('outsider: cannot read group course places', false, () => getDocs(query(collection(C, 'course_places'), where('courseId', '==', 'CG'))));
  await check('outsider: cannot list all places', false, () => getDocs(collection(C, 'course_places')));
  await check('outsider: cannot read someone else solo places', false, () => getDocs(query(collection(C, 'course_places'), where('courseId', '==', 'CA'))));
  await check('owner: find own places by userId (account delete)', true, () => getDocs(query(collection(B, 'course_places'), where('userId', '==', 'B'))));
  await check('owner: update own place time', true, () => updateDoc(doc(B, 'course_places/P3'), { timeRange: '19:00 ~ 20:00' }));
  await check('owner: cannot change place owner', false, () => updateDoc(doc(B, 'course_places/P3'), { userId: 'C' }));

  // 코스
  await check('member: read group course', true, () => getDoc(doc(B, 'courses/CG')));
  await check('outsider: cannot read group course', false, () => getDoc(doc(C, 'courses/CG')));

  // 설문 응답
  await check('member: list answers of the session', true, () => getDocs(query(collection(B, 'group_preferences'), where('sessionId', '==', 'S1'))));
  await check('outsider: cannot list answers', false, () => getDocs(query(collection(C, 'group_preferences'), where('sessionId', '==', 'S1'))));
  await check('outsider: cannot get one answer', false, () => getDoc(doc(C, 'group_preferences/S1_A')));
  await check('anyone: check own (missing) answer by id', true, () => getDoc(doc(C, 'group_preferences/S1_C')));
  await check('own answers by userId (account delete)', true, () => getDocs(query(collection(B, 'group_preferences'), where('userId', '==', 'B'))));
  await check('guest: cannot list all answers', false, () => getDocs(collection(anon, 'group_preferences')));

  // 참여 기록
  await check('member: list members', true, () => getDocs(query(collection(B, 'group_members'), where('sessionId', '==', 'S1'))));
  await check('outsider: cannot list members', false, () => getDocs(query(collection(C, 'group_members'), where('sessionId', '==', 'S1'))));
  await check('own memberships by userId', true, () => getDocs(query(collection(C, 'group_members'), where('userId', '==', 'C'))));
  await check('check own (missing) membership by id', true, () => getDoc(doc(C, 'group_members/S1_C')));
  await check('join by invite code (transaction)', true, () => runTransaction(C, async (t) => {
    const ref = doc(C, 'group_members/S1_C');
    const snap = await t.get(ref);
    if (!snap.exists()) t.set(ref, { sessionId: 'S1', userId: 'C', nickname: 'c', isHost: false, inviteCode: 'ABC123' });
  }));
  await check('cannot join a missing session', false, () => setDoc(doc(C, 'group_members/SX_C'), { sessionId: 'SX', userId: 'C' }));
  await check('cannot create someone else membership', false, () => setDoc(doc(C, 'group_members/S1_D'), { sessionId: 'S1', userId: 'D' }));

  // 모임 문서
  await check('(12/08) guest: cannot list sessions by invite code any more', false, () => getDocs(query(collection(anon, 'group_sessions'), where('inviteCode', '==', 'ABC123'))));
  await check('(12/08) guest: read session by id', true, () => getDoc(doc(anon, 'group_sessions/S1')));
  await check('signed out: cannot read sessions', false, () => getDocs(collection(nobody, 'group_sessions')));
  await check('member: advance status', true, () => updateDoc(doc(B, 'group_sessions/S1'), { status: 'voting' }));
  await check('member: cannot take host', false, () => updateDoc(doc(B, 'group_sessions/S1'), { hostId: 'B' }));
  await check('member: cannot change invite code', false, () => updateDoc(doc(B, 'group_sessions/S1'), { inviteCode: 'ZZZ999' }));
  await check('host: hand over host when leaving', true, () => updateDoc(doc(A, 'group_sessions/S1'), { hostId: 'B' }));
  await check('guest outsider: cannot update session', false, () => updateDoc(doc(anon, 'group_sessions/S1'), { status: 'cancelled' }));
  await env.withSecurityRulesDisabled(async (ctx) => {
    await updateDoc(doc(ctx.firestore(), 'group_sessions/S1'), { hostId: 'A', status: 'confirmed' });
  });
  await check('create session and host membership in one batch', true, () => {
    const b = writeBatch(A);
    b.set(doc(A, 'group_sessions/S2'), { hostId: 'A', inviteCode: 'XYZ789', status: 'collecting' });
    b.set(doc(A, 'group_members/S2_A'), { sessionId: 'S2', userId: 'A', isHost: true, inviteCode: 'XYZ789' });
    b.set(doc(A, 'invite_codes/XYZ789'), { sessionId: 'S2', hostId: 'A', createdAt: serverTimestamp() });
    return b.commit();
  });

  // 모임 영역 수정(L9·H11) 뒤의 트랜잭션 흐름
  await check('create session and host membership in one transaction', true, () => runTransaction(A, async (t) => {
    t.set(doc(A, 'group_sessions/S3'), { hostId: 'A', inviteCode: 'QWE456', status: 'collecting', scheduleSetAt: new Date() });
    t.set(doc(A, 'group_members/S3_A'), { sessionId: 'S3', userId: 'A', isHost: true, inviteCode: 'QWE456' });
    t.set(doc(A, 'invite_codes/QWE456'), { sessionId: 'S3', hostId: 'A', createdAt: serverTimestamp() });
  }));
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'group_members/S3_B'), { sessionId: 'S3', userId: 'B', isHost: false });
    await setDoc(doc(db, 'group_members/S3_C'), { sessionId: 'S3', userId: 'C', isHost: false });
    await setDoc(doc(db, 'group_preferences/S3_C'), { sessionId: 'S3', userId: 'C' });
  });
  await check('member: submit survey in a transaction', true, () => runTransaction(B, async (t) => {
    await t.get(doc(B, 'group_sessions/S3'));
    await t.get(doc(B, 'group_members/S3_B'));
    t.set(doc(B, 'group_preferences/S3_B'), { sessionId: 'S3', userId: 'B', moods: [] });
    t.update(doc(B, 'group_members/S3_B'), { isCompleted: true });
  }));
  await check('member: vote in a transaction', true, () => runTransaction(B, async (t) => {
    await t.get(doc(B, 'group_sessions/S3'));
    await t.get(doc(B, 'group_members/S3_B'));
    t.update(doc(B, 'group_members/S3_B'), { votes: ['c1'], voteRound: 1 });
  }));
  await check('member: write generation heartbeat fields', true, () => updateDoc(doc(B, 'group_sessions/S3'), {
    status: 'generating', generatingBeat: new Date(), generatingBy: 'B', generatingRun: 'r1', generatingFrom: 'collecting',
  }));
  await check('member: leave in a transaction (count down + delete own records)', true, () => runTransaction(C, async (t) => {
    const s = await t.get(doc(C, 'group_sessions/S3'));
    const m = await t.get(doc(C, 'group_members/S3_C'));
    const p = await t.get(doc(C, 'group_preferences/S3_C'));
    t.update(doc(C, 'group_sessions/S3'), { expectedCount: 2 });
    if (m.exists()) t.delete(doc(C, 'group_members/S3_C'));
    if (p.exists()) t.delete(doc(C, 'group_preferences/S3_C'));
    return s.exists();
  }));
  await check('host: leave in a transaction (hand over host)', true, () => runTransaction(A, async (t) => {
    await t.get(doc(A, 'group_sessions/S3'));
    await t.get(doc(A, 'group_members/S3_A'));
    await t.get(doc(A, 'group_preferences/S3_A'));
    t.update(doc(A, 'group_sessions/S3'), { expectedCount: 1, hostId: 'B' });
    t.delete(doc(A, 'group_members/S3_A'));
  }));
  await check('left member: cannot update the session any more', false, () => updateDoc(doc(C, 'group_sessions/S3'), { status: 'voting' }));

  // 일정
  await check('owner: edit schedule', true, () => updateDoc(doc(A, 'schedules/SA'), { title: 'b' }));
  await check('owner: cannot hand schedule to someone else', false, () => updateDoc(doc(A, 'schedules/SA'), { userId: 'B' }));
  await check('own schedules list', true, () => getDocs(query(collection(B, 'schedules'), where('userId', '==', 'B'))));
  await check('member: confirm (course + places + members schedules)', true, () => runTransaction(B, async (t) => {
    t.set(doc(B, 'courses/CG2'), { userId: 'A', groupSessionId: 'S1' });
    t.set(doc(B, 'course_places/P9'), { courseId: 'CG2', userId: 'A', order: 0 });
    t.set(doc(B, 'schedules/SG2A'), { userId: 'A', courseId: 'CG2' });
    t.set(doc(B, 'schedules/SG2B'), { userId: 'B', courseId: 'CG2' });
  }));
  await check('cannot add schedule for a non-member', false, () => runTransaction(B, async (t) => {
    t.set(doc(B, 'courses/CG3'), { userId: 'A', groupSessionId: 'S1' });
    t.set(doc(B, 'schedules/SG3D'), { userId: 'D', courseId: 'CG3' });
  }));
  await check('member: apply edit as new places version', true, () => setDoc(doc(B, 'course_places/P10'), { courseId: 'CG', userId: 'A', version: 1, order: 0 }));

  // 나가기
  await check('member: delete own membership and answer', true, () => {
    const b = writeBatch(B);
    b.delete(doc(B, 'group_members/S1_B'));
    b.delete(doc(B, 'group_preferences/S1_B'));
    return b.commit();
  });
  await check('after leaving: cannot read answers', false, () => getDocs(query(collection(B, 'group_preferences'), where('sessionId', '==', 'S1'))));

  console.log('\n' + pass + ' passed, ' + fail + ' failed');
  await env.cleanup();
  process.exit(fail ? 1 : 0);
})().catch((e) => {
  console.error(e);
  process.exit(2);
});
