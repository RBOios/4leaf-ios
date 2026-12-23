#!/usr/bin/env python3
"""합류 판정 시나리오 검증.

GameEngine.swift의 합류 규칙(이동 중 지나가는 모든 칸에서 합류
여부를 묻고, 거절하면 같은 이동에서 다시 묻지 않으며, 최대 3명,
합류해도 남은 이동 계속, 후진 경로에서도 판정, 단 시작 지점에서는
전투 패배 후퇴로 되돌아와도 합류하지 않음)을
선형 경로 모델로 미러링해 시나리오를 확인한다.
게임 데이터는 포함하지 않는다.
"""

from pathlib import Path

MAX_PARTY = 3
START_POS = 0


class Unit:
    next_id = 0

    def __init__(self, members, pos):
        self.id = Unit.next_id
        Unit.next_id += 1
        self.members = list(members)
        self.pos = pos
        self.history = [pos]


class Player:
    def __init__(self, units, choices=None):
        self.units = units
        self.active = 0
        self.log = []
        self.choices = list(choices or [])  # 합류 프롬프트 응답 큐
        self.prompts = 0
        self.declined = set()  # 이번 이동에서 거절한 (활성, 후보) 쌍

    @property
    def unit(self):
        return self.units[self.active]

    def merge(self):
        # 시작 지점에서는 어느 경로로 도착해도 합류하지 않는다.
        if self.unit.pos == START_POS:
            return
        # 후보를 한 명씩 묻는다. 응답이 없으면 합류로 본다.
        while True:
            active = self.active
            candidate = None
            for index, other in enumerate(self.units):
                if (index != active and other.pos == self.unit.pos
                        and len(self.unit.members) + len(other.members) <= MAX_PARTY
                        and (self.unit.id, other.id) not in self.declined):
                    candidate = index
                    break
            if candidate is None:
                return
            self.prompts += 1
            join = self.choices.pop(0) if self.choices else True
            if join:
                # 엔진 순서: 1+1 콤비는 먼저 있던 후보가 앞
                # (공격 위치), 이동해 온 쪽이 뒤(방어 위치).
                # 한쪽이 이미 파티면 기존 파티 순서를 유지하고
                # 단독 멤버를 맨 뒤에 붙인다.
                active_members = self.unit.members
                candidate_members = self.units[candidate].members
                if len(active_members) == 1 and len(candidate_members) == 1:
                    self.unit.members = candidate_members + active_members
                elif len(candidate_members) > 1 and len(active_members) == 1:
                    self.unit.members = candidate_members + active_members
                else:
                    self.unit.members = active_members + candidate_members
                del self.units[candidate]
                if candidate < active:
                    self.active = active - 1
                self.log.append(f"합류 {self.unit.members}")
            else:
                self.declined.add((self.unit.id, self.units[candidate].id))
                self.log.append("합류 거절")

    def move_steps(self, steps):
        for _ in range(steps):
            self.unit.pos += 1
            self.unit.history.append(self.unit.pos)
            self.merge()

    def retreat(self, steps):
        for _ in range(steps):
            if len(self.unit.history) <= 1:
                break
            self.unit.history.pop()
            self.unit.pos = self.unit.history[-1]
            self.merge()


def check(name, condition):
    print(f"{'OK ' if condition else 'FAIL'} {name}")
    assert condition, name


def main():
    # 1) 아군 칸을 지나가면 합류하고 남은 이동을 이어간다.
    p = Player([Unit(["A"], 0), Unit(["B"], 2), Unit(["C"], 9)])
    p.move_steps(4)
    check("통과 합류 선발이 앞", p.unit.members == ["B", "A"])
    check("합류 후 남은 이동 계속", p.unit.pos == 4)
    check("합류 로그", p.log == ["합류 ['B', 'A']"])

    # 2) 착지 칸 합류도 그대로 동작한다.
    p = Player([Unit(["A"], 0), Unit(["B"], 3)])
    p.move_steps(3)
    check("착지 합류 선발이 앞", p.unit.members == ["B", "A"] and p.unit.pos == 3)

    # 3) 합쳐서 3명을 넘으면 합류하지 않고 지나간다.
    p = Player([Unit(["A", "B"], 0), Unit(["C", "D"], 2)])
    p.move_steps(4)
    check("3명 초과 시 미합류", len(p.units) == 2 and p.unit.pos == 4)

    # 4) 같은 칸 아군 여럿은 3명까지 순서대로 합류한다.
    p = Player([Unit(["A"], 0), Unit(["B"], 2), Unit(["C"], 2), Unit(["D"], 2)])
    p.move_steps(2)
    check("다중 합류 최대 3명",
          p.unit.members == ["B", "A", "C"] and len(p.units) == 2)

    # 5) 후진 경로에서 지나가는 칸의 아군과도 합류한다.
    p = Player([Unit(["A"], 0), Unit(["B"], 3)])
    p.unit.pos = 5
    p.unit.history = [0, 1, 2, 3, 4, 5]
    p.retreat(4)
    check("후진 통과 합류", p.unit.members == ["B", "A"] and p.unit.pos == 1)

    # 6) 합류한 파티가 다시 아군을 만나면 3명까지 이어서 합류한다.
    p = Player([Unit(["A"], 0), Unit(["B"], 1), Unit(["C"], 3)])
    p.move_steps(5)
    check("연쇄 합류", p.unit.members == ["B", "A", "C"] and p.unit.pos == 5)

    # 7) 거절하면 따로 행동하고, 같은 이동에서 다시 만나도 묻지 않는다.
    #    B가 있는 칸(2)을 지나갔다가 후진으로 다시 지나가도 프롬프트는 1번.
    p = Player([Unit(["A"], 0), Unit(["B"], 2)], choices=[False])
    p.move_steps(4)
    check("거절 시 미합류", len(p.units) == 2 and p.unit.pos == 4)
    p.retreat(3)  # 4 -> 1, B 칸(2)을 다시 지나감
    check("같은 이동에서 재질문 없음", p.prompts == 1 and len(p.units) == 2)

    # 8) 거절한 상대와 다른 아군은 이어서 묻는다.
    p = Player([Unit(["A"], 0), Unit(["B"], 2), Unit(["C"], 2)],
               choices=[False, True])
    p.move_steps(2)
    check("거절 후 다른 아군 합류",
          p.unit.members == ["C", "A"] and p.prompts == 2)

    # 9) 새 이동(declined 초기화)에서는 다시 묻는다.
    p = Player([Unit(["A"], 0), Unit(["B"], 2)], choices=[False, True])
    p.move_steps(2)
    p.declined = set()
    p.merge()
    check("다음 이동에서 재질문", p.unit.members == ["B", "A"] and p.prompts == 2)

    # 10) 선발이 먼저 나가 있고 후발이 이동해 합류하면
    # 선발이 앞(members[0])에 남는다. 살라딘 선발,
    # 데미안 후발 합류가 이 경우다.
    p = Player([Unit(["데미안"], 0), Unit(["살라딘"], 2)])
    p.move_steps(2)
    check("선발 살라딘이 앞, 후발 데미안이 뒤",
          p.unit.members == ["살라딘", "데미안"])

    # 11) 이미 맺은 파티에 단독 멤버가 합류하면 기존
    # 파티 순서를 유지하고 단독 멤버가 맨 뒤에 붙는다.
    # 이동해 온 단독 멤버와 먼저 있던 단독 멤버 모두 같다.
    p = Player([Unit(["C"], 0), Unit(["A", "B"], 2)])
    p.move_steps(2)
    check("단독이 파티에 합류하면 맨 뒤",
          p.unit.members == ["A", "B", "C"])
    p = Player([Unit(["A", "B"], 0), Unit(["C"], 2)])
    p.move_steps(2)
    check("파티가 단독에 합류해도 단독이 맨 뒤",
          p.unit.members == ["A", "B", "C"])

    # 12) 전투 패배 후퇴로 시작 지점까지 되돌아가도, 그곳에
    # 아군 파티원이 있어도 합류를 묻지 않는다. 시작 지점을
    # 벗어난 칸에서는 기존대로 합류한다.
    p = Player([Unit(["A"], 0), Unit(["B"], 0), Unit(["C"], 3)])
    p.unit.pos = 2
    p.unit.history = [0, 1, 2]
    p.retreat(2)
    check("시작 지점 후퇴 도착 시 미합류",
          p.unit.pos == 0 and p.prompts == 0 and len(p.units) == 3)
    p.move_steps(3)
    check("시작 지점 밖에서는 합류",
          p.unit.members == ["C", "A"] and p.prompts == 1
          and len(p.units) == 2)

    # 13) 합류 연출 표시 스냅샷 회귀 검증.
    # 2026-12-23 실기기 로그: 얀지슈카가 흑태자 칸에
    # 도착해 합류했지만, 행동 전 표시 스냅샷이 그대로라
    # 남은 이동에서 흑태자만 움직이고 얀지슈카는 합류
    # 칸에 남아 다음 행동에야 파티가 함께 움직였다.
    # 합류 이벤트 순간 말 구성만 최종 엔진에 맞춰야 한다.
    here = Path(__file__).resolve().parent
    candidates = [here.parent, here.parents[1] / "repo"]
    repo = next(p for p in candidates
                if (p / "GameEngine.swift").exists())
    engine = (repo / "GameEngine.swift").read_text(
        encoding="utf-8")
    app = (repo / "FourLeafApp.swift").read_text(
        encoding="utf-8")
    check("합류 표시 스냅샷 말 구성 동기화 함수",
          "func presentationSnapshotAfterJoin(" in engine
          and "unit.members = members" in engine)
    check("합류 이벤트에서 표시 스냅샷 갱신",
          "presentation.kind == .join" in app
          and ".presentationSnapshotAfterJoin(final: engine)"
          in app)

    print("전부 통과")


if __name__ == "__main__":
    main()
