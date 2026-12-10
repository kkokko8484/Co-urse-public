/**
 * Co:urse 서버 함수
 * groupPush: 모임 문서가 바뀌면 참여자들의 폰에 푸시를 보낸다. (docs/specs/push.md)
 * kakaoLogin: 카카오 로그인 토큰을 확인하고 Firebase 로그인 토큰을 만들어 준다. (docs/specs/kakao_login.md)
 * nearbyEventsDaily: 매일 새벽 이번 주 행사를 공공데이터에서 모아 홈에 보여 준다. (docs/specs/home_events.md)
 * hotPlacesDaily: 매일 새벽 동네 1~2곳씩 '요즘 뜨는 곳'을 다시 센다. (docs/specs/home_hot_places.md)
 * hotPlaceReported: '정보가 달라요' 신고가 30일 안 2건이 되면 그 가게를 사람 확인으로 돌린다.
 * pushReminders: 10분마다 마감 1시간 전·마감 지남·내일 일정(날씨 포함) 알림을 보낸다. (docs/specs/push.md 5절)
 * transitArrivals: '타는 법' 창의 버스·지하철 실시간 도착을 서울 API에서 받아 준다. (docs/specs/transport_modes.md 10절)
 * transitRoute: 웹 앱 대신 카카오 대중교통 길찾기를 물어 준다 (브라우저는 CORS로 막힘, functions/route.js).
 * forgetGroupMember·forgetGroupSession·forgetAccount·privacyRetentionDaily: 나가기·모임 삭제·탈퇴·보관 기간이 지나면
 *   남은 개인정보를 지운다. (functions/privacy.js, 2026-12-08 보안 점검)
 * repairSchedules: 앱이 코스를 다 읽지 못한 일정을 만나면, 예전 모임 코스는 읽는 사람 명단을 채워 되살리고
 *   다시 볼 수 없는 일정은 지운다 (빈 일정이 남지 않게, 2026-12-09).
 * 배포: firebase deploy --only functions
 */
const {onDocumentUpdated, onDocumentCreated, onDocumentDeleted} = require('firebase-functions/v2/firestore');
const functionsV1 = require('firebase-functions/v1');
const {onCall, HttpsError} = require('firebase-functions/v2/https');
const {onSchedule} = require('firebase-functions/v2/scheduler');
const {defineString, defineSecret} = require('firebase-functions/params');
const logger = require('firebase-functions/logger');
const {initializeApp} = require('firebase-admin/app');
const {getAuth} = require('firebase-admin/auth');
const {getFirestore, FieldValue, FieldPath, Timestamp} = require('firebase-admin/firestore');
const {getMessaging} = require('firebase-admin/messaging');
const {pushesFor, toMessage, deadTokenCodes} = require('./messages');
const {verifyKakaoToken, chooseUid, exchangeKakaoCode} = require('./kakao');
const {collectEvents, groupByCell} = require('./events');
const hot = require('./hotplaces');
const {createTransit, cleanKey} = require('./transit');
const {createRoute} = require('./route');
const privacy = require('./privacy');

// 공공데이터 인증키 (Google Secret Manager에 둔다. 저장소에 넣지 않는다).
// firebase functions:secrets:set TOUR_API_KEY / SEOUL_API_KEY. 한쪽 키만 있으면 다른 쪽 값을 none으로.
const TOUR_API_KEY = defineSecret('TOUR_API_KEY');
const SEOUL_API_KEY = defineSecret('SEOUL_API_KEY');

// 카카오 디벨로퍼스 > 내 애플리케이션 > 앱 설정 > 앱 > 일반의 "앱 ID" (숫자, 비밀 아님).
// 처음 배포할 때 firebase가 물어보고 functions/.env.<프로젝트 id>에 저장한다.
// 카카오 REST 키: 웹 카카오 로그인(인가 코드 교환)과 '요즘 뜨는 곳'(블로그·장소 검색)이 쓴다.
const KAKAO_REST_API_KEY = defineSecret('KAKAO_REST_API_KEY');
// 카카오 디벨로퍼스 > 플랫폼 키 > REST API 키 > 클라이언트 시크릿(카카오 로그인) 코드. 웹 카카오 로그인 토큰 교환에 쓴다.
// firebase functions:secrets:set KAKAO_CLIENT_SECRET
const KAKAO_CLIENT_SECRET = defineSecret('KAKAO_CLIENT_SECRET');

const KAKAO_APP_ID = defineString('KAKAO_APP_ID', {
  description: '카카오 디벨로퍼스의 앱 ID (숫자)',
});

initializeApp();

// Firestore 데이터베이스 위치와 같아야 한다. (Firebase 콘솔 > Firestore Database > 위치)
// 서울이면 asia-northeast3, 다른 곳이면 그 위치로 바꾼다.
const REGION = 'asia-northeast3';

exports.groupPush = onDocumentUpdated(
  {document: 'group_sessions/{sessionId}', region: REGION, maxInstances: 5},
  async (event) => {
    const before = event.data && event.data.before.data();
    const after = event.data && event.data.after.data();
    const pushes = pushesFor(before, after);
    if (pushes.length === 0) return;

    const sessionId = event.params.sessionId;
    const db = getFirestore();

    // 참여자 → 그 사람들의 폰(토큰). 한 사람이 폰이 여러 대일 수 있다.
    const members = await db.collection('group_members').where('sessionId', '==', sessionId).get();
    const userIds = [...new Set(members.docs.map((d) => d.get('userId')).filter(Boolean))];
    if (userIds.length === 0) return;

    const tokenDocs = [];
    for (let i = 0; i < userIds.length; i += 30) { // 'in' 조건은 한 번에 30개까지
      const snap = await db.collection('push_tokens').where('userId', 'in', userIds.slice(i, i + 30)).get();
      tokenDocs.push(...snap.docs);
    }

    for (const push of pushes) {
      const targets = tokenDocs.filter((d) => {
        const uid = d.get('userId');
        return !push.except.includes(uid) && (!push.only || push.only.includes(uid));
      });
      if (targets.length === 0) continue;

      const res = await getMessaging().sendEachForMulticast(
        toMessage(push, sessionId, targets.map((d) => d.id)),
      );
      // 앱을 지웠거나 토큰이 바뀐 폰은 목록에서 지운다.
      const dead = targets.filter((_, i) => {
        const r = res.responses[i];
        return !r.success && r.error && deadTokenCodes.includes(r.error.code);
      });
      await Promise.all(dead.map((d) => d.ref.delete()));
      logger.info(`모임 ${sessionId} ${push.kind}: ${res.successCount}건 보냄, ${res.failureCount}건 실패, 토큰 ${dead.length}개 정리`);
    }
  },
);

exports.kakaoLogin = onCall({region: REGION, maxInstances: 10}, async (request) => {
  const accessToken = request.data && request.data.accessToken;
  if (typeof accessToken !== 'string' || accessToken.length === 0) {
    throw new HttpsError('invalid-argument', '카카오 토큰이 없습니다.');
  }
  return finishKakaoLogin(accessToken, request);
});

// 웹 카카오 로그인이 돌아올 수 있는 주소 (카카오 디벨로퍼스 Redirect URI에도 같은 주소를 등록한다)
const KAKAO_WEB_REDIRECTS = [
  /^https:\/\/course-80961\.(web\.app|firebaseapp\.com)\/kakao_callback\.html$/,
  /^http:\/\/localhost(:\d+)?\/kakao_callback\.html$/,
];

/**
 * 웹 카카오 로그인 (아이폰 사파리 등): 카카오 SDK가 웹 로그인을 지원하지 않아서
 * 웹은 카카오 로그인 창에서 인가 코드만 받아 오고, 여기서 카카오 토큰으로 바꾼 뒤 kakaoLogin과 똑같이 처리한다.
 * 토큰 교환에는 REST 키가 필요해서 서버에서 한다.
 */
exports.kakaoLoginWeb = onCall(
  {region: REGION, maxInstances: 10, secrets: [KAKAO_REST_API_KEY, KAKAO_CLIENT_SECRET]},
  async (request) => {
    const code = request.data && request.data.code;
    const redirectUri = request.data && request.data.redirectUri;
    if (typeof code !== 'string' || code.length === 0) {
      throw new HttpsError('invalid-argument', '카카오 인가 코드가 없습니다.');
    }
    if (typeof redirectUri !== 'string' || !KAKAO_WEB_REDIRECTS.some((re) => re.test(redirectUri))) {
      throw new HttpsError('invalid-argument', '허용되지 않은 돌아올 주소입니다.');
    }

    let accessToken;
    try {
      accessToken = await exchangeKakaoCode({
        code,
        redirectUri,
        restApiKey: KAKAO_REST_API_KEY.value(),
        clientSecret: KAKAO_CLIENT_SECRET.value(),
      });
    } catch (e) {
      logger.warn(`카카오 인가 코드 교환 실패: ${e.message}`);
      throw new HttpsError('unauthenticated', '카카오 로그인을 확인하지 못했어요.');
    }
    return finishKakaoLogin(accessToken, request);
  },
);

/** 카카오 토큰을 확인하고 Firebase 커스텀 토큰을 만든다 (앱·웹 공통). */
async function finishKakaoLogin(accessToken, request) {
  let kakao;
  try {
    kakao = await verifyKakaoToken(accessToken, KAKAO_APP_ID.value());
  } catch (e) {
    logger.warn(`카카오 토큰 확인 실패: ${e.message}`);
    throw new HttpsError('unauthenticated', '카카오 로그인을 확인하지 못했어요.');
  }

  // 카카오 회원번호 → Firebase 계정. 서버만 읽고 쓴다 (보안 규칙에 없어서 앱에서는 못 본다).
  const db = getFirestore();
  const ref = db.collection('kakao_accounts').doc(kakao.kakaoId);
  const uid = await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const chosen = chooseUid({
      mappedUid: snap.exists ? snap.get('uid') : null,
      callerUid: request.auth && request.auth.uid,
      callerProvider: request.auth && request.auth.token.firebase &&
        request.auth.token.firebase.sign_in_provider,
      kakaoId: kakao.kakaoId,
    });
    if (!snap.exists) tx.set(ref, {uid: chosen, createdAt: FieldValue.serverTimestamp()});
    return chosen;
  });

  // Firebase 계정의 이름·사진. 이메일은 다른 계정(이메일 가입)과 겹치면 오류라서 넣지 않고 users 문서에만 둔다.
  const auth = getAuth();
  const profile = {};
  if (kakao.nickname) profile.displayName = kakao.nickname;
  if (kakao.profileImage) profile.photoURL = kakao.profileImage;
  try {
    if (Object.keys(profile).length > 0) await auth.updateUser(uid, profile);
  } catch (e) {
    if (e.code !== 'auth/user-not-found') throw e;
    await auth.createUser({uid, ...profile});
  }

  const token = await auth.createCustomToken(uid);
  logger.info(`카카오 로그인: ${uid}`);
  // 2026-12-08 보안 점검: 이메일은 앱에 돌려주지 않는다 (앱이 회원 문서에 저장하지 않는다)
  return {
    token,
    nickname: kakao.nickname,
    profileImage: kakao.profileImage,
  };
}

// ── 홈 '이번 주 근처 행사' ──

/**
 * 모은 행사를 지도 칸(약 10km)마다 nearby_events/{칸}에 저장한다. 앱은 홈 위치 주변 칸만 읽는다.
 * 이번에 행사가 없는 칸은 지운다 (지난번 칸 목록은 nearby_events/_meta에 둔다).
 */
async function saveEventCells(db, {today, weekEnd, events, errors, counts}) {
  const col = db.collection('nearby_events');
  const metaRef = col.doc('_meta');
  const cells = groupByCell(events);
  const before = (await metaRef.get()).get('cells') || [];

  const writer = db.bulkWriter();
  for (const [id, items] of cells) {
    writer.set(col.doc(id), {cell: id, today, weekEnd, updatedAt: FieldValue.serverTimestamp(), items});
  }
  for (const id of before) {
    if (!cells.has(id)) writer.delete(col.doc(id));
  }
  writer.set(metaRef, {
    cells: [...cells.keys()],
    today,
    weekEnd,
    total: events.length,
    counts,
    errors,
    updatedAt: FieldValue.serverTimestamp(),
  });
  await writer.close();
  return cells.size;
}

exports.nearbyEventsDaily = onSchedule(
  {
    schedule: 'every day 05:00',
    timeZone: 'Asia/Seoul',
    region: REGION,
    secrets: [TOUR_API_KEY, SEOUL_API_KEY],
    timeoutSeconds: 300,
    memory: '512MiB',
  },
  async () => {
    const result = await collectEvents({tourKey: TOUR_API_KEY.value(), seoulKey: SEOUL_API_KEY.value()});
    // 둘 다 실패해서 하나도 없으면 어제 것을 지우지 않고 실패로 남긴다 (Cloud Scheduler 기록에 보인다).
    if (result.events.length === 0 && result.errors.length > 0) {
      throw new Error(result.errors.join(' / '));
    }
    const cellCount = await saveEventCells(getFirestore(), result);
    logger.info(
      `이번 주 행사 ${result.events.length}건 (${result.today}~${result.weekEnd}), 칸 ${cellCount}개, ` +
        `받은 것 TourAPI ${result.counts.tour} · 서울 ${result.counts.seoul}` +
        (result.errors.length ? `, 실패: ${result.errors.join(' / ')}` : ''),
    );
  },
);

// ── 홈 '요즘 뜨는 곳' (functions/hotplaces.js) ──

// 카카오 REST 키(블로그·장소 검색)와 구글 Places 키. Secret Manager에 둔다 (저장소에 넣지 않는다).
// firebase functions:secrets:set KAKAO_REST_API_KEY / GOOGLE_PLACES_API_KEY.
// 구글 키를 none으로 두면 구글 확인 없이 모두 사람 확인(pending)으로 간다.
// (KAKAO_REST_API_KEY는 웹 카카오 로그인도 써서 위쪽에서 만든다)
const GOOGLE_PLACES_API_KEY = defineSecret('GOOGLE_PLACES_API_KEY');
const HOT_AREAS = require('./hot_areas.json').areas;
const HOT_TMAP = require('./hot_places_tmap.json');

// 하루에 동네 2곳까지, 300초가 지나면 새 동네를 시작하지 않는다.
// (동네 하나에 구글 확인 10번: 하루 20번이면 한 달 600번으로 구글 무료 한도 안쪽)
const HOT_MAX_AREAS = 2;
const HOT_START_UNTIL_MS = 300 * 1000;
// 함수 제한(540초) 전에 멈추고 _meta를 남길 시간을 둔다
const HOT_STOP_AT_MS = 500 * 1000;

/**
 * 오래전에 센 동네부터(한 번도 안 센 동네가 먼저) 하나씩 세서 hot_places/{동네 코드}에 저장한다.
 * hot_places/_meta = {areas: [{code, name, short, gu, center, updatedAt, triedAt}], lastRun, errors}
 * 동네 하나가 끝날 때마다 _meta를 남겨서, 중간에 끊겨도 다음 날 이어서 한다.
 */
exports.hotPlacesDaily = onSchedule(
  {
    schedule: 'every day 04:00',
    timeZone: 'Asia/Seoul',
    region: REGION,
    secrets: [KAKAO_REST_API_KEY, GOOGLE_PLACES_API_KEY],
    timeoutSeconds: 540,
    memory: '512MiB',
  },
  async () => {
    const started = Date.now();
    const db = getFirestore();
    const col = db.collection('hot_places');
    const metaRef = col.doc('_meta');
    const metaSnap = await metaRef.get();
    let metaAreas = (metaSnap.exists && metaSnap.get('areas')) || [];
    const errors = [];
    let done = 0;

    for (const area of hot.areaOrder(HOT_AREAS, metaAreas)) {
      if (done >= HOT_MAX_AREAS || Date.now() - started > HOT_START_UNTIL_MS) break;
      const triedAt = new Date();
      let updatedAt = null;
      let fatal = false;
      try {
        // 지난번 문서(팀원이 정한 approved·rejected)와 이 동네 신고를 읽는다.
        // 신고는 동네로만 찾고 30일은 hotplaces.js가 거른다 (날짜 조건까지 걸면 복합 색인이 따로 필요하다).
        const prevSnap = await col.doc(area.code).get();
        const reportSnap = await db.collection('hot_place_reports').where('areaCode', '==', area.code).get();
        const warnings = [];
        const usage = {};
        const doc = await hot.collectArea(area, {
          kakaoKey: KAKAO_REST_API_KEY.value(),
          googleKey: GOOGLE_PLACES_API_KEY.value(),
          tmap: HOT_TMAP,
          previous: prevSnap.exists ? prevSnap.data() : null,
          reports: reportSnap.docs.map((d) => d.data()),
          now: triedAt,
          warnings,
          usage,
          deadline: started + HOT_STOP_AT_MS,
        });
        await col.doc(area.code).set({...doc, updatedAt: FieldValue.serverTimestamp()});
        updatedAt = triedAt;
        done++;
        errors.push(...warnings.map((w) => `${area.short}: ${w}`));
        logger.info(
          `요즘 뜨는 곳 ${area.short}: 가게 ${doc.scanned}곳, 후보 ${doc.candidates}, 뜨는 곳 ${doc.rising.length}` +
            ` (자동 통과 ${doc.rising.filter((p) => p.review === 'auto').length}), 많이 찾는 곳 ${doc.popular.length},` +
            ` 요청 카카오 ${usage.kakao || 0}·구글 ${usage.google || 0}, ${Math.round((Date.now() - started) / 1000)}초`,
        );
      } catch (e) {
        fatal = Boolean(e.fatal);
        errors.push(`${area.short}: ${e.message}`);
        logger.error(`요즘 뜨는 곳 ${area.short} 실패: ${e.message}`);
      }
      metaAreas = hot.metaAreasAfter(HOT_AREAS, metaAreas, area.code, {updatedAt, triedAt});
      await metaRef.set({areas: metaAreas, lastRun: FieldValue.serverTimestamp(), errors});
      if (fatal) break; // 카카오 키가 거절됐거나 시간이 모자라면 다른 동네도 안 된다
    }
    // 하나도 못 했으면 실패로 남긴다 (Cloud Scheduler 기록에 보인다). 어제 문서는 그대로 둔다.
    if (done === 0 && errors.length > 0) throw new Error(errors.join(' / '));
  },
);

/**
 * '정보가 달라요' 신고(hot_place_reports/{id} = {areaCode, kakaoId, uid, createdAt})가 들어오면
 * 그 가게의 30일 안 신고(한 사람은 한 건)를 세서 2건 이상이면 hot_places/{areaCode}에서 그 가게를 pending으로 돌린다.
 * 팀원이 거절(rejected)한 곳은 그대로 둔다.
 */
exports.hotPlaceReported = onDocumentCreated(
  {document: 'hot_place_reports/{id}', region: REGION, maxInstances: 5},
  async (event) => {
    const report = event.data && event.data.data();
    if (!report) return;
    const areaCode = String(report.areaCode || '').trim();
    const kakaoId = String(report.kakaoId || '').trim();
    // 아는 동네만 (아무 문서나 고치지 않게)
    if (!kakaoId || !HOT_AREAS.some((a) => a.code === areaCode)) return;

    const db = getFirestore();
    const snap = await db
      .collection('hot_place_reports')
      .where('areaCode', '==', report.areaCode)
      .where('kakaoId', '==', report.kakaoId)
      .get();
    const count = hot.reportCounts(snap.docs.map((d) => d.data()), {areaCode}).get(kakaoId) || 0;
    if (count < hot.RULES.reportHold) return;

    const ref = db.collection('hot_places').doc(areaCode);
    const changed = await db.runTransaction(async (tx) => {
      const doc = await tx.get(ref);
      if (!doc.exists) return false;
      const rising = hot.holdReported(doc.get('rising'), kakaoId);
      if (!rising) return false;
      tx.update(ref, {rising});
      return true;
    });
    logger.info(`신고 ${areaCode}/${kakaoId}: 30일 안 ${count}명${changed ? ' → 사람 확인으로 돌림' : ''}`);
  },
);

// ── 마감·약속 알림 (functions/reminders.js, docs/specs/push.md 5절) ──
// 10분마다: 응답·투표·의견 마감 1시간 전(안 한 사람), 마감이 지났는데 그대로인 모임(앱을 열어 달라고),
// 저녁 8시부터 내일 일정(시각·만나는 곳·날씨). 같은 알림은 push_reminders에 표시해 한 번만 보낸다.
const {runReminders} = require('./reminders');

exports.pushReminders = onSchedule(
  {
    schedule: 'every 10 minutes',
    timeZone: 'Asia/Seoul',
    region: REGION,
    timeoutSeconds: 120,
    memory: '256MiB',
    maxInstances: 1,
  },
  async () => {
    const stats = await runReminders({
      db: getFirestore(),
      messaging: getMessaging(),
      log: (line) => logger.info(line),
    });
    if (stats.planned > 0) {
      logger.info(`마감·약속 알림: ${stats.planned}개 중 ${stats.skipped}개는 이미 보냄, ${stats.sent}건 보냄, ${stats.failed}건 실패`);
    }
  },
);

// 버스·지하철 실시간 도착 (docs/specs/transport_modes.md 10절): 앱 '타는 법' 창이 타는 곳마다 묻는다.
// 서울 API가 http만이라 앱이 바로 부르지 않는다. 받은 값은 저장하지 않는다.
// firebase functions:secrets:set SEOUL_SUBWAY_KEY (열린데이터광장 '실시간 지하철' 인증키)
// firebase functions:secrets:set BUS_API_KEY (공공데이터포털 일반 인증키, 버스도착정보·정류소정보 활용신청한 계정)
const SEOUL_SUBWAY_KEY = defineSecret('SEOUL_SUBWAY_KEY');
const BUS_API_KEY = defineSecret('BUS_API_KEY');
// firebase functions:secrets:set TAGO_API_KEY (서울 밖 버스: TAGO 버스정류소정보·버스도착정보를 활용신청한 계정의 인증키, 2026-12-09)
const TAGO_API_KEY = defineSecret('TAGO_API_KEY');
const transit = createTransit();

exports.transitArrivals = onCall(
  {region: REGION, maxInstances: 5, timeoutSeconds: 20, memory: '256MiB', secrets: [SEOUL_SUBWAY_KEY, BUS_API_KEY, TAGO_API_KEY]},
  async (request) => {
    const rides = request.data && request.data.rides;
    if (!Array.isArray(rides) || rides.length === 0) {
      throw new HttpsError('invalid-argument', '타는 곳이 없습니다.');
    }
    const results = await transit.arrivals(rides, {
      subwayKey: SEOUL_SUBWAY_KEY.value(),
      busKey: BUS_API_KEY.value(),
      tagoKey: cleanKey(TAGO_API_KEY.value()),
    });
    return {results, at: Date.now()};
  },
);

// 카카오맵 영업시간·사진 (functions/kakao_hours.js, 2026-12-10): Google에 영업시간이 없는 가게를 코스에 넣을 때.
// 카카오맵 장소 화면의 답은 브라우저에서 CORS로 막혀서 앱이 여기를 거친다. 저장하지 않는다.
const kakaoHours = require('./kakao_hours').createKakaoHours();

// 아무나 끝없이 부르지 못하게 1분에 부를 수 있는 수를 둔다 (2026-12-10 점검). 로그인 안 한 사람도 탐색·동네 맛집에서 쓰므로
// 막지는 않고, 로그인한 사람(uid)은 넉넉히, 아니면 접속 주소(IP)마다 적게
const kakaoHoursLimit = require('./kakao_hours').createRateLimit({perMinuteUser: 240, perMinuteAnon: 60});

exports.kakaoPlaceHours = onCall(
  {region: REGION, maxInstances: 5, timeoutSeconds: 20, memory: '256MiB'},
  async (request) => {
    const uid = request.auth && request.auth.uid;
    const raw = request.rawRequest;
    const forwarded = raw && raw.headers && String(raw.headers['x-forwarded-for'] || '').split(',')[0].trim();
    const ip = forwarded || (raw && raw.ip) || 'unknown';
    if (!kakaoHoursLimit.allow(uid ? `u:${uid}` : `ip:${ip}`, Boolean(uid))) {
      throw new HttpsError('resource-exhausted', '잠시 뒤 다시 해 주세요.');
    }
    return kakaoHours.places(request.data);
  },
);

// 대중교통 길찾기 (functions/route.js, 2026-12-08): 카카오 대중교통 길찾기는 브라우저에서 CORS로 막혀서
// 웹 앱만 여기를 거친다. 휴대폰 앱은 카카오에 바로 묻는다.
const routeFinder = createRoute();

exports.transitRoute = onCall(
  {region: REGION, maxInstances: 5, timeoutSeconds: 20, memory: '256MiB', secrets: [KAKAO_REST_API_KEY]},
  async (request) => routeFinder.route(request.data, {restKey: KAKAO_REST_API_KEY.value()}),
);

// ── 개인정보 정리 (functions/privacy.js, 2026-12-08 보안 점검) ──

/** 모임 [sessionId]의 계산 재료와 모임 문서에서 [uids]의 몫을 뺀다 */
async function scrubPeopleFromSession(db, sessionId, uids) {
  const sessionRef = db.collection('group_sessions').doc(sessionId);
  const consensusRef = sessionRef.collection('private').doc('consensus');
  await db.runTransaction(async (tx) => {
    const [session, consensus] = await Promise.all([tx.get(sessionRef), tx.get(consensusRef)]);
    if (session.exists) {
      const update = privacy.sessionScrub(session.data(), uids);
      if (Object.keys(update).length > 0) tx.update(sessionRef, update);
    }
    if (consensus.exists) {
      const tastes = consensus.get('tastes') || {};
      const gone = uids.filter((uid) => uid in tastes);
      if (gone.length > 0) {
        const args = [];
        for (const uid of gone) args.push(new FieldPath('tastes', uid), FieldValue.delete());
        tx.update(consensusRef, ...args);
      }
    }
  });
}

/** 쿼리 결과를 400개씩 지운다 */
async function deleteAll(db, query) {
  let removed = 0;
  for (;;) {
    const snap = await query.limit(400).get();
    if (snap.empty) return removed;
    const batch = db.batch();
    for (const doc of snap.docs) batch.delete(doc.ref);
    await batch.commit();
    removed += snap.size;
    if (snap.size < 400) return removed;
  }
}

/**
 * 모임 코스의 읽는 사람 명단(memberIds)을 확정할 때 참여자로 채운다 (2026-12-09). 채운 사람 수.
 * 참여 기록이 지워져도(나가기·모임 삭제) 일정이 남은 사람이 코스를 계속 보게 한다 (firestore.rules canReadCourse)
 */
async function fillCourseMembers(db, courseId) {
  if (!courseId) return 0;
  const ref = db.collection('courses').doc(String(courseId));
  const snap = await ref.get();
  if (!snap.exists) return 0;
  const add = privacy.courseMemberIdsToAdd(snap.data());
  if (add.length === 0) return 0;
  await ref.update({memberIds: FieldValue.arrayUnion(...add)});
  return add.length;
}

/** 모임의 초대 코드 문서를 지운다 (그 모임 것일 때만) */
async function deleteInviteCode(db, sessionId, inviteCode) {
  if (!inviteCode) return;
  const invite = db.collection('invite_codes').doc(String(inviteCode));
  const snap = await invite.get();
  if (snap.exists && snap.get('sessionId') === sessionId) await invite.delete();
}

// 모임에서 나가거나 탈퇴해서 참여 기록이 지워지면 그 사람의 취향을 계산 재료와 후보에서 뺀다
exports.forgetGroupMember = onDocumentDeleted(
  {document: 'group_members/{memberId}', region: REGION, maxInstances: 5},
  async (event) => {
    const member = event.data && event.data.data();
    if (!member || !member.sessionId || !member.userId) return;
    const db = getFirestore();
    // 나간 사람의 설문 응답도 (앱이 지우지만, 끊겨서 남았을 때)
    await db.collection('group_preferences').doc(`${member.sessionId}_${member.userId}`).delete();
    await scrubPeopleFromSession(db, member.sessionId, [member.userId]);
    // 확정된 모임에서 나갔으면 코스의 읽는 사람 명단을 채운다: 남은 내 일정의 코스는 계속 보인다 (2026-12-09)
    const session = await db.collection('group_sessions').doc(member.sessionId).get();
    if (session.exists) await fillCourseMembers(db, session.get('courseId'));
    logger.info(`모임 ${member.sessionId}: 나간 사람 정보 정리`);
  },
);

// 모임이 지워지면 계산 재료·초대 코드·참여 기록·설문 응답을 함께 지운다
exports.forgetGroupSession = onDocumentDeleted(
  {document: 'group_sessions/{sessionId}', region: REGION, maxInstances: 5},
  async (event) => {
    const sessionId = event.params.sessionId;
    const session = (event.data && event.data.data()) || {};
    const db = getFirestore();
    // 확정된 모임이면 참여 기록을 지우기 전에 코스의 읽는 사람 명단을 채운다.
    // 삭제 안내("확정된 코스는 모두의 일정에 그대로 남아요")대로 모두의 일정에 코스가 남는다 (2026-12-09)
    await fillCourseMembers(db, session.courseId);
    await deleteAll(db, db.collection('group_sessions').doc(sessionId).collection('private'));
    await deleteInviteCode(db, sessionId, session.inviteCode);
    const prefs = await deleteAll(db, db.collection('group_preferences').where('sessionId', '==', sessionId));
    const members = await deleteAll(db, db.collection('group_members').where('sessionId', '==', sessionId));
    logger.info(`모임 ${sessionId} 삭제: 응답 ${prefs}개·참여 기록 ${members}개 정리`);
  },
);

// 탈퇴(로그인 계정 삭제)하면 앱이 지우지 못하는 것까지 지운다: 카카오 연결 기록, 남은 참여 기록·응답·푸시 주소·회원 문서
exports.forgetAccount = functionsV1
  .region(REGION)
  .auth.user()
  .onDelete(async (user) => {
    const uid = user.uid;
    const db = getFirestore();
    const kakao = await deleteAll(db, db.collection('kakao_accounts').where('uid', '==', uid));
    // 참여 기록을 지우면 forgetGroupMember가 그 모임의 계산 재료·후보에서도 뺀다
    const members = await deleteAll(db, db.collection('group_members').where('userId', '==', uid));
    const prefs = await deleteAll(db, db.collection('group_preferences').where('userId', '==', uid));
    const tokens = await deleteAll(db, db.collection('push_tokens').where('userId', '==', uid));
    await db.collection('users').doc(uid).delete();
    logger.info(`탈퇴 ${uid}: 카카오 ${kakao}·참여 ${members}·응답 ${prefs}·푸시 ${tokens} 정리`);
  });

// 빈 일정 고치기 (2026-12-09). 앱은 코스를 다 읽지 못한 일정을 빈 카드로 보여 주지 않고, 이 함수를 한 번 부른다.
// 부른 사람의 일정만 본다. 확정 때 참여자였던 모임 코스면 읽는 사람 명단(memberIds)을 채워 되살리고, 다시 볼 수 없는
// 일정(코스가 없음·볼 수 있는 사람이 아님·장소가 하나도 없음)은 지운다 (privacy.scheduleRepairPlan).
// data.empty: 앱이 장소가 없어 보인다고 한 일정 id. 서버가 다시 세고, 막 만든 코스(10분 안)는 건드리지 않는다.
exports.repairSchedules = onCall(
  {region: REGION, maxInstances: 5, timeoutSeconds: 30, memory: '256MiB'},
  async (request) => {
    const uid = request.auth && request.auth.uid;
    if (!uid) throw new HttpsError('unauthenticated', '로그인이 필요합니다.');
    const db = getFirestore();
    const snap = await db.collection('schedules').where('userId', '==', uid).get();
    const schedules = snap.docs.map((d) => ({id: d.id, courseId: String(d.get('courseId') || '')}));

    const courseIds = [...new Set(schedules.map((s) => s.courseId).filter(Boolean))];
    const courses = new Map();
    for (let i = 0; i < courseIds.length; i += 100) {
      const refs = courseIds.slice(i, i + 100).map((id) => db.collection('courses').doc(id));
      for (const c of await db.getAll(...refs)) {
        if (c.exists) courses.set(c.id, c.data());
      }
    }

    // 지금 참여 중인 모임 (참여 기록이 있으면 명단 없이도 코스를 읽는다)
    const sessionIds = [...new Set([...courses.values()]
      .map((c) => c.groupSessionId)
      .filter((sid) => typeof sid === 'string' && sid !== ''))];
    const memberOf = new Set();
    for (let i = 0; i < sessionIds.length; i += 100) {
      const chunk = sessionIds.slice(i, i + 100);
      const snaps = await db.getAll(...chunk.map((sid) => db.collection('group_members').doc(`${sid}_${uid}`)));
      snaps.forEach((m, j) => {
        if (m.exists) memberOf.add(chunk[j]);
      });
    }

    // 장소가 없어 보인 일정 (앱이 알려 준 것만, 30개까지): 서버가 다시 센다
    const askedEmpty = new Set((Array.isArray(request.data && request.data.empty) ? request.data.empty : [])
      .map(String).slice(0, 30));
    const emptyCourseIds = new Set();
    for (const s of schedules) {
      const course = courses.get(s.courseId);
      if (!askedEmpty.has(s.id) || !course || emptyCourseIds.has(s.courseId)) continue;
      if (!privacy.emptyCourseOldEnough(course.createdAt)) continue;
      const places = await db.collection('course_places').where('courseId', '==', s.courseId).limit(1).get();
      if (places.empty) emptyCourseIds.add(s.courseId);
    }

    const plan = privacy.scheduleRepairPlan(uid, schedules, courses, memberOf, emptyCourseIds);
    for (const target of plan.restore) {
      await db.collection('courses').doc(target.courseId).update({memberIds: FieldValue.arrayUnion(...target.add)});
    }
    const refs = [
      ...plan.remove.map((id) => db.collection('schedules').doc(id)),
      ...plan.removeCourses.map((id) => db.collection('courses').doc(id)),
    ];
    for (let i = 0; i < refs.length; i += 400) {
      const batch = db.batch();
      for (const ref of refs.slice(i, i + 400)) batch.delete(ref);
      await batch.commit();
    }
    if (plan.restore.length > 0 || plan.remove.length > 0) {
      logger.info(`일정 고치기: 코스 되살림 ${plan.restore.length} · 일정 지움 ${plan.remove.length} · 빈 코스 지움 ${plan.removeCourses.length}`);
    }
    return {restored: plan.restore.length, removed: plan.remove.length};
  },
);

// 매일 새벽: 약속 날짜가 30일 지난 모임의 설문 응답·계산 재료·초대 코드를 지우고 후보의 사람별 몫을 뺀다.
// 확정 코스·일정은 참여자들이 계속 보므로 모임 문서와 참여 기록은 남긴다.
exports.privacyRetentionDaily = onSchedule(
  {
    schedule: 'every day 04:30',
    timeZone: 'Asia/Seoul',
    region: REGION,
    timeoutSeconds: 300,
    memory: '256MiB',
    maxInstances: 1,
  },
  async () => {
    const db = getFirestore();
    const cutoff = Timestamp.fromDate(privacy.retentionCutoff());
    const snap = await db.collection('group_sessions').where('date', '<', cutoff).get();
    let purged = 0;
    for (const doc of snap.docs) {
      const session = doc.data();
      if (session.privacyPurgedAt) continue;
      const sessionId = doc.id;
      await deleteAll(db, doc.ref.collection('private'));
      await deleteAll(db, db.collection('group_preferences').where('sessionId', '==', sessionId));
      await deleteInviteCode(db, sessionId, session.inviteCode);
      const members = await db.collection('group_members').where('sessionId', '==', sessionId).get();
      const uids = members.docs.map((m) => m.get('userId')).filter(Boolean);
      const update = privacy.sessionScrub(session, uids);
      update.editProposals = FieldValue.delete();
      update.privacyPurgedAt = FieldValue.serverTimestamp();
      await doc.ref.update(update);
      purged++;
      if (purged >= 200) break; // 한 번에 너무 많이 하지 않는다 (다음 날 이어서)
    }
    logger.info(`보관 기간 정리: 약속 30일 지난 모임 ${purged}개`);
  },
);
