// 2026-12-09 확정 코스를 읽는 사람 명단 (courses.memberIds)
// 전에는 방장이 아닌 참여자가 확정된 모임에서 나가거나 모임이 지워져 참여 기록이 없어지면, 일정만 남고 코스를 못 읽어서
// 빈 '저장된 코스'가 됐다. 이제 확정할 때 명단을 적고(예전 코스는 서버가 채움), 명단에 있으면 참여 기록 없이도 읽는다.
// 실행: firebase emulators:exec --only firestore --project demo-course "node rules_1209.test.cjs <rules 경로>"
const fs = require('node:fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, getDoc, setDoc, updateDoc, collection, query, where, getDocs, runTransaction } = require('firebase/firestore');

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

const participants = [
  { userId: 'A', nickname: '방장' },
  { userId: 'B', nickname: '친구' },
  { userId: 'D', nickname: '나간 친구' },
];

(async () => {
  const env = await initializeTestEnvironment({
    projectId: 'demo-course',
    firestore: { rules: fs.readFileSync(rulesPath, 'utf8'), host: '127.0.0.1', port: 8181 },
  });

  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    // 확정된 모임 S1: A 방장, B 참여 중, D는 확정 뒤 나감(참여 기록 없음)
    await setDoc(doc(db, 'group_sessions/S1'), { hostId: 'A', inviteCode: 'ABC123', status: 'confirmed', courseId: 'CNEW' });
    await setDoc(doc(db, 'group_members/S1_A'), { sessionId: 'S1', userId: 'A', isHost: true, inviteCode: 'ABC123' });
    await setDoc(doc(db, 'group_members/S1_B'), { sessionId: 'S1', userId: 'B', isHost: false, inviteCode: 'ABC123' });
    // 명단이 있는 확정 코스 (12/09 뒤에 확정)
    await setDoc(doc(db, 'courses/CNEW'), { userId: 'A', groupSessionId: 'S1', participants, memberIds: ['A', 'B', 'D'] });
    await setDoc(doc(db, 'course_places/PN1'), { courseId: 'CNEW', userId: 'A', order: 0 });
    await setDoc(doc(db, 'course_places/PN2'), { courseId: 'CNEW', userId: 'B', version: 1, order: 0 }); // B가 함께 고친 장소
    // 명단이 없는 예전 확정 코스 (서버 repairSchedules가 채우기 전)
    await setDoc(doc(db, 'courses/COLD'), { userId: 'A', groupSessionId: 'S1', participants });
    await setDoc(doc(db, 'course_places/PO1'), { courseId: 'COLD', userId: 'A', order: 0 });
    // 방장이 지운 모임의 코스: 모임 문서도 참여 기록도 없다 (forgetGroupSession이 지우기 전에 명단을 채움)
    await setDoc(doc(db, 'courses/CGONE'), { userId: 'A', groupSessionId: 'SGONE', participants, memberIds: ['A', 'B', 'D'] });
    await setDoc(doc(db, 'course_places/PG1'), { courseId: 'CGONE', userId: 'A', order: 0 });
    // 명단이 이상한 값 (목록이 아님)
    await setDoc(doc(db, 'courses/CBAD'), { userId: 'A', groupSessionId: 'SGONE', memberIds: 'D' });
    // D의 혼자 코스
    await setDoc(doc(db, 'courses/CD'), { userId: 'D' });
    await setDoc(doc(db, 'course_places/PD1'), { courseId: 'CD', userId: 'D', order: 0 });
  });

  const A = env.authenticatedContext('A').firestore();
  const B = env.authenticatedContext('B').firestore();
  const C = env.authenticatedContext('C').firestore();
  const D = env.authenticatedContext('D').firestore();
  const nobody = env.unauthenticatedContext().firestore();
  const places = (db, courseId) => getDocs(query(collection(db, 'course_places'), where('courseId', '==', courseId)));

  // ── 1. 나간 참여자 (명단에 있음, 참여 기록 없음) ──
  await check('left member in memberIds: read course', true, () => getDoc(doc(D, 'courses/CNEW')));
  await check('left member in memberIds: read places (schedule loads by courseId ==)', true, () => places(D, 'CNEW'));
  await check('left member: schedule list live query (courseId in [group, own solo])', true, () =>
    getDocs(query(collection(D, 'course_places'), where('courseId', 'in', ['CNEW', 'CD']))));
  await check('left member: old course without memberIds still blocked (server restores it)', false, () => getDoc(doc(D, 'courses/COLD')));
  await check('left member: old course places still blocked', false, () => places(D, 'COLD'));
  await check('memberIds that is not a list: blocked', false, () => getDoc(doc(D, 'courses/CBAD')));

  // ── 2. 방장이 모임을 지운 뒤 (모임 문서·참여 기록 없음) ──
  await check('deleted session: member in memberIds reads course', true, () => getDoc(doc(B, 'courses/CGONE')));
  await check('deleted session: member in memberIds reads places', true, () => places(B, 'CGONE'));

  // ── 3. 명단에 없는 사람은 여전히 못 읽는다 ──
  await check('outsider: cannot read course with memberIds', false, () => getDoc(doc(C, 'courses/CNEW')));
  await check('outsider: cannot read its places', false, () => places(C, 'CNEW'));
  await check('signed out: cannot read course', false, () => getDoc(doc(nobody, 'courses/CNEW')));
  await check('outsider: cannot read deleted-session course', false, () => getDoc(doc(C, 'courses/CGONE')));

  // ── 4. 명단은 주인(방장)만 바꾼다 (참여자·나간 사람이 남을 넣거나 빼지 못한다) ──
  await check('left member: cannot add someone to memberIds', false, () => updateDoc(doc(D, 'courses/CNEW'), { memberIds: ['A', 'B', 'D', 'C'] }));
  await check('member: cannot change memberIds', false, () => updateDoc(doc(B, 'courses/CNEW'), { memberIds: ['B'] }));
  await check('outsider: cannot add self to old course', false, () => updateDoc(doc(C, 'courses/COLD'), { memberIds: ['C'] }));
  await check('host (owner): still reads and updates own course', true, async () => {
    await getDoc(doc(A, 'courses/CNEW'));
    return updateDoc(doc(A, 'courses/CNEW'), { startTime: '18:30' });
  });

  // ── 5. 확정: 참여자 누구의 앱이든 명단을 적어 코스·장소·모두의 일정을 한 번에 만든다 (group_service _confirm) ──
  await check('member: confirm with memberIds (course + places + schedules)', true, () => runTransaction(B, async (t) => {
    t.set(doc(B, 'courses/CNEW2'), { userId: 'A', groupSessionId: 'S1', participants: participants.slice(0, 2), memberIds: ['A', 'B'] });
    t.set(doc(B, 'course_places/PN9'), { courseId: 'CNEW2', userId: 'A', order: 0 });
    t.set(doc(B, 'schedules/SN2A'), { userId: 'A', courseId: 'CNEW2' });
    t.set(doc(B, 'schedules/SN2B'), { userId: 'B', courseId: 'CNEW2' });
  }));
  await check('member who joined: reads the new course while still a member', true, () => getDoc(doc(B, 'courses/CNEW2')));

  console.log(`\n${pass} passed, ${fail} failed`);
  await env.cleanup();
  process.exit(fail ? 1 : 0);
})();
