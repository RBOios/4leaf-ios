# 앱 뼈대 (첫 빌드 범위)

2026-12-19 로컬 작성. 업로드와 빌드는 아직 하지 않았다.
산출물은 저장소 미러 `repo/`에 있다.

## 파일

- `FourLeafApp.swift` — SwiftUI 앱 단일 파일 (루트)
- `project.yml` — XcodeGen 프로젝트 정의
- `.github/workflows/build.yml` — GitHub Actions 빌드 (한글 이름/단계)

## 앱 구조

- 번들 ID `com.fourleafios`, 표시 이름 4LEAF, 버전 1.0,
  iPhone+iPad(`TARGETED_DEVICE_FAMILY 1,2`), 가로/세로 허용,
  배포 대상 iOS 16.0(NavigationStack 사용).
- `DiceArchive`: 4LPK 리더. 인덱스 파싱, 항목별 raw deflate 해제
  (Compression 프레임워크 `COMPRESSION_ZLIB`는 zlib 래퍼가 아닌
  raw deflate RFC 1951임을 Apple 문서로 확인), CRC32 검증 포함.
- 파일 피커(`fileImporter`, `.data`)로 dice.pak 불러오기.
  보안 범위 북마크를 UserDefaults에 저장해 재실행 시 자동 불러오기.
  불러온 파일 이름과 항목 수, 맵 수를 목록 상단에 표시.
- `DiceParser`: MapList.d1(맵 25개 이름/설명), DMP 격자+타일표,
  DMO 오브젝트 배치. CP949는 `CFStringEncodings.dosKorean`으로
  CFString을 직접 생성해 디코딩한다(String.Encoding 변환 경유는
  외부 인코딩에서 보장되지 않아 피했다).
- `SpriteDecoder`: SPRITE_DATA.md 구조의 Swift 이식.
  FAST 서명 탐색(TIS) 또는 오프셋 4(OBS), 첫 스프라이트 첫 프레임,
  피치 640 커서 방식, 팔레트 RGBA 변환, CGImage 생성.
  컬러키는 인덱스가 아니라 팔레트[컬러키] **색상**과 같은 픽셀이
  투명하다(아래 실측 참조).
- 데이터 모델(`MapInfo`, `MapData`, `TileType`, `MapObject`,
  `PlayerKind`)은 UI와 분리. 게임 로직은 아직 없음.
  플레이어는 나중에 사람/컴퓨터/원격으로 교체할 수 있게 종류만 정의.
- 보드 화면: SwiftUI Canvas, 깊이(x+y) 순으로 타일/오브젝트를 섞어
  그림(같은 깊이는 오브젝트가 뒤), 드래그 팬 + 핀치 줌,
  초기 배율은 보드 전체가 화면에 들어오도록 자동 계산.

## 보드 배치 실측

파이썬으로 맵 0200(No Item, 12x12)을 렌더링해 확정했다.
샘플: `samples/board_0200.png` (2232x1092, 게임 데이터 파생이라
저장소에는 올리지 않음).

- 타일 스프라이트는 145x97 육각형, 앵커 (-72,-48) = 중심.
- 타일 중심 = `((x-y)*108, (x+y)*48)`.
  108 = 타일 너비 144의 3/4, 48 = 높이 96의 1/2로,
  평평한 위/아래 변을 가진 육각 타일의 표준 타일링 간격이다.
  후보였던 아이소메트릭 간격(72,36)은 타일이 과하게 겹쳐 탈락.
- 스프라이트는 중심 + 앵커 위치에 그린다. 오브젝트도 같은 방식이며
  발밑이 타일 중심에 닿는 것을 샘플로 확인했다.
- 컬러키 실측: 신의저주 타일(0012.tis)은 모서리가 검은 직사각형으로
  채워져 있는데, 그 픽셀 인덱스(42)는 컬러키 인덱스(254)와 다르지만
  색상은 팔레트[254]와 같은 검정이다. 감옥 타일(0019.tis)은 컬러키
  인덱스 픽셀이 그대로 모서리를 채운다. 두 경우 모두
  "팔레트[컬러키] 색상과 같은 픽셀은 투명"으로 처리하면 모서리가
  사라진다. OBS/CRD/IMG 프레임 7,830개에는 컬러키 색상 픽셀이
  하나도 없어 이 규칙이 다른 스프라이트를 해치지 않음을 전수 확인했다.
  SPRITE_DATA.md의 "리터럴 픽셀은 전부 불투명"은 이 규칙으로 정정된다.

## 빌드 설정

- `project.yml`: sources는 루트 `FourLeafApp.swift` 파일 하나만 지정해
  루트의 .md/.py가 리소스로 딸려가지 않는다.
  Info.plist는 XcodeGen `info` 속성으로 생성(`UILaunchScreen` 빈
  딕셔너리 포함). 앱 아이콘 없음(ASSETCATALOG 설정 없음).
- `build.yml`: push + workflow_dispatch, macos-15, XcodeGen 설치/생성,
  서명 없는 Release 빌드, IPA 패키징, 아티팩트
  `FourLeaf-unsigned-ipa` 업로드. 빌드 로그 아티팩트도 함께 올린다.
  악튜러스 빌드 워크플로와 같은 방식이다.

## 정적 확인 목록

로컬에 Swift 컴파일러가 없어 컴파일은 하지 못했다. 확인한 것:

- [x] dice.pak 실제 항목 이름과 앱이 찾는 이름 일치
  (`MapList.d1`, `DMP/%04d.dmp/.dmo`, `TIS/<파일>`, `OBS/OBS2/OBS3/<id>.obs`).
  맵 25개 전부 타일/오브젝트 참조가 빠짐없이 존재함을 전수 확인.
- [x] 보드 배치 수식을 파이썬 렌더링으로 실측하고 눈으로 확인.
- [x] `COMPRESSION_ZLIB`가 raw deflate임을 Apple 문서로 확인.
- [x] `CFStringEncodings.dosKorean`이 CP949임을 Apple 문서로 확인.
- [x] project.yml / build.yml YAML 문법 파싱 확인.
- [x] Swift 파일 괄호 균형, 참조 이름(타입/함수) 대조.
- [x] .gitignore가 새 파일(.swift/.yml)을 막지 않음.

확인하지 못한 것 (첫 빌드/실기기에서 검증 필요):

- [ ] Swift 컴파일 자체 (문법 오류가 있으면 빌드 로그로 확인).
- [ ] 파일 피커에서 dice.pak이 `.data` 타입으로 선택 가능한지.
- [ ] 보안 범위 북마크 자동 불러오기가 재실행 후에도 유지되는지.
- [ ] CP949 맵 이름/설명이 실기기에서 깨지지 않는지.
- [ ] 보드 렌더링이 샘플 이미지와 같은지, 팬/줌 감각.
- [ ] XcodeGen이 루트 단일 파일 sources와 Info.plist 생성을
  의도대로 처리하는지.

## 규칙 엔진 1단계 연결 (2026-12-19)

빌드 #2 실기기 확인 뒤, `GameEngine.swift`(순수 Swift 코어)와
`RULES.md`(규칙 명세)를 추가하고 보드 화면에 최소 연결했다.
맵 선택 후 게임 시작(사람 1 + 컴퓨터 1), 말 표시, 주사위 굴리기,
분기 선택 버튼, 턴/승리 표시, 최근 이벤트 로그가 들어간다.
컴퓨터 턴은 자동으로 진행된다. 업로드와 빌드는 아직 하지 않았다.
정적 확인 기록은 RULES.md 말미에 있다.
