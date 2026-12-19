#!/usr/bin/env python3
"""합류 판정 시나리오 검증.

GameEngine.swift의 합류 규칙(이동 중 지나가는 모든 칸에서 판정,
최대 3명, 합류해도 남은 이동 계속, 후진 경로에서도 판정)을
선형 경로 모델로 미러링해 시나리오를 확인한다.
게임 데이터는 포함하지 않는다.
"""

MAX_PARTY = 3


class Unit:
    def __init__(self, members, pos):
        self.members = list(members)
        self.pos = pos
        self.history = [pos]


class Player:
    def __init__(self, units):
        self.units = units
        self.active = 0
        self.log = []

    @property
    def unit(self):
        return self.units[self.active]

    def merge(self):
        index = 0
        while index < len(self.units):
            active = self.active
            other = self.units[index]
            if (index != active and other.pos == self.unit.pos
                    and len(self.unit.members) + len(other.members) <= MAX_PARTY):
                self.unit.members.extend(other.members)
                del self.units[index]
                if index < active:
                    self.active = active - 1
                self.log.append(f"합류 {self.unit.members}")
            else:
                index += 1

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
    check("통과 합류", p.unit.members == ["A", "B"])
    check("합류 후 남은 이동 계속", p.unit.pos == 4)
    check("합류 로그", p.log == ["합류 ['A', 'B']"])

    # 2) 착지 칸 합류도 그대로 동작한다.
    p = Player([Unit(["A"], 0), Unit(["B"], 3)])
    p.move_steps(3)
    check("착지 합류", p.unit.members == ["A", "B"] and p.unit.pos == 3)

    # 3) 합쳐서 3명을 넘으면 합류하지 않고 지나간다.
    p = Player([Unit(["A", "B"], 0), Unit(["C", "D"], 2)])
    p.move_steps(4)
    check("3명 초과 시 미합류", len(p.units) == 2 and p.unit.pos == 4)

    # 4) 같은 칸 아군 여럿은 3명까지 순서대로 합류한다.
    p = Player([Unit(["A"], 0), Unit(["B"], 2), Unit(["C"], 2), Unit(["D"], 2)])
    p.move_steps(2)
    check("다중 합류 최대 3명",
          p.unit.members == ["A", "B", "C"] and len(p.units) == 2)

    # 5) 후진 경로에서 지나가는 칸의 아군과도 합류한다.
    p = Player([Unit(["A"], 0), Unit(["B"], 3)])
    p.unit.pos = 5
    p.unit.history = [0, 1, 2, 3, 4, 5]
    p.retreat(4)
    check("후진 통과 합류", p.unit.members == ["A", "B"] and p.unit.pos == 1)

    # 6) 합류한 파티가 다시 아군을 만나면 3명까지 이어서 합류한다.
    p = Player([Unit(["A"], 0), Unit(["B"], 1), Unit(["C"], 3)])
    p.move_steps(5)
    check("연쇄 합류", p.unit.members == ["A", "B", "C"] and p.unit.pos == 5)

    print("전부 통과")


if __name__ == "__main__":
    main()
