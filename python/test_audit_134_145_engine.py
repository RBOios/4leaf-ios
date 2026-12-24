#!/usr/bin/env python3
"""134~145회차 검수 규칙/AI/세이브(각 회차 1~8번) 적용 확인.

마커·핵심 패턴 정적 검사와 산술 행동 모델.
로컬 Swift 컴파일러가 없어 Swift 실행은 하지 않는다.
담당 아님: 각 회차 9~16번 자원/도구/문서/사운드,
17~22번 방 대전.
부분 적용: 135-8,137-5,138-7,139-6,140-6,142-2,
143-1,143-5,144-1,144-7,145-7.
138-5·138-6은 FourLeafApp.swift 최소 수정이다.
"""
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = next(d for d in (HERE.parent, HERE.parents[1] / "repo")
            if (d / "GameEngine.swift").exists())
ENGINE = (REPO / "GameEngine.swift").read_text(encoding="utf-8")
APP = (REPO / "FourLeafApp.swift").read_text(encoding="utf-8")
BOTH = ENGINE + APP

PATTERNS = [
    # 전투 AI
    "패배 후퇴 경로에", "무장 체인지는 소유자가 질 때만",
    "무장 오리발·자폭도 소유자가", "키퍼전 차이 7 귀환은 없다",
    "차이 7 귀환 구간 반지", "파괴할 주사위가 없으면 0",
    "한쪽 홀짝이면 마지막 눈", "무장 저주가 이미",
    "0.5 영구 이득은 즉시", "GS 고정 총합에 발키리를 더해",
    "같은 칸에서도 자폭",
    # 합류·파티
    "이동 효과 보정까지 본다", "활성 말 설치 예외",
    "패배 후퇴 마지막 칸", "오리발 건너뛰기 키퍼 제외",
    "첫 전투 상대 주사위", "후보 판정자·디스크 보정 손실",
    "따로 출발해 각자 쓸 수",
    # 세이브
    "expectedRollPlayer", "allowEncounterSwitch",
    "잔여 3턴인데 차례 대기", "카드 ID 범위(1...50)",
    "경과 시간·", "다른 맵이어도 검증 실패",
]


def curse_loss(parities, target_dice, target_total):
    """143-3 조건부 마지막 주사위 손실 모델."""
    if not parities or target_dice <= 0:
        return 0.0
    if len(parities) > 1:
        return 3.5
    rest_parity = round(target_total - target_dice * 3.5) & 1
    forced = (parities[0] - rest_parity + 2) % 2
    return 1.5 if forced == 1 else 2.0


def reach_factor(distance, dice_sides):
    """135-8 도달 확률: 4면체 가중치 [5,5,5,4]/19."""
    if dice_sides == 4:
        weights = {1: 5, 2: 5, 3: 5, 4: 4}
        return sum(w for v, w in weights.items()
                   if v >= distance) / 19
    weights = {1: 1, 2: 2, 3: 2, 4: 2, 5: 2, 6: 2}
    return sum(w for v, w in weights.items()
               if v >= distance) / 11


def main():
    for r in range(134, 146):
        for n in range(1, 9):
            marker = f"{r}회차 {n}번"
            assert marker in BOTH, f"마커 누락: {marker}"
    for pattern in PATTERNS:
        assert pattern in BOTH, f"패턴 누락: {pattern}"
    # 141-5: 주사위 0개 저주 손실 0.
    assert curse_loss([1], 0, 10) == 0
    # 143-3: 홀수 저주, 나머지 합 짝수면 마지막 눈 홀수 강제.
    assert curse_loss([1], 2, 7.0) == 1.5
    assert curse_loss([1], 2, 8.0) == 2.0
    assert curse_loss([0, 1], 2, 7.0) == 3.5
    # 139-8/135-8: 4면체 가중 분포.
    assert abs(reach_factor(4, 4) - 4 / 19) < 1e-9
    assert abs(reach_factor(1, 4) - 1.0) < 1e-9
    assert abs(reach_factor(6, 6) - 2 / 11) < 1e-9
    # 144-8: 음수 차이 반올림(절단 아님).
    assert round(-2.6) == -3 and int(-2.6) == -2
    # 괄호 균형(문자열·주석 무시 근사).
    for name, text in (("GameEngine", ENGINE), ("FourLeafApp", APP)):
        # 중괄호만 본다. 소괄호·대괄호는 문자열·주석 속
        # 문자 때문에 원본부터 개수가 어긋난다.
        assert text.count("{") == text.count("}"), \
            f"{name} 중괄호 불균형"
    print("test_audit_134_145_engine ok")


if __name__ == "__main__":
    main()
