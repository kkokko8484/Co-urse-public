/**
 * 모임 문서(group_sessions)가 바뀐 전후를 보고 보낼 푸시를 정한다. (docs/specs/push.md)
 * 앱 안 알림(lib/services/notification_service.dart fromGroups)과 같은 일에 대해 보낸다.
 * Firebase와 상관없는 순수 함수라 messages.test.js로 확인한다.
 *
 * @param {object|undefined} before 바뀌기 전 모임 문서
 * @param {object|undefined} after 바뀐 뒤 모임 문서
 * @returns {{kind: string, title: string, body: string, except: string[], only: (string[]|null)}[]}
 *   except: 받지 않을 사람(uid). 예: 수정 요청을 올린 본인
 *   only: 이 사람들만 받는다(uid). null이면 모두. 예: 의견 받기 모임의 수정 제안은 방장만
 */
function pushesFor(before, after) {
  if (!before || !after) return [];
  const name = after.title || '모임';
  const status = after.status;
  const was = before.status;
  const result = [];
  const push = (kind, title, body, except = [], only = null) => result.push({kind, title, body, except, only});
  const firstTwo = (list) => (Array.isArray(list) ? list : []).filter(Boolean).slice(0, 2).join(', ');

  // 투표가 시작됐거나 다시 투표(새 라운드). 새 후보가 나오면 라운드가 1 오른다.
  // 2026-11-24 버그 점검 M21: 상태가 아니라 라운드로 판단한다. '다 별로예요' 재추천이 실패해
  // 만드는 중(generating) → 투표 중으로 되돌아갈 때는 라운드가 그대로라 다시 알리지 않는다.
  if (status === 'voting' && (after.round || 0) > (before.round || 0)) {
    if (after.opinionFlow) {
      // 2026-12-03 최종 방식: 모두에게 맞춘 코스 1개에 각자 의견 (안 내도 괜찮다)
      push('opinion', '모두에게 맞춘 코스가 나왔어요',
        `${name} · 괜찮으면 좋아요, 한 곳만 바꾸고 싶으면 한 칸 바꾸기를 눌러 주세요`);
    } else {
      push('vote', '후보 코스가 나왔어요', `${name} · 마음에 드는 코스에 투표해 주세요`);
    }
  }

  // 모두 투표했는데 과반이 없음 (group_service.dart: 10분 뒤 가장 많이 고른 코스로 정한다)
  if (
    status === 'voting' &&
    after.voteStalledRound != null &&
    after.voteStalledRound === after.round &&
    before.voteStalledRound !== after.voteStalledRound
  ) {
    push('stalled', '과반이 없어요',
      `${name} · 다른 코스도 괜찮으면 골라 주세요. 10분 동안 표가 그대로면 가장 많이 고른 코스로 정해요`);
  }

  if (status === 'confirmed' && was !== 'confirmed') {
    const course = (after.candidates || []).find((c) => c && c.id === after.confirmedCandidateId);
    push('confirmed', '코스가 확정됐어요', course && course.title ? `${name} · ${course.title}` : name);
  }

  if (status === 'confirmed') {
    // 새 코스 수정 요청 (요청마다 찬반, 올린 사람은 빼고). 2026-11-26: 반대가 더 많지 않으면 30분 뒤 반영된다
    const old = new Set((before.editProposals || []).filter(Boolean).map((p) => p.id));
    for (const p of after.editProposals || []) {
      if (!p || old.has(p.id) || p.status !== 'open') continue;
      const changes = firstTwo(p.changes);
      if (after.opinionFlow) {
        // 의견 받기 모임: 찬반 없이 방장이 받거나 안 받는다 → 방장에게만
        if (after.hostId && after.hostId !== p.byUserId) {
          push('proposal', '코스를 바꾸자는 제안이 왔어요',
            `${name} · ${p.byNickname || '참여자'}님: ${changes || '코스를 바꾸자고 했어요'}. 받을지 정해 주세요`,
            [], [after.hostId]);
        }
        continue;
      }
      push('edit', '코스 수정 요청이 있어요',
        `${name} · ${p.byNickname || '참여자'}님: ${changes || '코스를 바꾸자고 했어요'}. 반대하지 않으면 30분 뒤 반영돼요`,
        p.byUserId ? [p.byUserId] : []);
    }

    // 통과한 수정이 반영됨 (확정된 뒤에 버전이 올라가면)
    if (was === 'confirmed' && (after.courseVersion || 0) > (before.courseVersion || 0)) {
      const changes = firstTwo(after.lastEditChanges);
      push('edited', '확정 코스가 수정됐어요', changes ? `${name} · ${changes}` : name);
    }

    // 2026-12-07 예약 담당: 누가 예약을 마치면 나머지에게 (docs/specs/reservation.md 4절)
    // reservations.{장소 키} = {userId, nickname, place, status: 'doing'|'done'}. 하기로만 한 건 알리지 않는다.
    const reservedBefore = before.reservations && typeof before.reservations === 'object' ? before.reservations : {};
    const reservedAfter = after.reservations && typeof after.reservations === 'object' ? after.reservations : {};
    for (const [key, r] of Object.entries(reservedAfter)) {
      if (!r || r.status !== 'done') continue;
      const old = reservedBefore[key];
      if (old && old.status === 'done' && old.userId === r.userId) continue;
      push('reserved', '예약을 마쳤어요',
        `${name} · ${r.nickname || '참여자'}님이 ${r.place || '가게'} 예약을 마쳤어요`,
        r.userId ? [r.userId] : []);
    }
  }

  if (status === 'cancelled' && was !== 'cancelled') {
    push('cancelled', '모임이 취소됐어요', `${name} · 마감까지 응답한 사람이 없었어요`);
  }

  return result;
}

/** FCM으로 보낼 메시지. 같은 모임 알림은 새것이 옛것을 덮는다(tag). */
function toMessage(push, sessionId, tokens) {
  return {
    tokens,
    notification: {title: push.title, body: push.body},
    data: {sessionId, kind: push.kind},
    android: {
      priority: 'high',
      notification: {channelId: 'group', tag: sessionId, color: '#FF7A29'},
    },
  };
}

/** 이 오류가 나면 앱이 지워졌거나 토큰이 바뀐 것 → 저장된 토큰을 지운다 */
const deadTokenCodes = [
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
];

module.exports = {pushesFor, toMessage, deadTokenCodes};
