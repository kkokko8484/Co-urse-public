"""혼자 코스 시험 시나리오 (2026-12-08). 사용: python -I -X utf8 tool/solo_sim/make_solo_scenarios.py → solo_scenarios.json

장소·시간·누구와·상황·취향을 골고루 섞었다. 'again'은 같은 흐름으로 다시 추천, 'swap'은 그 번호 칸을 '다른 곳 추천'으로 바꿔 본다.
"""
import json
import os

ST = {
    '홍대입구역': (126.9246, 37.5571), '성수역': (127.0557, 37.5446), '강남역': (127.0276, 37.4979),
    '잠실역': (127.1001, 37.5133), '신촌역': (126.9368, 37.5552), '합정역': (126.9139, 37.5495),
    '건대입구역': (127.0702, 37.5404), '종로3가역': (126.9918, 37.5714), '을지로3가역': (126.9919, 37.5663),
    '이태원역': (126.9945, 37.5345), '망원역': (126.9101, 37.5560), '혜화역': (127.0018, 37.5822),
    '여의도역': (126.9244, 37.5216), '광화문역': (126.9768, 37.5710), '서울숲역': (127.0447, 37.5434),
    '노원역': (127.0615, 37.6551), '신림역': (126.9297, 37.4842), '왕십리역': (127.0374, 37.5612),
    '목동역': (126.8753, 37.5260), '압구정로데오역': (127.0405, 37.5274), '안국역': (126.9855, 37.5765),
    '문래역': (126.8947, 37.5180), '사당역': (126.9816, 37.4766), '연신내역': (126.9210, 37.6190),
}


def sc(id, desc, loc, date, start, hours, *, who, situation=None, note='', slots=(), walk=15, transport='walk',
       reach=20, cafe=None, foods=(), activities=(), conditions=(), priorities=(), budget=None, avoid=(),
       dietary=(), strict=False, again=False, swap=None):
    x, y = ST[loc]
    return {
        'id': id, 'desc': desc, 'location': {'name': loc, 'x': x, 'y': y}, 'date': date, 'start': start,
        'hours': hours, 'with': list(who), 'situation': situation, 'situationNote': note, 'slots': list(slots),
        'walk': walk, 'transport': transport, 'reach': reach, 'cafeKind': cafe,
        'prefs': {'foods': list(foods), 'activities': list(activities), 'conditions': list(conditions),
                  'priorities': list(priorities), 'budget': budget, 'avoid': list(avoid),
                  'dietary': list(dietary), 'strict': strict},
        'again': again, 'swap': swap,
    }


SAT, SUN, FRI, THU, WED = '2026-12-12', '2026-12-13', '2026-12-11', '2026-12-10', '2026-12-09'

S = [
    sc('S01', '혼자 · 홍대 토 14시 · 소품샵·서점, 카공', '홍대입구역', SAT, '14:00', 4, who=['혼자'], situation='평소처럼 편하게',
       foods=['한식', '일식'], activities=['소품샵', '서점'], conditions=['카페:콘센트·카공'], budget='1~2만원', again=True, swap=1),
    sc('S02', '연인 · 성수 토 18시 기념일 · 파스타·전시, 웨이팅 싫음', '성수역', SAT, '18:00', 4, who=['연인'], situation='축하할 날',
       note='기념일', foods=['파스타', '일식'], activities=['전시·미술관'], conditions=['카페:디저트 맛집'], budget='3~5만원',
       avoid=['웨이팅이 긴 곳'], swap=0),
    sc('S03', '친구 · 건대 금 19시 · 식사·활동·술집, 고기·방탈출', '건대입구역', FRI, '19:00', 4, who=['친구'], situation='신나게 놀기',
       slots=['식사', '활동', '술집'], foods=['고기구이', '중식'], activities=['방탈출', '볼링'], conditions=['술집:왁자지껄'],
       budget='2~3만원'),
    sc('S04', '부모님 · 잠실 일 12시 자차 · 한식 룸·주차, 매운 것 X', '잠실역', SUN, '12:00', 4, who=['부모님'], situation='오랜만의 만남',
       transport='car', reach=20, foods=['한식'], activities=['산책·명소'], conditions=['식사:룸', '주차'],
       avoid=['시끄러운 곳'], dietary=['매운 음식']),
    sc('S05', '혼자 · 망원 일 13시 · 카페·활동, 동네 카페·한강·독립서점', '망원역', SUN, '13:00', 3, who=['혼자'], situation='여유롭게 쉬기',
       slots=['카페', '활동'], walk=20, cafe='동네', activities=['한강·큰 공원', '독립서점'], conditions=['카페:넓은 자리']),
    sc('S06', '친구 · 강남 금 18:30 걷기 10분 · 일식·양식, 갑각류 알레르기', '강남역', FRI, '18:30', 3, who=['친구'],
       situation='평소처럼 편하게', walk=10, foods=['일식', '양식'], activities=['보드게임'], budget='2~3만원',
       dietary=['갑각류'], strict=True, again=True),
    sc('S07', '소개팅 · 신촌 토 13시 · 브런치·전시, 시끄러운 곳·웨이팅 X', '신촌역', SAT, '13:00', 3, who=['소개팅'],
       situation='평소처럼 편하게', walk=10, cafe='동네', foods=['양식', '브런치'], activities=['전시'],
       avoid=['시끄러운 곳', '웨이팅이 긴 곳'], budget='2~3만원'),
    sc('S08', '반려동물과 · 서울숲 일 11시 · 반려견 놀이터·공원', '서울숲역', SUN, '11:00', 4, who=['반려동물과'],
       situation='여유롭게 쉬기', walk=20, foods=['양식', '한식'], activities=['반려견 놀이터', '한강·큰 공원']),
    sc('S09', '아이와 함께 · 여의도 토 11시 대중교통 30분 · 아쿠아리움·체험관, 견과류 알레르기', '여의도역', SAT, '11:00', 5,
       who=['아이와 함께'], situation='축하할 날', note='아이 생일', transport='transit', reach=30, foods=['한식', '양식'],
       activities=['아쿠아리움', '과학·체험관'], dietary=['견과류'], strict=True),
    sc('S10', '회사 동료 · 을지로 목 19시 · 식사·술집, 단체석·조용한 바', '을지로3가역', THU, '19:00', 3, who=['회사 동료'],
       situation='평소처럼 편하게', slots=['식사', '술집'], foods=['한식', '생선·해물'],
       conditions=['식사:단체석', '술집:조용한 바'], budget='3~5만원'),
    sc('S11', '혼자 · 종로 수 12시 2시간 걷기 10분 · 국물·면, 1~2만원', '종로3가역', WED, '12:00', 2, who=['혼자'],
       situation='평소처럼 편하게', walk=10, foods=['국물요리', '면요리'], budget='1~2만원'),
    sc('S12', '연인 · 이태원 금 21시 3시간 · 아시아·야경, 조용한 바', '이태원역', FRI, '21:00', 3, who=['연인'],
       situation='평소처럼 편하게', foods=['아시아', '양식'], activities=['전망대·야경'], conditions=['술집:조용한 바']),
    sc('S13', '친구 · 홍대 토 15시 6시간 · 노래방·오락실·셀프사진관, 술자리 X', '홍대입구역', SAT, '15:00', 6, who=['친구'],
       situation='신나게 놀기', slots=['식사', '카페', '활동'], foods=['분식', '양식'],
       activities=['노래방', '오락실', '셀프사진관'], avoid=['술자리'], swap=2),
    sc('S14', '부모님 생신 · 광화문 일 12시 걷기 10분 · 한정식 룸·궁, 밀가루 주메뉴 X', '광화문역', SUN, '12:00', 4, who=['부모님'],
       situation='축하할 날', note='부모님 생신', walk=10, foods=['백반·한정식', '한식'], conditions=['식사:룸'],
       activities=['궁·한옥·성곽'], avoid=['시끄러운 곳', '웨이팅이 긴 곳'], dietary=['밀가루']),
    sc('S15', '혼자 공부 · 혜화 수 14시 · 카페·식사, 프랜차이즈 카공, 김밥', '혜화역', WED, '14:00', 4, who=['혼자'],
       situation='기타', note='시험 공부', slots=['카페', '식사'], cafe='프랜차이즈', foods=['분식', '김밥'],
       conditions=['카페:콘센트·카공'], budget='1~2만원'),
    sc('S16', '친구 · 문래 토 17시 · 고기구이 왁자지껄·만들기', '문래역', SAT, '17:00', 4, who=['친구'], situation='오랜만의 만남',
       foods=['고기구이'], activities=['만들기'], conditions=['식사:왁자지껄']),
    sc('S17', '연인 · 안국 일 14시 걷기 20분 · 갤러리·한옥, 동네 디저트 카페, 사진 명소', '안국역', SUN, '14:00', 4, who=['연인'],
       situation='여유롭게 쉬기', walk=20, cafe='동네', foods=['한식', '양식'], activities=['갤러리', '궁·한옥·성곽'],
       conditions=['카페:디저트 맛집'], priorities=['사진 명소']),
    sc('S18', '혼자 · 노원 토 14시 · 클라이밍·볼링, 버거·분식', '노원역', SAT, '14:00', 4, who=['혼자'], situation='신나게 놀기',
       foods=['버거', '분식'], activities=['클라이밍', '볼링'], again=True),
    sc('S19', '친구 · 신림 금 19시 · 양꼬치·마라, 고수 X, 노래방', '신림역', FRI, '19:00', 3, who=['친구'], situation='평소처럼 편하게',
       foods=['양꼬치', '마라탕·훠궈'], activities=['노래방'], dietary=['고수']),
    sc('S20', '아이와 함께 · 목동 일 10시 택시 20분 · 브런치·박물관, 웨이팅 X', '목동역', SUN, '10:00', 5, who=['아이와 함께'],
       situation='여유롭게 쉬기', transport='taxi', reach=20, foods=['브런치', '한식'], activities=['박물관'],
       avoid=['웨이팅이 긴 곳']),
    sc('S21', '친구 · 왕십리 목 18시 · 일식인데 회·날것·해산물 알레르기', '왕십리역', THU, '18:00', 4, who=['친구'],
       situation='평소처럼 편하게', foods=['일식'], activities=['영화'], dietary=['회·날것', '해산물'], strict=True),
    sc('S22', '혼자 · 압구정로데오 토 18시 · 스테이크인데 1~2만원, 팝업', '압구정로데오역', SAT, '18:00', 3, who=['혼자'],
       situation='평소처럼 편하게', foods=['스테이크'], activities=['팝업'], budget='1~2만원'),
    sc('S23', '연인 · 잠실 크리스마스 18시 · 양식·야경·쇼핑, 웨이팅 X', '잠실역', '2026-12-25', '18:00', 4, who=['연인'],
       situation='축하할 날', note='크리스마스', foods=['양식'], activities=['전망대·야경', '구경·쇼핑'],
       avoid=['웨이팅이 긴 곳']),
    sc('S24', '가족 · 연신내 토 18시 · 취향 거의 없음(누구와·상황만)', '연신내역', SAT, '18:00', 3, who=['가족'],
       situation='평소처럼 편하게'),
]

here = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(here, 'solo_scenarios.json'), 'w', encoding='utf-8') as f:
    json.dump(S, f, ensure_ascii=False, indent=1)
print(len(S), 'scenarios')
