#!/usr/bin/env python3
"""225~236회차 자원/pack 갈래 적용 확인.

자원 항목 52건(225~231회차 각 7건, 232회차 2건,
233회차 1건)이 전부 pack 맞바꾸기 정체성 누락이다.
225~232회차 오브젝트 OBS·지형 배경 BG·Setup 쌍은
REQUIRED_IDENTITIES 크기·CRC32 고정으로 막고,
233회차 정체성 검사가 없던 범주(CHR·CRD·CardData·
CHM2X·IMG·SND·SND3) 잔여 288항목은 범주 단위 목록
OPTIONAL_CATEGORY_IDENTITIES로 있는 항목만 대조해
구 pak 폴백(없는 항목 허용)을 깨지 않는다.
dice.pak 자체는 바꾸지 않았고 도구 검증만 강화했다.
dice.pak이 없는 CI에서는 pak 의존 부분을 건너뛴다.
"""
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from pack_dice import (  # noqa: E402
    OPTIONAL_CATEGORY_IDENTITIES, REQUIRED_IDENTITIES,
    read_4lpk, validate_optional_category_identities,
    validate_required_items)

REPO = HERE.parent

# (회차-번호, 맞바꿀 항목 쌍)
SWAP_CASES = [
    ("225-9", (("OBS/1108.obs", "OBS/1109.obs"),)),
    ("225-10", (("OBS/1110.obs", "OBS/1111.obs"),)),
    ("225-11", (("OBS/1112.obs", "OBS/1113.obs"),)),
    ("225-12", (("OBS/1114.obs", "OBS/1117.obs"),)),
    ("225-13", (("OBS/1118.obs", "OBS/1119.obs"),)),
    ("225-14", (("OBS/1121.obs", "OBS/1127.obs"),)),
    ("225-15", (("OBS/1124.obs", "OBS/1125.obs"),)),
    ("226-9", (("OBS/1128.obs", "OBS/1135.obs"),)),
    ("226-10", (("OBS/1130.obs", "OBS/1131.obs"),)),
    ("226-11", (("OBS/1133.obs", "OBS/1134.obs"),)),
    ("226-12", (("OBS/1136.obs", "OBS/1137.obs"),)),
    ("226-13", (("OBS/1138.obs", "OBS/1139.obs"),)),
    ("226-14", (("OBS/1140.obs", "OBS/1141.obs"),)),
    ("226-15", (("OBS/1142.obs", "OBS/1143.obs"),)),
    ("227-9", (("OBS/1144.obs", "OBS/1145.obs"),)),
    ("227-10", (("OBS/1146.obs", "OBS/1147.obs"),)),
    ("227-11", (("OBS/1148.obs", "OBS/1149.obs"),)),
    ("227-12", (("OBS/1150.obs", "OBS/1151.obs"),)),
    ("227-13", (("OBS/1152.obs", "OBS/1153.obs"),)),
    ("227-14", (("OBS/1154.obs", "OBS/1155.obs"),)),
    ("227-15", (("OBS/1158.obs", "OBS/1159.obs"),)),
    ("228-9", (("OBS/1160.obs", "OBS/1161.obs"),)),
    ("228-10", (("OBS/1162.obs", "OBS/1163.obs"),)),
    ("228-11", (("OBS/1164.obs", "OBS/1165.obs"),)),
    ("228-12", (("OBS/1166.obs", "OBS/1167.obs"),)),
    ("228-13", (("OBS/1169.obs", "OBS/1170.obs"),)),
    ("228-14", (("OBS/1171.obs", "OBS/1172.obs"),)),
    ("228-15", (("OBS/1173.obs", "OBS/1174.obs"),)),
    ("229-9", (("OBS/1175.obs", "OBS/1176.obs"),)),
    ("229-10", (("OBS/1177.obs", "OBS/1178.obs"),)),
    ("229-11", (("OBS/1179.obs", "OBS/1180.obs"),)),
    ("229-12", (("OBS/1181.obs", "OBS/1182.obs"),)),
    ("229-13", (("OBS/1183.obs", "OBS/1184.obs"),)),
    ("229-14", (("OBS/1185.obs", "OBS/1186.obs"),)),
    ("229-15", (("OBS/1189.obs", "OBS/1190.obs"),)),
    ("230-9", (("OBS/1191.obs", "OBS/1192.obs"),)),
    ("230-10", (("OBS/1195.obs", "OBS/1196.obs"),)),
    ("230-11", (("OBS/1197.obs", "OBS/1198.obs"),)),
    ("230-12", (("BG/cave.jpg", "BG/cliff.jpg"),)),
    ("230-13", (("BG/forest.jpg", "BG/ice.jpg"),)),
    ("230-14", (("BG/village.jpg", "BG/ice.jpg"),)),
    ("230-15", (("Setup/Btn.gif", "Setup/Btn2.gif"),)),
    ("231-9", (("BG/cave.jpg", "BG/forest.jpg"),)),
    ("231-10", (("BG/cave.jpg", "BG/ice.jpg"),)),
    ("231-11", (("BG/cave.jpg", "BG/village.jpg"),)),
    ("231-12", (("BG/cliff.jpg", "BG/ice.jpg"),)),
    ("231-13", (("BG/cliff.jpg", "BG/village.jpg"),)),
    ("231-14", (("BG/forest.jpg", "BG/village.jpg"),)),
    ("231-15", (("Setup/Btn.gif", "Setup/ScrollBar.GIF"),)),
    ("232-2", (("BG/cliff.jpg", "BG/forest.jpg"),)),
    ("232-3", (("Setup/Btn2.gif", "Setup/ScrollBar.GIF"),)),
    # 233-4는 범주마다 첫 쌍을 한 항목에 묶은 건이라
    # 쌍 7개를 각각 따로 맞바꿔 거부되는지 본다.
    ("233-4", (("CHR/0043.chr", "CHR/0044.chr"),
               ("CRD/0010.crd", "CRD/0011.crd"),
               ("CardData/chm_101.gif",
                "CardData/chm_102.gif"),
               ("CHM2X/chm_1.png", "CHM2X/chm_135.png"),
               ("IMG/avatar2.spr", "IMG/roll.spr"),
               ("SND/0000.snd", "SND/0059.snd"),
               ("SND3/2187.snd", "SND3/2188.snd"))),
]

CATEGORY_COUNTS = {"CHR/": 117, "CRD/": 21,
                   "CardData/": 71, "CHM2X/": 3,
                   "IMG/": 7, "SND/": 56, "SND3/": 13}


def pak_items():
    for cand in (REPO / "dice.pak", REPO.parent / "dice.pak",
                 Path.home()
                 / "workspace/games/4leaf/dice.pak"):
        if cand.exists():
            return read_4lpk(cand)
    return None


def category_entries():
    return {prefix + suffix
            for prefix, table
            in OPTIONAL_CATEGORY_IDENTITIES.items()
            for suffix in table}


def test_source():
    assert len(SWAP_CASES) == 52, len(SWAP_CASES)
    labels = [label for label, _ in SWAP_CASES]
    assert len(set(labels)) == 52
    for round_no in range(225, 232):
        got = [label for label in labels
               if label.startswith(f"{round_no}-")]
        assert got == [f"{round_no}-{n}"
                       for n in range(9, 16)], got
    assert [label for label in labels
            if label.startswith("232-")] == ["232-2", "232-3"]
    assert [label for label in labels
            if label.startswith("233-")] == ["233-4"]
    # 225~232회차 51건·84항목은 필수 정체성 표에 있다.
    required_entries = {
        entry for label, pairs in SWAP_CASES
        if not label.startswith("233-")
        for pair in pairs for entry in pair}
    assert len(required_entries) == 84, len(required_entries)
    missing = required_entries - set(REQUIRED_IDENTITIES)
    assert not missing, sorted(missing)
    # 233회차 범주 잔여 288항목은 범주 목록에 있고,
    # 필수 표와 겹치지 않으며 커스텀 CHR(의미 필드
    # 고정)은 바이트 표에 넣지 않았다.
    counts = {prefix: len(table) for prefix, table
              in OPTIONAL_CATEGORY_IDENTITIES.items()}
    assert counts == CATEGORY_COUNTS, counts
    entries = category_entries()
    assert len(entries) == 288, len(entries)
    assert not entries & set(REQUIRED_IDENTITIES)
    for custom in (507, 509, 510, 512, 514):
        assert f"CHR/{custom:04d}.chr" not in entries
    pairs_233 = dict(SWAP_CASES)["233-4"]
    assert len(pairs_233) == 7
    for pair in pairs_233:
        for entry in pair:
            assert entry in entries, entry


def test_fallback(items):
    # 없는 항목은 허용한다(구 pak 폴백). 범주 전체가
    # 없어도, 일부만 있어도 이 검사 자체는 통과한다.
    validate_optional_category_identities({})
    if items is not None:
        validate_optional_category_identities({
            name: data for name, data in items.items()
            if not name.startswith(
                ("CHR/", "CHM2X/", "SND3/"))})
        subset = dict(items)
        del subset["CHR/0043.chr"]
        validate_optional_category_identities(subset)


def test_pak(items):
    if items is None:
        print("dice.pak 없음: pak 의존 검사 건너뜀")
        return
    assert len(items) == 1117, len(items)
    validate_required_items(items)
    rejected = 0
    for label, pairs in SWAP_CASES:
        for first, second in pairs:
            assert items[first] != items[second], label
            copied = dict(items)
            copied[first], copied[second] = \
                items[second], items[first]
            try:
                validate_required_items(copied)
            except AssertionError:
                rejected += 1
                continue
            raise AssertionError(
                f"{label} 맞바꾸기를 거부해야 함: "
                f"{first} <-> {second}")
    assert rejected == 58, rejected
    # 233회차 넓힌 범위: 범주 목록의 모든 항목을 같은
    # 범주 다음 항목과 맞바꿔도 거부돼야 한다.
    for prefix, table in \
            OPTIONAL_CATEGORY_IDENTITIES.items():
        names = [prefix + suffix for suffix in table]
        for first, second in zip(
                names, names[1:] + names[:1]):
            if items[first] == items[second]:
                continue
            try:
                validate_optional_category_identities(
                    {first: items[second],
                     second: items[first]})
            except AssertionError:
                continue
            raise AssertionError(
                f"범주 맞바꾸기를 거부해야 함: "
                f"{first} <-> {second}")


def main():
    test_source()
    items = pak_items()
    test_fallback(items)
    test_pak(items)
    print("test_audit_225_236_resources OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
