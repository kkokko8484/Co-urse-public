// 마감·약속 알림 (docs/specs/push.md 5절): cd functions && npm test
const test = require('node:test');
const assert = require('node:assert/strict');
const r = require('./reminders');

const MIN = 60 * 1000;
/** 한국 시각 → 실제 시각 */
const at = (y, m, d, h = 0, min = 0) => new Date(Date.UTC(y, m - 1, d, h, min) - 9 * 3600 * 1000);

const now = at(2026, 12, 7, 18, 40);
const later = (minutes) => new Date(now.getTime() + minutes * MIN);

const session = (over = {}) => ({
  id: 's1',
  title: '토요일 모임',
  status: 'collecting',
  deadline: null,
  voteDeadline: null,
  voteDeadlineEnabled: true,
  round: 0,
  opinionFlow: false,
  mergingAt: null,
  scheduleSetAt: later(-180),
  createdAt: later(-180),
  generatingAt: null,
  ...over,
});

const member = (userId, over = {}) => ({userId, isCompleted: false, votes: [], voteRound: -1, opinionRound: null, ...over});
const plan = (s, members) => r.planDeadlineReminders([s], new Map([[s.id, members]]), now);

test('응답 마감 1시간 안: 아직 응답하지 않은 사람에게만', () => {
  const s = session({deadline: later(50)});
  const pushes = plan(s, [member('a', {isCompleted: true}), member('b'), member('c')]);
  assert.equal(pushes.length, 1);
  assert.equal(pushes[0].kind, 'surveySoon');
  assert.deepEqual(pushes[0].to, ['b', 'c']);
  assert.equal(pushes[0].body, '토요일 모임 · 19:30에 마감돼요. 취향을 알려 주면 코스에 반영해요');
  assert.equal(pushes[0].key, `s1_surveySoon_0_${later(50).getTime()}`);
});

test('곧 마감이 아니거나, 10분도 안 남았거나, 모임을 막 만들었거나, 모두 응답했으면 보내지 않는다', () => {
  const members = [member('a'), member('b')];
  assert.deepEqual(plan(session({deadline: later(70)}), members), []);
  assert.deepEqual(plan(session({deadline: later(8)}), members), []);
  assert.deepEqual(plan(session({deadline: later(50), scheduleSetAt: later(-20), createdAt: later(-20)}), members), []);
  assert.deepEqual(plan(session({deadline: later(50)}), [member('a', {isCompleted: true})]), []);
  assert.deepEqual(plan(session({deadline: later(50), status: 'voting'}), members), []);
});

test('응답 마감이 지났는데 그대로: 2명 이상 응답했으면 모두에게 앱을 열어 달라고', () => {
  const s = session({deadline: later(-5)});
  const pushes = plan(s, [member('a', {isCompleted: true}), member('b', {isCompleted: true}), member('c')]);
  assert.equal(pushes.length, 1);
  assert.equal(pushes[0].kind, 'surveyClosed');
  assert.deepEqual(pushes[0].to, ['a', 'b', 'c']);
  assert.match(pushes[0].body, /응답한 2명의 취향으로 코스를 만들어요/);
});

test('응답 마감이 지났는데 1명 이하: 응답하지 않은 사람에게 응답해 달라고', () => {
  const one = plan(session({deadline: later(-5)}), [member('a', {isCompleted: true}), member('b')]);
  assert.deepEqual(one[0].to, ['b']);
  assert.match(one[0].body, /아직 1명만 응답했어요/);
  const none = plan(session({deadline: later(-5)}), [member('a'), member('b')]);
  assert.deepEqual(none[0].to, ['a', 'b']);
  assert.match(none[0].body, /아직 아무도 응답하지 않았어요/);
});

test('마감 직후 2분 안이나 40분이 넘게 지났으면 보내지 않는다', () => {
  const members = [member('a', {isCompleted: true}), member('b', {isCompleted: true})];
  assert.deepEqual(plan(session({deadline: later(-1)}), members), []);
  assert.deepEqual(plan(session({deadline: later(-45)}), members), []);
});

test('투표 마감 1시간 안: 투표 대상 중 이번 라운드에 투표하지 않은 사람', () => {
  const s = session({status: 'voting', round: 2, voteDeadline: later(40), generatingAt: later(-90)});
  const pushes = plan(s, [
    member('a', {isCompleted: true, votes: ['A'], voteRound: 2}),
    member('b', {isCompleted: true, votes: ['A'], voteRound: 1}), // 지난 라운드 표
    member('c', {isCompleted: true}),
    member('d'), // 설문을 안 낸 사람은 투표 대상이 아니다
  ]);
  assert.equal(pushes[0].kind, 'voteSoon');
  assert.deepEqual(pushes[0].to, ['b', 'c']);
  assert.equal(pushes[0].key, `s1_voteSoon_2_${later(40).getTime()}`);
});

test('의견 마감 1시간 안: 의견을 안 낸 사람, 후보가 막 나왔거나 합치는 중이면 보내지 않는다', () => {
  const s = session({status: 'voting', opinionFlow: true, round: 1, voteDeadline: later(45), generatingAt: later(-60)});
  const members = [member('a', {isCompleted: true, opinionRound: 1}), member('b', {isCompleted: true, opinionRound: 0}), member('c', {isCompleted: true})];
  const pushes = plan(s, members);
  assert.equal(pushes[0].kind, 'opinionSoon');
  assert.deepEqual(pushes[0].to, ['b', 'c']);
  assert.match(pushes[0].body, /19:25에 마감돼요. 바꾸고 싶은 곳이 있으면/);
  assert.deepEqual(plan({...s, generatingAt: later(-10)}, members), []);
  assert.deepEqual(plan({...s, mergingAt: later(-1)}, members), []);
  assert.deepEqual(plan({...s, voteDeadlineEnabled: false}, members), []);
});

test('투표·의견 마감이 지났는데 그대로: 모두에게', () => {
  const members = [member('a', {isCompleted: true}), member('b')];
  const vote = plan(session({status: 'voting', round: 1, voteDeadline: later(-10)}), members);
  assert.equal(vote[0].kind, 'voteClosed');
  assert.deepEqual(vote[0].to, ['a', 'b']);
  const opinion = plan(session({status: 'voting', opinionFlow: true, round: 1, voteDeadline: later(-10)}), members);
  assert.equal(opinion[0].kind, 'opinionClosed');
  assert.equal(opinion[0].body, '토요일 모임 · 앱을 열면 모은 의견으로 코스를 정해요');
  assert.deepEqual(plan(session({status: 'confirmed', voteDeadline: later(-10)}), members), []);
});

test('마감을 바꾸면 key가 달라져 다시 알린다', () => {
  const members = [member('a')];
  const a = plan(session({deadline: later(50)}), members)[0].key;
  const b = plan(session({deadline: later(55)}), members)[0].key;
  assert.notEqual(a, b);
});

// ── 내일 일정 ──

const evening = at(2026, 12, 7, 20, 10);
const schedule = (over = {}) => ({
  id: 'sch1',
  userId: 'u1',
  courseId: 'c1',
  date: at(2026, 12, 8),
  startTime: '14:00',
  endTime: '17:00',
  createdAt: at(2026, 12, 5, 10),
  ...over,
});
const course = (over = {}) => ({title: '종로 골목 산책', meetingName: '경복궁역', lat: 37.5796, lng: 126.977, group: true, durationHours: 3, ...over});
const courses = new Map([['c1', course()], ['c2', course({group: false, meetingName: ''})]]);

test('내일 일정은 저녁 8시부터, 내일 날짜만', () => {
  assert.deepEqual(r.planTomorrowReminders([schedule()], courses, at(2026, 12, 7, 19, 50)), []);
  const plans = r.planTomorrowReminders(
    [schedule(), schedule({id: 'today', date: at(2026, 12, 7)}), schedule({id: 'after', date: at(2026, 12, 9)})],
    courses,
    evening,
  );
  assert.deepEqual(plans.map((p) => p.scheduleId), ['sch1']);
  const p = plans[0];
  assert.equal(p.title, '내일 14:00 일정이 있어요');
  assert.equal(p.lead, '경복궁역에서 만나요');
  assert.equal(p.userId, 'u1');
  // 날씨를 받을 약속 시간 (한국 시각)
  assert.equal(p.start.toISOString(), '2026-12-08T14:00:00.000Z');
  assert.equal(p.end.toISOString(), '2026-12-08T17:00:00.000Z');
});

test('방금 저장한 일정, 코스가 없는 일정, 시각이 이상한 일정은 건너뛴다', () => {
  const plans = r.planTomorrowReminders(
    [
      schedule({id: 'fresh', createdAt: at(2026, 12, 7, 19, 40)}),
      schedule({id: 'gone', courseId: 'none'}),
      schedule({id: 'bad', startTime: '25:00'}),
    ],
    courses,
    evening,
  );
  assert.deepEqual(plans, []);
});

test('자정을 넘기는 일정, 끝 시각이 없으면 코스 시간만큼, 혼자 코스는 "시작해요"', () => {
  const [late] = r.planTomorrowReminders([schedule({startTime: '22:00', endTime: '01:00'})], courses, evening);
  assert.equal(late.end.toISOString(), '2026-12-09T01:00:00.000Z');
  const [open] = r.planTomorrowReminders([schedule({endTime: ''})], courses, evening);
  assert.equal(open.end.toISOString(), '2026-12-08T17:00:00.000Z');
  const [solo] = r.planTomorrowReminders([schedule({courseId: 'c2'})], courses, evening);
  assert.equal(solo.lead, '');
  assert.equal(r.tomorrowBody(solo, null), '종로 골목 산책');
  const soloWithPlace = r.planTomorrowReminders([schedule()], new Map([['c1', course({group: false})]]), evening)[0];
  assert.equal(soloWithPlace.lead, '경복궁역에서 시작해요');
});

test('내일 일정 본문: 날씨가 있으면 날씨, 없으면 코스 이름', () => {
  const [p] = r.planTomorrowReminders([schedule()], courses, evening);
  const rain = {concern: 'rain', skyLabel: '비 70%', tempLabel: '3~6°', airLabel: '미세먼지 보통', airBad: false, tip: '우산을 챙기세요'};
  assert.equal(r.tomorrowBody(p, rain), '경복궁역에서 만나요 · 비 70%, 3~6° · 우산을 챙기세요');
  assert.equal(r.tomorrowBody(p, null), '경복궁역에서 만나요 · 종로 골목 산책');
  assert.equal(r.tomorrowBody({lead: '', courseTitle: ''}, null), '일정 탭에서 코스를 확인해 보세요');
});

test('일정 알림 메시지: 누르면 일정을 열도록 scheduleId, 채널 schedule', () => {
  const m = r.toScheduleMessage({kind: 'tomorrow', title: 't', body: 'b', scheduleId: 'sch1', courseId: 'c1'}, ['tok']);
  assert.deepEqual(m.data, {kind: 'tomorrow', scheduleId: 'sch1', courseId: 'c1'});
  assert.equal(m.android.notification.channelId, 'schedule');
  assert.equal(m.android.notification.tag, 'schedule_sch1');
});

test('Firestore 값 바꾸기: Timestamp, 빠진 값', () => {
  const ts = (d) => ({toDate: () => d});
  const s = r.sessionOf('x', {status: 'voting', deadline: ts(later(10)), voteDeadlineEnabled: false, round: 3, opinionFlow: true});
  assert.equal(s.deadline.getTime(), later(10).getTime());
  assert.equal(s.voteDeadlineEnabled, false);
  assert.equal(s.title, '모임');
  const m = r.memberOf({userId: 'a', isCompleted: true, opinion: {kind: 'like', round: 2}});
  assert.equal(m.opinionRound, 2);
  assert.equal(r.memberOf({userId: 'a', opinion: {kind: 'weird', round: 2}}).opinionRound, null);
  assert.equal(r.memberOf({userId: 'a', opinion: {kind: 'change'}}).opinionRound, 0);
  // 요청만 낸 사람도 그 코스에 응답했다 (2026-12-07)
  assert.equal(r.memberOf({userId: 'a', requests: [{round: 3, slot: '카페'}]}).opinionRound, 3);
  assert.equal(r.memberOf({userId: 'a', requests: []}).opinionRound, null);
  const c = r.courseOf({headerTitle: 'T', meetingLocation: {displayName: ' 홍대입구역 ', x: 126.92, y: 37.55}, mode: 'solo'});
  assert.deepEqual([c.meetingName, c.lat, c.lng, c.group], ['홍대입구역', 37.55, 126.92, false]);
  assert.equal(r.courseOf({groupSessionId: 'g'}).group, true);
  assert.equal(r.minutesOf('09:05'), 545);
  assert.equal(r.minutesOf('9:5'), null);
});

// ── 한 번 돌기 (가짜 Firestore·FCM) ──

function fakeDb(data) {
  const store = new Map(Object.entries(data).map(([name, docs]) => [name, new Map(Object.entries(docs))]));
  const col = (name) => {
    if (!store.has(name)) store.set(name, new Map());
    return store.get(name);
  };
  const snapOf = (name, id, value) => ({
    id,
    exists: value !== undefined,
    data: () => value,
    get: (k) => value && value[k],
    ref: {delete: async () => col(name).delete(id)},
  });
  const cmp = (a, b) => (a instanceof Date ? a.getTime() : a) - (b instanceof Date ? b.getTime() : b);
  const query = (name, filters) => ({
    where: (field, op, value) => query(name, [...filters, {field, op, value}]),
    get: async () => ({
      docs: [...col(name).entries()]
        .filter(([, v]) => filters.every(({field, op, value}) => {
          const x = v[field];
          if (op === 'in') return value.includes(x);
          if (x == null) return false;
          if (op === '==') return x === value;
          const c = cmp(x, value);
          return {'>=': c >= 0, '<=': c <= 0, '<': c < 0, '>': c > 0}[op];
        }))
        .map(([id, v]) => snapOf(name, id, v)),
    }),
  });
  return {
    store,
    collection: (name) => ({
      ...query(name, []),
      doc: (id) => ({
        get: async () => snapOf(name, id, col(name).get(id)),
        create: async (value) => {
          if (col(name).has(id)) {
            const e = new Error('6 ALREADY_EXISTS');
            e.code = 6;
            throw e;
          }
          col(name).set(id, value);
        },
      }),
    }),
  };
}

function fakeMessaging({dead = []} = {}) {
  const sent = [];
  return {
    sent,
    sendEachForMulticast: async (message) => {
      sent.push(message);
      const responses = message.tokens.map((t) =>
        dead.includes(t)
          ? {success: false, error: {code: 'messaging/registration-token-not-registered'}}
          : {success: true});
      return {responses, successCount: responses.filter((x) => x.success).length, failureCount: responses.filter((x) => !x.success).length};
    },
  };
}

test('한 번 돌기: 마감 알림과 내일 일정을 보내고, 다시 돌면 또 보내지 않는다, 지워진 폰은 정리', async () => {
  const runAt = at(2026, 12, 7, 20, 40);
  const soon = new Date(runAt.getTime() + 50 * MIN);
  const db = fakeDb({
    group_sessions: {
      g1: {title: '금요 모임', status: 'collecting', deadline: soon, createdAt: at(2026, 12, 6), round: 0},
      g2: {title: '끝난 모임', status: 'confirmed', deadline: soon},
      g3: {title: '먼 모임', status: 'collecting', deadline: at(2026, 12, 9)},
    },
    group_members: {
      g1_a: {sessionId: 'g1', userId: 'a', isCompleted: true},
      g1_b: {sessionId: 'g1', userId: 'b', isCompleted: false},
    },
    push_tokens: {
      tokB: {userId: 'b'},
      tokB2: {userId: 'b'},
      tokA: {userId: 'a'},
      tokU: {userId: 'u1'},
    },
    schedules: {
      sch1: {userId: 'u1', courseId: 'c1', date: at(2026, 12, 8), startTime: '14:00', endTime: '17:00', createdAt: at(2026, 12, 5)},
    },
    courses: {
      c1: {headerTitle: '종로 골목 산책', mode: 'friends', groupSessionId: 'g9', meetingLocation: {displayName: '경복궁역', x: 126.977, y: 37.5796}},
    },
  });
  const messaging = fakeMessaging({dead: ['tokB2']});
  const fetchImpl = async (url) => {
    const u = new URL(url);
    const day = u.searchParams.get('start_date').split('-').map(Number);
    const time = Array.from({length: 24}, (_, i) => new Date(Date.UTC(day[0], day[1] - 1, day[2], i)).toISOString().slice(0, 16));
    if (u.hostname.startsWith('air-quality')) {
      return {ok: true, json: async () => ({hourly: {time, pm10: time.map(() => 20), pm2_5: time.map(() => 8)}})};
    }
    const fill = (v) => time.map(() => v);
    return {ok: true, json: async () => ({hourly: {time, temperature_2m: fill(5), apparent_temperature: fill(2),
      precipitation_probability: fill(80), precipitation: fill(1.2), weather_code: fill(63)}})};
  };

  const stats = await r.runReminders({db, messaging, now: runAt, fetchImpl});
  assert.equal(messaging.sent.length, 2);
  const [deadline, tomorrow] = messaging.sent;
  assert.deepEqual(deadline.tokens.sort(), ['tokB', 'tokB2']);
  assert.equal(deadline.data.kind, 'surveySoon');
  assert.equal(deadline.data.sessionId, 'g1');
  assert.equal(deadline.notification.body, '금요 모임 · 21:30에 마감돼요. 취향을 알려 주면 코스에 반영해요');
  assert.deepEqual(tomorrow.tokens, ['tokU']);
  assert.equal(tomorrow.notification.title, '내일 14:00 일정이 있어요');
  assert.equal(tomorrow.notification.body, '경복궁역에서 만나요 · 비 80%, 5° · 우산을 챙기세요');
  assert.equal(tomorrow.data.scheduleId, 'sch1');
  assert.equal(db.store.get('push_tokens').has('tokB2'), false); // 지워진 폰 정리
  assert.equal(stats.planned, 2);
  assert.equal(stats.sent, 2);

  // 10분 뒤 다시 돌아도 같은 알림은 보내지 않는다
  const again = await r.runReminders({db, messaging, now: new Date(runAt.getTime() + 10 * MIN), fetchImpl});
  assert.equal(messaging.sent.length, 2);
  assert.equal(again.skipped, 2);
});

test('한 번 돌기: 날씨를 못 받아도 일정 알림은 간다', async () => {
  const db = fakeDb({
    push_tokens: {tokU: {userId: 'u1'}},
    schedules: {sch1: {userId: 'u1', courseId: 'c1', date: at(2026, 12, 8), startTime: '11:30', endTime: '13:00'}},
    courses: {c1: {headerTitle: '혼자 산책', mode: 'solo', meetingLocation: {displayName: '서울숲역', x: 127.04, y: 37.54}}},
  });
  const messaging = fakeMessaging();
  await r.runReminders({db, messaging, now: at(2026, 12, 7, 21), fetchImpl: async () => {
    throw new Error('offline');
  }});
  assert.equal(messaging.sent.length, 1);
  assert.equal(messaging.sent[0].notification.body, '서울숲역에서 시작해요 · 혼자 산책');
});
