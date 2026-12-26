# 4LEAF iOS

소프트맥스 4LEAF(주사위의 잔영 중심)를 iOS 네이티브 앱으로 오프라인 재구현하는 프로젝트.

## 방향

- 원 서버가 없으므로 오프라인으로 동작한다.
- 컴퓨터 상대와 대전할 수 있다.
- 같은 와이파이 기기 2대 이상 방 만들기/찾기·로비 대전이
  구현돼 있다.
- 게임 데이터(PAK, exe, dll)는 저장소에 올리지 않는다.
  앱에서 자원 파일 하나(dice.pak)를 불러온다.
- 빌드는 GitHub Actions로 서명 없는 IPA를 만든다.

## 문서

- `PORTING.md` — 본체 분석과 단계 계획
- `APP_SKELETON.md` — 앱 구조와 검수 적용 기록
- `RULES.md` — 규칙·연출·사운드 매핑
- `DICE_DATA.md` — Dice 데이터 해석
- `SPRITE_DATA.md` — 스프라이트·효과 데이터 해석
- `UI_RESOURCES.md` — UI 자원 대조

## 도구·테스트

- `extract_pak.py` — PAK 자원 추출 도구
- `pack_dice.py` — dice.pak 재포장
- `dice_parse.py`, `sprite_decode.py` — 데이터·스프라이트 해석
- `add_*2x.py`(`--out`으로 입력 pak 보존 가능),
  `add_nayatrei.py`, `add_veramod_awakened.py`,
  `add_nayatrei.py`, `add_saladin3.py`,
  `add_cyrano.py` — 자원 추가
- `add_bgm04.py` — 끊김 손본 전투곡 04.mp3 수정본 교체
  (크기·MD5 정체성 검증)
- `simulate_rules.py` — 규칙 시뮬레이션
- `test_*.py` — 규칙·전투·합류·멀티·세이브·검수 회귀 테스트
