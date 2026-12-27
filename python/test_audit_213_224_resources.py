#!/usr/bin/env python3
"""213~224회차 자원/도구/문서/사운드 적용 확인.

회차마다 7건씩 총 84건 전부 pack 맞바꾸기 정체성
누락이다. 오브젝트 OBS/OBS2/OBS3와 초상 2배본
CHM2X 쌍을 서로 바꿔도 형식 검사를 통과하던 것을
REQUIRED_IDENTITIES 크기·CRC32 고정으로 막는다.
dice.pak 자체는 바꾸지 않았고 도구 검증만 강화했다.
dice.pak이 없는 CI에서는 pak 의존 부분을 건너뛴다.
"""
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from pack_dice import (  # noqa: E402
    REQUIRED_IDENTITIES, read_4lpk,
    validate_required_items)

REPO = HERE.parent

# (회차-번호, 맞바꿀 항목 쌍)
SWAP_CASES = [
    ("213-9", (("OBS2/1207.obs", "OBS2/1208.obs"),)),
    ("213-10", (("OBS2/1209.obs", "OBS2/1210.obs"),)),
    ("213-11", (("OBS2/1211.obs", "OBS2/1212.obs"),)),
    ("213-12", (("OBS2/1213.obs", "OBS2/1214.obs"),)),
    ("213-13", (("CHM2X/chm_33.png", "CHM2X/chm_34.png"),)),
    ("213-14", (("CHM2X/chm_35.png", "CHM2X/chm_36.png"),)),
    ("213-15", (("CHM2X/chm_37.png", "CHM2X/chm_38.png"),)),
    ("214-9", (("OBS2/1215.obs", "OBS2/1216.obs"),)),
    ("214-10", (("OBS2/1217.obs", "OBS2/1218.obs"),)),
    ("214-11", (("OBS2/1219.obs", "OBS2/1220.obs"),)),
    ("214-12", (("OBS2/1225.obs", "OBS2/1226.obs"),)),
    ("214-13", (("CHM2X/chm_39.png", "CHM2X/chm_40.png"),)),
    ("214-14", (("CHM2X/chm_41.png", "CHM2X/chm_42.png"),)),
    ("214-15", (("CHM2X/chm_43.png", "CHM2X/chm_44.png"),)),
    ("215-9", (("OBS2/1227.obs", "OBS2/1228.obs"),)),
    ("215-10", (("OBS2/1234.obs", "OBS2/1235.obs"),)),
    ("215-11", (("OBS2/1236.obs", "OBS2/1237.obs"),)),
    ("215-12", (("OBS2/1238.obs", "OBS2/1239.obs"),)),
    ("215-13", (("CHM2X/chm_45.png", "CHM2X/chm_46.png"),)),
    ("215-14", (("CHM2X/chm_47.png", "CHM2X/chm_48.png"),)),
    ("215-15", (("CHM2X/chm_49.png", "CHM2X/chm_50.png"),)),
    ("216-9", (("CHM2X/chm_51.png", "CHM2X/chm_52.png"),)),
    ("216-10", (("CHM2X/chm_53.png", "CHM2X/chm_54.png"),)),
    ("216-11", (("CHM2X/chm_55.png", "CHM2X/chm_56.png"),)),
    ("216-12", (("CHM2X/chm_57.png", "CHM2X/chm_58.png"),)),
    ("216-13", (("CHM2X/chm_59.png", "CHM2X/chm_60.png"),)),
    ("216-14", (("CHM2X/chm_61.png", "CHM2X/chm_62.png"),)),
    ("216-15", (("CHM2X/chm_63.png", "CHM2X/chm_101.png"),)),
    ("217-9", (("CHM2X/chm_102.png", "CHM2X/chm_103.png"),)),
    ("217-10", (("CHM2X/chm_104.png", "CHM2X/chm_105.png"),)),
    ("217-11", (("CHM2X/chm_106.png", "CHM2X/chm_107.png"),)),
    ("217-12", (("CHM2X/chm_108.png", "CHM2X/chm_109.png"),)),
    ("217-13", (("CHM2X/chm_110.png", "CHM2X/chm_111.png"),)),
    ("217-14", (("CHM2X/chm_112.png", "CHM2X/chm_113.png"),)),
    ("217-15", (("CHM2X/chm_114.png", "CHM2X/chm_115.png"),)),
    ("218-9", (("CHM2X/chm_116.png", "CHM2X/chm_117.png"),)),
    ("218-10", (("CHM2X/chm_118.png", "CHM2X/chm_119.png"),)),
    ("218-11", (("CHM2X/chm_120.png", "CHM2X/chm_121.png"),)),
    ("218-12", (("CHM2X/chm_122.png", "CHM2X/chm_123.png"),)),
    ("218-13", (("CHM2X/chm_125.png", "CHM2X/chm_126.png"),)),
    ("218-14", (("CHM2X/chm_127.png", "CHM2X/chm_128.png"),)),
    ("218-15", (("CHM2X/chm_129.png", "CHM2X/chm_130.png"),)),
    ("219-9", (("CHM2X/chm_131.png", "CHM2X/chm_132.png"),)),
    ("219-10", (("CHM2X/chm_133.png", "CHM2X/chm_134.png"),)),
    ("219-11", (("OBS3/1133.obs", "OBS3/1134.obs"),)),
    ("219-12", (("OBS/1027.obs", "OBS/1028.obs"),)),
    ("219-13", (("OBS/1029.obs", "OBS/1030.obs"),)),
    ("219-14", (("OBS/1031.obs", "OBS/1032.obs"),)),
    ("219-15", (("OBS/1033.obs", "OBS/1034.obs"),)),
    ("220-9", (("OBS/1035.obs", "OBS/1036.obs"),)),
    ("220-10", (("OBS/1037.obs", "OBS/1038.obs"),)),
    ("220-11", (("OBS/1039.obs", "OBS/1040.obs"),)),
    ("220-12", (("OBS/1041.obs", "OBS/1042.obs"),)),
    ("220-13", (("OBS/1043.obs", "OBS/1044.obs"),)),
    ("220-14", (("OBS/1045.obs", "OBS/1046.obs"),)),
    ("220-15", (("OBS/1047.obs", "OBS/1048.obs"),)),
    ("221-9", (("OBS/1049.obs", "OBS/1050.obs"),)),
    ("221-10", (("OBS/1051.obs", "OBS/1052.obs"),)),
    ("221-11", (("OBS/1053.obs", "OBS/1054.obs"),)),
    ("221-12", (("OBS/1055.obs", "OBS/1056.obs"),)),
    ("221-13", (("OBS/1057.obs", "OBS/1058.obs"),)),
    ("221-14", (("OBS/1059.obs", "OBS/1060.obs"),)),
    ("221-15", (("OBS/1061.obs", "OBS/1062.obs"),)),
    ("222-9", (("OBS/1063.obs", "OBS/1064.obs"),)),
    ("222-10", (("OBS/1065.obs", "OBS/1066.obs"),)),
    ("222-11", (("OBS/1067.obs", "OBS/1068.obs"),)),
    ("222-12", (("OBS/1069.obs", "OBS/1070.obs"),)),
    ("222-13", (("OBS/1071.obs", "OBS/1072.obs"),)),
    ("222-14", (("OBS/1073.obs", "OBS/1074.obs"),)),
    ("222-15", (("OBS/1075.obs", "OBS/1076.obs"),)),
    ("223-9", (("OBS/1077.obs", "OBS/1078.obs"),)),
    ("223-10", (("OBS/1079.obs", "OBS/1080.obs"),)),
    ("223-11", (("OBS/1081.obs", "OBS/1082.obs"),)),
    ("223-12", (("OBS/1085.obs", "OBS/1086.obs"),)),
    ("223-13", (("OBS/1087.obs", "OBS/1088.obs"),)),
    ("223-14", (("OBS/1089.obs", "OBS/1090.obs"),)),
    ("223-15", (("OBS/1092.obs", "OBS/1093.obs"),)),
    ("224-9", (("OBS/1094.obs", "OBS/1095.obs"),)),
    ("224-10", (("OBS/1096.obs", "OBS/1097.obs"),)),
    ("224-11", (("OBS/1098.obs", "OBS/1099.obs"),)),
    ("224-12", (("OBS/1100.obs", "OBS/1101.obs"),)),
    ("224-13", (("OBS/1102.obs", "OBS/1103.obs"),)),
    ("224-14", (("OBS/1104.obs", "OBS/1105.obs"),)),
    ("224-15", (("OBS/1106.obs", "OBS/1107.obs"),)),
]


def pak_items():
    for cand in (REPO / "dice.pak", REPO.parent / "dice.pak",
                 Path.home()
                 / "workspace/games/4leaf/dice.pak"):
        if cand.exists():
            return read_4lpk(cand)
    return None


def test_source():
    assert len(SWAP_CASES) == 84, len(SWAP_CASES)
    labels = [label for label, _ in SWAP_CASES]
    assert len(set(labels)) == 84
    # 회차마다 9~15번 7건씩인지 확인한다.
    for round_no in range(213, 225):
        got = [label for label in labels
               if label.startswith(f"{round_no}-")]
        assert got == [f"{round_no}-{n}"
                       for n in range(9, 16)], got
    entries = {entry for _, pairs in SWAP_CASES
               for pair in pairs for entry in pair}
    assert len(entries) == 168, len(entries)
    # 84건 전부 정체성 표에 고정돼 있어야 한다.
    missing = entries - set(REQUIRED_IDENTITIES)
    assert not missing, sorted(missing)
    workflow = (REPO / ".github/workflows/build.yml") \
        .read_text(encoding="utf-8")
    assert "python/test_audit_213_224_resources.py" \
        in workflow


def test_pak(items):
    if items is None:
        print("dice.pak 없음: pak 의존 검사 건너뜀")
        return
    assert len(items) == 1101, len(items)
    validate_required_items(items)
    for label, pairs in SWAP_CASES:
        copied = dict(items)
        for first, second in pairs:
            assert items[first] != items[second], label
            copied[first], copied[second] = \
                items[second], items[first]
        try:
            validate_required_items(copied)
        except AssertionError:
            continue
        raise AssertionError(
            f"{label} 맞바꾸기를 거부해야 함: {pairs}")


def main():
    test_source()
    test_pak(pak_items())
    print("test_audit_213_224_resources OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
