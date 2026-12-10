// 2026-12-07 추가 규칙 점검: 카톡 코스 카드 짧은 링크(shared_courses)·모임 예약 담당(group_sessions.reservations)
// 실행: firebase emulators:exec --only firestore --project demo-course "node rules_1207.test.cjs <rules 경로>"
const fs = require('node:fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const {
  doc, getDoc, setDoc, updateDoc, deleteDoc, collection, getDocs, runTransaction,
  serverTimestamp, Timestamp, FieldPath, deleteField,
} = require('firebase/firestore');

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

const days = (n) => Timestamp.fromDate(new Date(Date.now() + n * 24 * 3600 * 1000));
const share = (extra = {}) => ({ code: 'eyJ2IjoxfQ', createdAt: serverTimestamp(), expireAt: days(180), ...extra });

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
    await setDoc(doc(db, 'shared_courses/EXISTING0000000000ab'), { code: 'eyJ2IjoxfQ', createdAt: Timestamp.now(), expireAt: days(180) });
  });

  const A = env.authenticatedContext('A').firestore();
  const B = env.authenticatedContext('B').firestore();
  const C = env.authenticatedContext('C').firestore();
  const anon = env.authenticatedContext('G1', { firebase: { sign_in_provider: 'anonymous' } }).firestore();
  const nobody = env.unauthenticatedContext().firestore();

  // ── 카톡 코스 카드 짧은 링크 ──
  await check('share: signed-in user saves a course code', true, () => setDoc(doc(A, 'shared_courses/NEW1aaaaaaaaaaaaaaaa'), share()));
  await check('share: guest (anonymous) can save too', true, () => setDoc(doc(anon, 'shared_courses/NEW2aaaaaaaaaaaaaaaa'), share()));
  await check('share: signed out cannot save', false, () => setDoc(doc(nobody, 'shared_courses/NEW3aaaaaaaaaaaaaaaa'), share()));
  await check('share: no extra fields (no sender uid)', false, () => setDoc(doc(A, 'shared_courses/NEW4aaaaaaaaaaaaaaaa'), share({ uid: 'A' })));
  await check('share: code must be a string', false, () => setDoc(doc(A, 'shared_courses/NEW5aaaaaaaaaaaaaaaa'), share({ code: 12 })));
  await check('share: empty code refused', false, () => setDoc(doc(A, 'shared_courses/NEW6aaaaaaaaaaaaaaaa'), share({ code: '' })));
  await check('share: code up to 4000 chars', true, () => setDoc(doc(A, 'shared_courses/NEW7aaaaaaaaaaaaaaaa'), share({ code: 'a'.repeat(4000) })));
  await check('share: code over 4000 chars refused', false, () => setDoc(doc(A, 'shared_courses/NEW8aaaaaaaaaaaaaaaa'), share({ code: 'a'.repeat(4001) })));
  await check('share: createdAt must be server time', false, () => setDoc(doc(A, 'shared_courses/NEW9aaaaaaaaaaaaaaaa'), share({ createdAt: Timestamp.now() })));
  await check('share: expireAt within 400 days', false, () => setDoc(doc(A, 'shared_courses/NEWaaaaaaaaaaaaaaaaa'), share({ expireAt: days(500) })));
  await check('share: missing expireAt refused', false, () => setDoc(doc(A, 'shared_courses/NEWbaaaaaaaaaaaaaaaa'), { code: 'x', createdAt: serverTimestamp() }));
  await check('share: signed-out friend opens the link (get by id)', true, () => getDoc(doc(nobody, 'shared_courses/EXISTING0000000000ab')));
  await check('share: missing id reads as empty (not an error)', true, () => getDoc(doc(nobody, 'shared_courses/MISSING000000000000a')));
  await check('share: nobody can list shared courses', false, () => getDocs(collection(nobody, 'shared_courses')));
  await check('share: signed-in users cannot list either', false, () => getDocs(collection(C, 'shared_courses')));
  await check('share: cannot change a saved course', false, () => updateDoc(doc(A, 'shared_courses/NEW1aaaaaaaaaaaaaaaa'), { code: 'b' }));
  await check('share: cannot overwrite an existing course', false, () => setDoc(doc(C, 'shared_courses/EXISTING0000000000ab'), share()));
  await check('share: cannot delete', false, () => deleteDoc(doc(A, 'shared_courses/NEW1aaaaaaaaaaaaaaaa')));

  // ── 모임 예약 담당 (lib/services/group_service.dart claimReservation 등, 트랜잭션) ──
  const key = '1234567890';
  await check('reserve: member claims a place (transaction, FieldPath)', true, () => runTransaction(B, async (t) => {
    await t.get(doc(B, 'group_sessions/S1'));
    t.update(doc(B, 'group_sessions/S1'), new FieldPath('reservations', key), { userId: 'B', nickname: '민수', place: '어니언 성수', status: 'doing', at: serverTimestamp() });
  }));
  await check('reserve: member marks it done', true, () => runTransaction(B, async (t) => {
    await t.get(doc(B, 'group_sessions/S1'));
    t.update(doc(B, 'group_sessions/S1'), new FieldPath('reservations', key, 'status'), 'done', new FieldPath('reservations', key, 'at'), serverTimestamp());
  }));
  await check('reserve: name key with dots/spaces works', true, () => updateDoc(doc(B, 'group_sessions/S1'), new FieldPath('reservations', 'name_어니언 성수.점'), { userId: 'B', status: 'doing' }));
  await check('reserve: host releases someone else\'s claim', true, () => updateDoc(doc(A, 'group_sessions/S1'), new FieldPath('reservations', 'name_어니언 성수.점'), deleteField()));
  await check('reserve: outsider cannot claim', false, () => updateDoc(doc(C, 'group_sessions/S1'), new FieldPath('reservations', 'x'), { userId: 'C', status: 'doing' }));
  await check('reserve: signed out cannot claim', false, () => updateDoc(doc(nobody, 'group_sessions/S1'), new FieldPath('reservations', 'x'), { userId: 'Z', status: 'doing' }));
  await check('reserve: leaving member clears own claim in the same batch as leaving', true, () => runTransaction(B, async (t) => {
    await t.get(doc(B, 'group_sessions/S1'));
    t.update(doc(B, 'group_sessions/S1'), new FieldPath('reservations', key), deleteField(), 'expectedCount', 1);
    t.delete(doc(B, 'group_members/S1_B'));
  }));

  console.log('\n' + pass + ' passed, ' + fail + ' failed');
  await env.cleanup();
  process.exit(fail ? 1 : 0);
})().catch((e) => {
  console.error(e);
  process.exit(2);
});
