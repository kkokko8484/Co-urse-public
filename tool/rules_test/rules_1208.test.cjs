// 2026-12-08 보안 점검 규칙: 모임 목록 막기, 초대 코드 문서, 초대 코드로만 참여, 건강 정보는 동의한 사람만
// 실행: firebase emulators:exec --only firestore --project demo-course "node rules_1208.test.cjs <rules 경로>"
const fs = require('node:fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const {
  doc, getDoc, setDoc, updateDoc, deleteDoc, collection, query, where, getDocs, runTransaction, writeBatch,
  serverTimestamp, Timestamp,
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

const consent = (health) => ({ version: 1, agreedAt: Timestamp.now(), noticedAt: Timestamp.now(), health });

(async () => {
  const env = await initializeTestEnvironment({
    projectId: 'demo-course',
    firestore: { rules: fs.readFileSync(rulesPath, 'utf8'), host: '127.0.0.1', port: 8181 },
  });

  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'group_sessions/S1'), { hostId: 'A', inviteCode: 'ABC123', status: 'collecting', expectedCount: 3 });
    await setDoc(doc(db, 'invite_codes/ABC123'), { sessionId: 'S1', hostId: 'A' });
    await setDoc(doc(db, 'group_members/S1_A'), { sessionId: 'S1', userId: 'A', isHost: true, inviteCode: 'ABC123' });
    await setDoc(doc(db, 'group_preferences/S1_A'), { sessionId: 'S1', userId: 'A', dietaryRestrictions: ['갑각류'] });
    await setDoc(doc(db, 'group_sessions/S1/private/consensus'), { tastes: { A: { dietary: ['갑각류'] } } });
    await setDoc(doc(db, 'group_sessions/S9'), { hostId: 'Z', inviteCode: 'ZZZ999', status: 'collecting' });
    await setDoc(doc(db, 'users/H'), { name: '건강동의', consent: consent(true) });
    await setDoc(doc(db, 'users/N'), { name: '건강거부', consent: consent(false) });
    await setDoc(doc(db, 'users/OLD'), { name: '예전', preferences: { foodTypes: ['한식'], dietaryRestrictions: ['갑각류'] } });
  });

  const A = env.authenticatedContext('A').firestore();
  const C = env.authenticatedContext('C').firestore();
  const H = env.authenticatedContext('H').firestore();
  const N = env.authenticatedContext('N').firestore();
  const OLD = env.authenticatedContext('OLD').firestore();
  const G = env.authenticatedContext('G1', { firebase: { sign_in_provider: 'anonymous' } }).firestore();
  const nobody = env.unauthenticatedContext().firestore();

  // ── 1. 모임 목록·초대 코드 ──
  await check('anyone signed in: cannot list all sessions', false, () => getDocs(collection(G, 'group_sessions')));
  await check('cannot list sessions by status', false, () => getDocs(query(collection(C, 'group_sessions'), where('status', '==', 'collecting'))));
  await check('guest: find session id by invite code doc', true, () => getDoc(doc(G, 'invite_codes/ABC123')));
  await check('guest: check a code that does not exist', true, () => getDoc(doc(G, 'invite_codes/NOPE00')));
  await check('cannot list invite codes', false, () => getDocs(collection(G, 'invite_codes')));
  await check('signed out: cannot read invite code', false, () => getDoc(doc(nobody, 'invite_codes/ABC123')));
  await check('guest: read session by id (after code)', true, () => getDoc(doc(G, 'group_sessions/S1')));

  // ── 2. 참여는 초대 코드를 아는 사람만 ──
  await check('join with the right invite code', true, () => runTransaction(G, async (t) => {
    const ref = doc(G, 'group_members/S1_G1');
    const snap = await t.get(ref);
    if (!snap.exists()) t.set(ref, { sessionId: 'S1', userId: 'G1', nickname: 'g', isHost: false, inviteCode: 'ABC123', status: 'joined' });
  }));
  await check('cannot join without invite code (old app / attacker)', false, () =>
    setDoc(doc(C, 'group_members/S9_C'), { sessionId: 'S9', userId: 'C', nickname: 'c', isHost: false }));
  await check('cannot join with a wrong invite code', false, () =>
    setDoc(doc(C, 'group_members/S9_C'), { sessionId: 'S9', userId: 'C', nickname: 'c', isHost: false, inviteCode: 'ABC123' }));
  await check('outsider: still cannot read private consensus', false, () => getDoc(doc(C, 'group_sessions/S1/private/consensus')));
  await check('outsider: still cannot read answers', false, () => getDoc(doc(C, 'group_preferences/S1_A')));
  await check('joined guest: can read consensus', true, () => getDoc(doc(G, 'group_sessions/S1/private/consensus')));
  await check('member: cannot move own record to another session', false, () => updateDoc(doc(G, 'group_members/S1_G1'), { sessionId: 'S9' }));
  await check('member: cannot change own invite code field', false, () => updateDoc(doc(G, 'group_members/S1_G1'), { inviteCode: 'ZZZ999' }));
  await check('member: mark survey done', true, () => updateDoc(doc(G, 'group_members/S1_G1'), { isCompleted: true }));
  await check('old member record without code: still updatable', true, async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'group_members/S1_C'), { sessionId: 'S1', userId: 'C', isHost: false });
    });
    return updateDoc(doc(C, 'group_members/S1_C'), { isCompleted: true });
  });

  // ── 3. 모임 만들기: 모임 + 방장 참여 기록 + 초대 코드 문서를 한 번에 ──
  await check('host: create session + member + invite code in one transaction', true, () => runTransaction(A, async (t) => {
    t.set(doc(A, 'group_sessions/S2'), { hostId: 'A', inviteCode: 'NEW222', status: 'collecting' });
    t.set(doc(A, 'group_members/S2_A'), { sessionId: 'S2', userId: 'A', isHost: true, inviteCode: 'NEW222' });
    t.set(doc(A, 'invite_codes/NEW222'), { sessionId: 'S2', hostId: 'A', createdAt: serverTimestamp() });
  }));
  await check('cannot point an invite code at someone else\'s session', false, () =>
    setDoc(doc(C, 'invite_codes/ZZZ999'), { sessionId: 'S9', hostId: 'C', createdAt: serverTimestamp() }));
  await check('cannot create invite code with a different code than the session', false, () => runTransaction(A, async (t) => {
    t.set(doc(A, 'group_sessions/S3'), { hostId: 'A', inviteCode: 'AAA333', status: 'collecting' });
    t.set(doc(A, 'invite_codes/BBB333'), { sessionId: 'S3', hostId: 'A', createdAt: serverTimestamp() });
  }));
  await check('cannot overwrite an existing invite code', false, () =>
    setDoc(doc(A, 'invite_codes/ABC123'), { sessionId: 'S2', hostId: 'A', createdAt: serverTimestamp() }));
  await check('host: delete own invite code', true, () => deleteDoc(doc(A, 'invite_codes/NEW222')));
  await check('others: cannot delete invite code', false, () => deleteDoc(doc(C, 'invite_codes/ABC123')));
  await check('old-rules fallback: session without invite code doc still creatable', true, () => runTransaction(A, async (t) => {
    t.set(doc(A, 'group_sessions/S4'), { hostId: 'A', inviteCode: 'OLD444', status: 'collecting' });
    t.set(doc(A, 'group_members/S4_A'), { sessionId: 'S4', userId: 'A', isHost: true, inviteCode: 'OLD444' });
  }));

  // ── 4. 건강 정보는 동의한 사람만 ──
  const answer = (uid, extra) => ({ sessionId: 'S1', userId: uid, foodTypes: ['한식'], dietaryRestrictions: [], dietaryNote: '', dietaryStrict: false, ...extra });
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    for (const u of ['H', 'N']) await setDoc(doc(db, `group_members/S1_${u}`), { sessionId: 'S1', userId: u, inviteCode: 'ABC123' });
  });
  await check('consented: answer with allergies', true, () => setDoc(doc(H, 'group_preferences/S1_H'), answer('H', { dietaryRestrictions: ['갑각류'] })));
  await check('not consented: answer with allergies blocked', false, () => setDoc(doc(N, 'group_preferences/S1_N'), answer('N', { dietaryRestrictions: ['갑각류'] })));
  await check('not consented: free-text dietary note blocked', false, () => setDoc(doc(N, 'group_preferences/S1_N'), answer('N', { dietaryNote: '오이' })));
  await check('not consented: answer without health info ok', true, () => setDoc(doc(N, 'group_preferences/S1_N'), answer('N', {})));
  await check('guest without users doc: answer without health info ok', true, () => setDoc(doc(G, 'group_preferences/S1_G1'), answer('G1', {})));
  await check('guest without consent: allergies blocked', false, () => setDoc(doc(G, 'group_preferences/S1_G1'), answer('G1', { dietaryRestrictions: ['땅콩'] })));
  await check('guest: save consent on own users doc', true, () => setDoc(doc(G, 'users/G1'), { consent: consent(true) }, { merge: true }));
  await check('guest with consent: allergies ok', true, () => setDoc(doc(G, 'group_preferences/S1_G1'), answer('G1', { dietaryRestrictions: ['땅콩'] })));

  await check('consented: save allergies in my preferences', true, () => updateDoc(doc(H, 'users/H'), { 'preferences.dietaryRestrictions': ['갑각류'] }));
  await check('not consented: allergies in my preferences blocked', false, () => updateDoc(doc(N, 'users/N'), { preferences: { dietaryRestrictions: ['갑각류'] } }));
  await check('not consented: preferences without allergies ok', true, () => updateDoc(doc(N, 'users/N'), { preferences: { foodTypes: ['한식'], dietaryRestrictions: [] } }));
  await check('old member with allergies: cannot write other fields before consent', false, () => updateDoc(doc(OLD, 'users/OLD'), { name: '예전2' }));
  await check('old member: declining clears allergies first', true, () => updateDoc(doc(OLD, 'users/OLD'), {
    'preferences.dietaryRestrictions': [], 'preferences.dietaryStrict': false, 'preferences.dietaryNote': '',
  }));
  await check('old member: then save consent (health off)', true, () => setDoc(doc(OLD, 'users/OLD'), { consent: consent(false) }, { merge: true }));
  await check('withdraw health consent after clearing', true, async () => {
    await updateDoc(doc(H, 'users/H'), { 'preferences.dietaryRestrictions': [] });
    return setDoc(doc(H, 'users/H'), { consent: { health: false } }, { merge: true });
  });
  await check('cannot withdraw health consent while allergies remain', false, async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'users/H'), { consent: consent(true), preferences: { dietaryRestrictions: ['갑각류'] } });
    });
    return setDoc(doc(H, 'users/H'), { consent: { health: false } }, { merge: true });
  });
  await check('others: cannot read my users doc', false, () => getDoc(doc(C, 'users/H')));

  console.log(`\n${pass} passed, ${fail} failed`);
  await env.cleanup();
  process.exit(fail ? 1 : 0);
})();
