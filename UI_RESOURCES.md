# 원작 UI 자원 목록 (사진/영상 대조)

2026-12-19, 사용자가 준 사진 3장(`references/room-screen.png`,
`board-screen.png`, `battle-screen.png`)과 영상
(`references/video/reference.mp4`, 1:26부터 게임 진행)에 보이는
UI 자원을 원본 `extracted/4LEAF/` PAK 전수에서 찾은 기록이다.
원본 exe/dll은 실행하지 않았다. PAK 추출은 `tools/extract_pak.py`,
SPR 프레임 확인은 `tools/sprite_decode.py`로 디코딩해 눈으로 대조했다.

핵심: **Dice 쪽 UI 자원은 이미 기존 dice.pak 안에 들어 있었다**
(`IMG/`, `Gif/`, `Room/`, `Map/`, `Region/`, `D1Region/`,
`Dialog/` 전부 재포장 대상). 앱이 안 쓰고 있었을 뿐이다.
메인 클라이언트 쪽에서는 `CardData.pak` 초상과 `MainFrame.pak`
로고/벽지만 새로 추가했다.

## 찾은 자원과 용도

### Dice/IMG.pak (기존 dice.pak 포함)

| 엔트리 | 크기 | 내용 | 앱 사용처 |
|---|---|---|---|
| `bgtile.bmp` | 725x485 | 보드 지형 배경(초원/마을) | 보드 캔버스 배경 타일 반복 |
| `avatar.spr` | 32프레임 | #0~7 1P~8P 배지, #8~14 A~G CL 배지, #15~22 플레이어별 이름 바, #23~30 색 점, #31 틀 | 사이드 패널 배지/이름 바, 말 배지 |
| `avatar2.spr` | 90x76 | 보라색 둥근 패널 | (미사용, 예비) |
| `avatar3.spr` | 32프레임 | avatar와 같은 구성의 다른 스타일 | (미사용, 예비) |
| `avatarBack.bmp` | 96x96 | 플레이어 칸 파란 그라데이션 배경 | 사이드 패널 카드 배경 |
| `columnTop.bmp` | 96x64 | 플레이어 열 상단 장식 | (미사용) |
| `chatwnd.bmp` | 406x152 | 하단 채팅/로그 창 틀 | 하단 게임 패널 배경 |
| `minimap.bmp` | 172x152 | 미니맵 틀(미니맵/체스맨정보 탭 포함) | 하단 왼쪽 미니맵 |
| `minipanel.spr` | 4프레임 | 미니맵/체스맨정보 탭 버튼 | (미사용, minimap.bmp에 탭 포함) |
| `roll.spr` | 158x100 x4 | 보라색 원형 ROLL(주사위 버튼 아님) | (미사용) |
| `eventRoll1.spr` | 16프레임 69~91x51 | 분홍색 ROLL 버튼 애니메이션 | 보드/전투 ROLL 버튼 |
| `winBattle.spr` | #0 222x42, #1 355x113 | #0 BATTLE 글자, #1 양쪽 받침+VS | 전투 시작/전투 주사위 오버레이 |
| `winAbility.spr` | 330x284 외 | ABILITY 글자+제단 | (미사용, 예비) |
| `winDoa.spr` | 363x133 | DEAD or ALIVE | (미사용, 예비) |
| `winJail.spr` | 136x219 | JAIL+감옥 | (미사용, 예비) |
| `winResult.spr` | 452x88 | 결과 헤더(PLAYER/CL/COMPLETE/GP/WIN RATE) | 승리 오버레이 상단 |
| `selector.spr` | 92x72 x7 | 어빌리티 칸(S/P/달 아이콘, ABILITY 글자) | 하단 오른쪽 어빌리티 칸 |
| `abilityBar.bmp` | 92x64 | ABILITY 바 상태 4종 | (미사용) |
| `stats.bmp` | 164x125 | 능력치 표 틀 | (미사용) |
| `menu.bmp`/`menu.spr` | - | 상단 메뉴 바/아이콘 | (미사용) |
| `groupButton.bmp` | 224x28 | 확대/이동 아이콘 버튼 | (미사용) |
| `title.BMP` | 800x600 | 주사위의잔영 타이틀(Now Loading) | (미사용, 로딩 문구 포함이라 제외) |
| `dialog.bmp`, `eventmsgbox.bmp`, `okcancelbut.bmp`, `scrollButton.bmp`, `teamIcon.spr` | - | 대화상자/버튼/팀 아이콘 | (미사용) |

### Dice/Gif.pak, Room.pak, Map.pak, Region.pak, D1Region.pak, Dialog.pak (기존 포함)

| 엔트리 | 크기 | 내용 | 앱 사용처 |
|---|---|---|---|
| `Gif/D1Lobby.gif` | 800x540 | 로비 배경(ROOM SELECT/ROOM INFO/CREATE/JOIN/CHAT) | 맵 목록 헤더 |
| `Gif/D1WaitRoom.gif` | 800x540 | 대기실 배경(PLAYER/CHESSMAN INFO/ROOM INFO/START/CHAT) | 방 로비 헤더 |
| `Gif/D1BtnStart.gif` | 760x36 | START 버튼 상태 4개(190씩) | 로비 START 버튼(잘라 씀) |
| `Gif/D1BtnReady.gif` | 760x36 | READY 버튼 상태 4개 | 로비 준비 표시(잘라 씀) |
| `Gif/D1CreateBtn.gif`, `D1JoinBtn.gif`, `D1ExitBtn.gif` 등 | - | CREATE/JOIN/EXIT 버튼 시트 | (미사용) |
| `Room/roomback.gif` | 794x404 | 방 화면 배경(PLAYER/CHESSMAN INFO/ROOM INFO 표) | 파티 선택 헤더 배경 |
| `Room/roombutton.gif` | 493x302 | 방 버튼 시트(START/READY/선택 등, 녹색 크로마) | (미사용, D1Btn*로 대체) |
| `Map/mapback.gif`, `mapbutton.gif`, `maplist.gif` | - | 맵 선택 화면 | (미사용) |
| `Region/regionback.gif`, `character.gif` 등 | - | 지역 선택 화면 | (미사용) |
| `D1Region/D1RegionBack.gif`, `D1RegionBtn.gif` | - | 수련장 선택 | (미사용) |
| `Dialog/C*.gif` | - | 대화상자 부품 | (미사용) |
| `BNR/6001~6003.bnr` | JPEG | 배너 이미지 3장 | (미사용) |

### 메인 클라이언트 (이번에 dice.pak에 추가)

| 엔트리 | 내용 | 앱 사용처 |
|---|---|---|
| `CardData/chm_*.gif` 97개 | 체스맨 초상 56x69 | 플레이어 패널/파티 선택/로비 초상 |
| `MainFrame/SnapLogo.gif` | 4LEAF 로고 | 맵 목록 헤더/불러오기 화면 |
| `MainFrame/Title.gif`, `wallpaper.gif`, `Pannel.gif` | 타이틀 바/벽지/패널 | (미사용, 예비) |

초상 대응은 2026-12-19에 확정했다. 메인 클라이언트
`DBInfo.pak`의 `CSItemInfo.Dat`(레코드 135개 × 96바이트)에
레코드 id(=chm 번호), 이름, `ChrNum`(@91)이 들어 있고,
`4Leaf.dll` 문자열 `CardData/chm_%d.gif` /
`DBInfo/CSItemInfo.Dat` / `card.ChrNum = %d`가 이를 뒷받침한다.
이름 89/97 완전 일치(나머지 8개는 표기 차이), @92 값이 CHR
능력치 stats[8]과 97/97 일치, OBS 외형 대조도 일치했다.
전체 표는 `ios-port/chm_mapping.csv`(확실 97 / 추정 1 /
빈 레코드 37). 앱은 CHR→chm 표를 코드에 넣어 재포장 없이
쓰고, 초상이 없는 CHR 22개(몬스터/특수 계열)는 OBS 크롭으로
폴백한다. chm_124 프라이오스는 초상 파일이 없어 쓰지 않는다.
`Registry.pak`의 아바타 전신 일러스트(BAva*.gif)도 용량이 커서
넣지 않았다.

## 못 찾은 것 (그려서 대체)

- **YOU WIN / Your Turn 글자**: 전 PAK 엔트리 이름 검색에서
  해당 자원을 찾지 못했다. 영상처럼 큰 글자로 그려서 쓴다.
- **전투 합계 숫자**: 숫자 폰트 자원을 찾지 못해 큰 글자로
  그리고 00에서 최종 합계로 바꾸는 연출만 재현했다. 합계는
  주사위 눈 합이며, 지력 지원 등 보정은 포함하지 않는다.
- **주사위 눈**: 원작 주사위 스프라이트를 찾지 못해 기존
  DieView(흰 주사위, 1은 빨간 점)를 각지게 다듬어 쓴다.
- **selector.spr 프레임과 속성 대응**: S/P/달 아이콘 3종이
  어떤 속성인지는 추정이다(검=0, 컵=2, 완드=4, 그 외 빈 칸=6).

## 재포장과 호환

- `pack_dice.py --client-dir extracted/4LEAF`를 주면 위 메인
  클라이언트 자원이 추가된다. 새 dice.pak은 825항목,
  23,945,143바이트다(기존 724항목 23,435,736바이트에서
  +101항목, +509,407바이트). 왕복 검증 통과.
- 앱은 자원이 없으면 nil을 받아 기존 방식(글자/색상)으로
  폴백한다. Dice 쪽 자원은 구버전 pak에도 있어 대부분 그대로
  나오고, 로고만 구버전에서 빠진다. 지문이 달라지므로
  이어하기/방 대전의 pak 지문 비교는 새 pak끼리 맞추면 된다.

## 4:3 무대와 음성 (2026-12-19 추가)

- 맵 목록/파티 선택/방 로비도 보드와 같은 4:3 무대
  (`FourLeafStage`) 안에 들어간다. 로비는 800x600 설계 배치로
  왼쪽 PLAYER, 오른쪽 CHESSMAN INFO, 왼쪽 아래 ROOM INFO,
  START, 하단 채팅 구성을 따른다. 맵 목록/파티 선택은 무대
  안에서 실제 포인트 크기로 스크롤한다.
- SND 연속 번호 음성은 체스맨/상황 대응을 확정하지 못했다.
  2118~2200 중 실제 파일은 78개(결번 5개), 모노 PCM 76개는
  음성 인식/파형 분석에서 알아들을 수 있는 대사로 확인되지
  않아 효과음/괴성 계열로 본다. 전체 표는
  `ios-port/voice_mapping.csv`. 확실한 대응이 없어 앱에
  체스맨 음성은 붙이지 않았고, 별도 음성 토글도 만들지
  않았다. 나중에 확정되면 기존 효과음 토글을 따르는 것으로
  정한다. 음성 파일 92개는 이미 dice.pak에 들어 있어
  재포장이 필요 없다.

## 원작 사진 구도 자원 사용 (2026-12-19, 빌드 #19 피드백)

보드 사진(board-zoom-reference.png)과 방 화면 큰 사진
(room-screen-large.png) 구도로 맞추면서 자원을 쓴 부분과
그려서 대체한 부분을 구분한다. 새 dice.pak은 만들지 않았다
(825항목 그대로).

원작 자원을 쓴 부분:

- 보드 상단 보라색 바와 EXIT: `IMG/menu.bmp` 608x30을 무대
  폭에 맞춰 쓴다. 오디오 토글 아이콘만 SF Symbol로 그린다.
- 하단 미니맵 틀과 미니맵/체스맨정보 탭: `IMG/minimap.bmp`
  172x152. 칸 점/말 점/현재 말 링/카메라 시야 틀은 그린다.
- 하단 채팅 창: `IMG/chatwnd.bmp` 406x152 위에 상태/로그/
  결정 버튼을 넣는다.
- 오른쪽 아래 어빌리티 선택 틀: `IMG/selector.bmp` 222x152.
  체스맨 2칸의 ABILITY 바는 `IMG/abilityBar.bmp` 92x64에서
  상태 행을 잘라 쓴다(게이지 100%는 분홍 행). 왼쪽 아이콘
  열 그림은 자원 그대로이고 돋보기/화살표 위치에 투명 버튼을
  얹었다.
- 양쪽 플레이어 패널: 1P~8P 배지와 A CL 배지, 색 점, 이름
  색 바는 `IMG/avatar.spr` 프레임, 리더 초상은 `CardData/
  chm_*.gif`를 쓴다. 카드 테두리/현재 차례 분홍 테두리는
  그린다.
- ROLL: `IMG/roll.spr`. 카드 손패 그림은 기존 카드 자원을
  쓰고 겹침 배치만 사진대로 했다.
- 방 상단 4LEAF 로고: `MainFrame/SnapLogo.gif`. 로비 배경은
  `Gif/D1WaitRoom.gif`를 더 진하게 쓴다. START 글자는
  `Gif/D1BtnStart.gif` 시트를 잘라 쓴다.
- 방/파티 표의 체스맨 아이콘은 chm 초상, 1P~8P 배지는
  avatar.spr를 쓴다.

그려서 대체한 부분:

- 방 상단 아이콘 열(집/채팅/공지/쪽지/쪽지함/환경설정/
  OUT)은 원본 자원 대응을 찾지 못해 SF Symbol과 글자로
  그렸다. OUT 버튼 동작(방 나가기/화면 닫기)은 연결했다.
- PLAYER/ROOM INFO/CHESSMAN INFO 패널 틀, 표 헤더와 행,
  사용량/선택 버튼, START 양옆 주사위, 하단 흰 채팅 창과
  접속자 목록, 다시만들기 집 아이콘은 사진 배치대로
  그렸다. ROOM INFO의 MAP 분류 표기(초급/중급/고급)는 맵
  분류값 0/1/2에 순서대로 붙인 표시이며 원작 명칭 확정은
  아니다.
- 이동 주사위 눈, 미니맵 점/시야 틀, ABILITY 칸 이름/게이지
  글자는 기존처럼 그린다.

## BATTLE 화면과 아바타 (2026-12-19, 빌드 #22 피드백)

참고 사진 `references/battle-screen-large.png`,
`references/avatar-panels.png` 구도로 맞추면서 자원을 쓴
부분과 그려서 대체한 부분을 구분한다.

원작 자원을 쓴 부분:

- BATTLE 글자: `IMG/winBattle.spr` #0(222x42).
- 양쪽 대좌 + VS: `IMG/winBattle.spr` #1(355x113)을
  610x180으로 키워 쓴다.
- ROLL 버튼: `IMG/roll.spr` #0(158x100).
- 체스맨 공격/대기 애니메이션: OBS 슬롯 12(공격),
  슬롯 1(옆 대기, 오른쪽 진영은 거울상).
- 카드 손패 그림: 기존 카드 자원.
- 플레이어 아바타: 메인 클라이언트 `Registry.pak`의 전신
  일러스트 `BAva00~06.gif`, `BAva80~86.gif` 14종(각
  316x340)을 dice.pak에 추가해 머리/상반신(78,0,160x175)으로
  잘라 양옆 패널과 파티 선택 아바타 고르기에 쓴다.
  새 dice.pak은 839항목 24,501,065바이트다.

그려서 대체한 부분:

- 합계 숫자: 숫자 폰트 자원을 전 PAK 엔트리 이름
  (num/digit/font/score/count/total/battle/win) 검색에서도
  찾지 못했다. 참고 영상 메모에는 합계가 00에서 최종값으로
  바뀌는 연출만 확인돼 있어, 큰 글자로 그리고 00에서
  최종값까지 카운트업하는 연출로 재현했다. 값은 주사위 눈
  합에 지력 지원 등 보정을 더한 실제 합계다(이전 문서의
  "주사위 눈 합만" 표시는 이번에 고쳤다).
- 주사위 눈과 굴러가는 연출(회전/튐): 원작 주사위
  스프라이트를 찾지 못해 그려서 쓴다. 이동 주사위도 같다.
- 죽는 연출: 전용 사망 슬롯을 확정하지 못해 쓰러짐
  회전/가라앉음/페이드로 그려서 대체했다. OBS 슬롯
  6~8/9~11/13의 상태 포즈 의미가 확정되면 바꿀 수 있다.
- 말판 몬스터(키퍼) 모습: 대응 체스맨 자원을 특정하지
  못해 이름표로 세운다.
- 치비 아바타 합성: 원작 양옆 패널 아바타는 머리
  (HairGeneral.spr 208프레임)/몸(BodyImage.spr 33프레임,
  ExpImage.spr 462프레임)/옷(DressGeneral.spr 494프레임,
  DressAcce.spr 139프레임) 파츠 합성으로 보인다. 파츠
  프레임이 아이템/방향/표정에 어떻게 대응하는지 해석이
  필요해 이번에는 BAva 전신 일러스트로 대체했다. 다음
  작업으로 파츠 대응을 해석하면 원작 치비 아바타를
  재현할 수 있다.


## 분홍 ROLL과 치비 아바타 (2026-12-19, 사용자 지적)

이 단계는 원본 주사위의 잔영 보드/전투 화면의 ROLL 버튼과
양옆 플레이어 아바타 패널 부분이다. 전 PAK 56개, 엔트리
1,306개를 이름과 그림으로 대조했다.

- 분홍색 ROLL: `Dice/IMG.pak`의 `eventRoll1.spr`
  (53,447바이트, 16프레임, 각 69~91x51, 앵커 y=-16,
  컬러키 팔레트 색 (4,252,0))이다. 분홍 원판 위에 하늘색
  구와 파란 ROLL 글자가 있는 그림으로, 참고 사진
  `references/roll-button.png`와 일치한다. 프레임 너비가
  69→91→69로 오가는 애니메이션이라 굴릴 수 있을 때
  12fps로 재생하고, 아니면 가장 큰 #7 프레임으로 멈춘다.
  기존 dice.pak에 이미 들어 있어 재포장 항목 변화는 없다.
- 보라색 `IMG/roll.spr`(24,138바이트, 158x100 x4)는
  보라색 원형 ROLL이라 주사위 버튼으로 쓰지 않는다.
  앱 코드에서 참조를 전부 뺐다.
- 치비 아바타: 메인 클라이언트 `Registry.pak`의
  `SAva00~06.gif`, `SAva80~86.gif` 14종(각 75x141,
  2,561~3,672바이트, 녹색 (0,255,0) 크로마 배경)이다.
  금발 주인공(SAva00)이 참고 사진
  `references/avatar-chibi.png`의 얼굴과 일치한다.
  머리/어깨(0,2,75x80)로 잘라 녹색 배경을 투명하게
  만들어 양옆 패널과 파티 선택 아바타 고르기에 쓴다.
- 전신 일러스트 `BAva*.gif`(316x340)는 양옆 패널 아바타가
  아니라 dice.pak과 앱에서 뺐다. `LAva*.gif`(207x167)는
  프로필 글자 카드라 아바타 그림이 아니다.
- 원작 온라인 패널 아바타는 머리/몸/옷 파츠 합성
  (HairGeneral.spr 208프레임, BodyImage.spr 33프레임,
  ExpImage.spr 462프레임, DressGeneral.spr 494프레임,
  DressAcce.spr 139프레임)으로 보이며, 오프라인 프리셋은
  SAva 치비 14종으로 쓴다. 파츠 합성 재현은 별도 해석이
  필요하다.
- 새 dice.pak은 839항목 23,988,106바이트다(BAva 14종을
  SAva 14종으로 교체, 나머지 항목 동일, MP3 BGM 7곡 유지,
  왕복 검증 통과). 구버전 pak에서는 아바타가 체스맨
  초상으로 폴백하고, eventRoll1.spr는 구버전에도 있어
  분홍 ROLL은 그대로 나온다.


## 주사위 눈 자원 (2026-12-19 전수 확인)

- 원본 전 PAK 56개 엔트리 1,306개에서 dice/die/roll
  이름으로 찾으면 `Dice/IMG.pak`의 `eventRoll1.spr`
  (분홍 ROLL 버튼)와 `roll.spr`(보라색, 미사용),
  `WorldMap.pak`의 `Dice.gif`(792x133, 월드맵 주사위
  잔영 아이콘)뿐이다. 주사위 눈 스프라이트는 원본에서
  찾지 못해 그려서 쓰고, 떨어짐/튐/회전 연출만
  사용자 설명대로 재현한다.

## 전투 종료/주사위/턴 표시 (2026-12-20 참고 영상)

이 단계는 원본 주사위 잔영의 BATTLE 화면 종료 연출과
보드 이동 주사위 부분이다. 참고 영상
`references/video2/battle-death.mp4`,
`references/video2/dice-roll.mp4` 프레임을 추출해 대조했다.

- 전투 합계는 먼저 주사위 눈 합만 카운트업한다(영상 15).
  양쪽이 끝나면 보정 숫자(+3)가 합계 아래에서 올라와
  닿으면 최종 합계(18)로 바뀐다. 보정은 지력 지원 등
  최종 합계와 주사위 눈 합의 차이다.
- WIN/LOSE 글자는 합계 아래에 뜬다. 전 PAK 이름 검색에서
  WIN/LOSE 전용 자원은 찾지 못해 영상 색(승자 보라/분홍,
  패자 돌 질감 주황)으로 그려서 대체한다.
- 진 쪽은 뒤로 넘어지거나 사라지지 않는다. 흰 빛 섬광
  뒤 무릎 꿇은 자세로 멈춰 있다가 보드로 돌아간다.
  섬광은 슬롯 6~8에 붙은 효과 OBS 1112 변이 1의 흰 공
  프레임과 일치하고, 자세는 옆 슬롯 7을 쓴다.
- 이동 주사위: 특정 체스맨(CHR 능력치[7]=2)은 삼각
  주사위(4면체) 2개, 그 외는 사각 주사위(6면체) 1개다.
  ROLL을 누르면 큰 주사위가 보드 위를 날아다니며 튀고
  굴러가다 최종 눈으로 멈춘다. 주사위 눈 자원은 원본에서
  찾지 못해 그려서 쓴다.
- 차례 시작에는 "Your Turn!! / START!"가 주황 그라데이션
  으로 뜬다. 글자 자원은 찾지 못해 그려서 대체한다.
- 합류 확인은 보드 가운데 창에서 "콤비로 진행합니까?"로
  묻는다. 틀은 원본 `IMG/dialog.bmp`(292x110)를 쓴다.
- dice.pak 재포장 없음(839항목 그대로, dialog.bmp와
  효과 OBS 1112는 기존 항목에 포함).

## 맵/전투 ROLL 구분과 전투 빛·주사위 (2026-12-20)

이 단계는 원본 주사위 잔영의 보드 맵 ROLL 버튼과 BATTLE
화면 공격/주사위 연출 부분이다. 참고 영상
`references/video/reference.mp4`(zip 분할, 313.1초),
`video2/battle-death.mp4`(18.4초), `video2/dice-roll.mp4`
(9.3초), `video3/battle-light.mp4`(0.93초),
`video3/battle-dice.mp4`(7.79초)를 프레임 단위로 다시
대조하고, 원본 PAK 전수에서 자원을 확인했다.

- 맵 ROLL: 파란 다면체 주사위 + 노란 ROLL 글자. 원본
  `Dice/OBS.pak`의 `1177.obs`(28,240바이트, 8프레임,
  62~90x65)이며 참고 사진 `references/map-roll-button.png`와
  일치한다. 커지는 8프레임이라 되돌아오는 순서로 이어
  재생한다. 기존 dice.pak의 `OBS/1177.obs`에 이미 있어
  재포장이 필요 없다.
- 전투 ROLL: 기존 분홍 `IMG/eventRoll1.spr`(16프레임)을
  그대로 쓴다. 보라색 `IMG/roll.spr`는 어느 쪽도 아니다.
- 전투 빛: ROLL 뒤 캐릭터 앞에 작은 빛이 나타났다
  사라지고, 그다음 공격 모션을 취한다
  (`video3/battle-light.mp4`). 큰 광선/번짐으로 키우지
  않고 0.45초 작은 반짝임으로 재생한다.
- 공격 이펙트 펑: 공격 모션 중에 무기 앞 불꽃이 터진다
  (`video3/battle-dice.mp4`). 공격 슬롯 12의 종류 2 효과
  OBS를 공격 진행도에 맞춰 재생하고, 배치 몬스터는 자기
  OBS 공격 슬롯 효과를 쓴다. 원본 효과 시작 틱은 공격
  중간(총 27틱 중 12틱 부근)이다.
- 전투 주사위: 공격 모션 뒤 하나씩 왼쪽에서 굴러 들어와
  자기 칸에 멈추고 최종 눈이 나온다. 아직 차례가 아닌
  칸은 빨간 점 하나짜리 자리표시다. 합계는 주사위가
  전부 나온 뒤 카운트업한다. 맵 이동 주사위처럼 위에서
  떨어져 튀지 않는다.
- 주사위 소리: 맵에서 롤 굴릴 때 전기 소리(`SND/0000`,
  고역 버스트)가 나던 것을 굴러가는 소리(`SND/3001`)로
  바꿨다. `dice-roll.mp4` 맵 롤 시작 0.44초/7.01초와
  3001 파형 상관이 0.34/0.25로 맞고, `reference.mp4`
  롤 구간에서도 반복해 맞는다. 0000은 영상 구간과
  상관이 낮다(최대 0.058).
- dice.pak 재포장 없음(839항목, 23,988,106바이트 그대로).

## 빌드 #37 피드백 대조 (2026-12-20)

- ABILITY 칸(`IMG/selector.bmp` 222x152 틀)은 파티
  전원 중 앞의 두 명을 보여준다. 합류 전 두 명도 모두
  나온다.
- BATTLE 대좌 `IMG/winBattle.spr` #1(355x113, 앵커
  -180,-4): 체스맨 발밑 원점을 대좌 윗면에 맞춘다.
- 전투 이펙트는 공격 슬롯 12 종류 2 효과 OBS 레코드
  전부(시작 틱/길이/변이/dx/dy/앵커)를 원본 그대로
  재생한다. 빛/공격/패배(1112 변이 1) 모두 원본 자원만
  쓰고 직접 그리지 않는다.
