#!/usr/bin/env python3
"""201~212회차 자원/도구/문서/사운드 적용 확인.

회차마다 7건씩 총 84건 전부 pack 맞바꾸기 정체성
누락이다. 아바타 SAva·스크롤 버튼·초상 gif/2배본
쌍·속성 행 2배본·타일 2배본·카드 2배본 frame 쌍·
보존 Dialog·효과음 SND2·오브젝트 OBS2/OBS3·초상
2배본을 서로 바꿔도 형식 검사를 통과하던 것을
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

# (회차-번호, 맞바꿀 항목 쌍들). 초상·카드처럼
# gif/2배본·frame0/frame1을 함께 바꾸는 건은 쌍이
# 두 개다.
SWAP_CASES = [
    ("201-9", (("Registry/SAva02.gif", "Registry/SAva03.gif"),)),
    ("201-10", (("Gif/D1ScrollUp.gif", "Gif/D1ScrollDown.gif"),)),
    ("201-11", (("CardData/chm_5.gif", "CardData/chm_6.gif"), ("CHM2X/chm_5.png", "CHM2X/chm_6.png"),)),
    ("201-12", (("ATTR2X/Attribute_row2.png", "ATTR2X/Attribute_row3.png"),)),
    ("201-13", (("TIS2X/0006.png", "TIS2X/0007.png"),)),
    ("201-14", (("CRD2X/0010_frame0.png", "CRD2X/0011_frame0.png"), ("CRD2X/0010_frame1.png", "CRD2X/0011_frame1.png"),)),
    ("201-15", (("Dialog/CDeco.gif", "Dialog/CEdit.gif"),)),
    ("202-9", (("Registry/SAva04.gif", "Registry/SAva05.gif"),)),
    ("202-10", (("ATTR2X/attribute1_row0.png", "ATTR2X/attribute1_row1.png"),)),
    ("202-11", (("TIS2X/0008.png", "TIS2X/0009.png"),)),
    ("202-12", (("CRD2X/0012_frame0.png", "CRD2X/0013_frame0.png"), ("CRD2X/0012_frame1.png", "CRD2X/0013_frame1.png"),)),
    ("202-13", (("CardData/chm_7.gif", "CardData/chm_8.gif"), ("CHM2X/chm_7.png", "CHM2X/chm_8.png"),)),
    ("202-14", (("SND2/2177.snd", "SND2/2178.snd"),)),
    ("202-15", (("OBS3/1254.obs", "OBS3/1255.obs"),)),
    ("203-9", (("TIS2X/0010.png", "TIS2X/0011.png"),)),
    ("203-10", (("CRD2X/0014_frame0.png", "CRD2X/0015_frame0.png"), ("CRD2X/0014_frame1.png", "CRD2X/0015_frame1.png"),)),
    ("203-11", (("CardData/chm_9.gif", "CardData/chm_10.gif"), ("CHM2X/chm_9.png", "CHM2X/chm_10.png"),)),
    ("203-12", (("SND2/2180.snd", "SND2/2181.snd"),)),
    ("203-13", (("OBS3/1256.obs", "OBS3/1257.obs"),)),
    ("203-14", (("ATTR2X/attribute1_row2.png", "ATTR2X/attribute1_row3.png"),)),
    ("203-15", (("ATTR2X/Attribute_row0.png", "ATTR2X/Attribute_row1.png"),)),
    ("204-9", (("TIS2X/0012.png", "TIS2X/0013.png"),)),
    ("204-10", (("CRD2X/0016_frame0.png", "CRD2X/0017_frame0.png"), ("CRD2X/0016_frame1.png", "CRD2X/0017_frame1.png"),)),
    ("204-11", (("CardData/chm_11.gif", "CardData/chm_12.gif"), ("CHM2X/chm_11.png", "CHM2X/chm_12.png"),)),
    ("204-12", (("SND2/2182.snd", "SND2/2183.snd"),)),
    ("204-13", (("OBS3/1258.obs", "OBS3/1259.obs"),)),
    ("204-14", (("OBS2/1251.obs", "OBS2/1253.obs"),)),
    ("204-15", (("TIS2X/0014.png", "TIS2X/0015.png"),)),
    ("205-9", (("TIS2X/0016.png", "TIS2X/0017.png"),)),
    ("205-10", (("CRD2X/0026_frame0.png", "CRD2X/0028_frame0.png"), ("CRD2X/0026_frame1.png", "CRD2X/0028_frame1.png"),)),
    ("205-11", (("CardData/chm_13.gif", "CardData/chm_14.gif"), ("CHM2X/chm_13.png", "CHM2X/chm_14.png"),)),
    ("205-12", (("SND2/2184.snd", "SND2/2185.snd"),)),
    ("205-13", (("OBS3/1260.obs", "OBS3/1261.obs"),)),
    ("205-14", (("OBS2/1250.obs", "OBS2/1251.obs"),)),
    ("205-15", (("Registry/SAva84.gif", "Registry/SAva85.gif"),)),
    ("206-9", (("TIS2X/0018.png", "TIS2X/0019.png"),)),
    ("206-10", (("CRD2X/0030_frame0.png", "CRD2X/0031_frame0.png"), ("CRD2X/0030_frame1.png", "CRD2X/0031_frame1.png"),)),
    ("206-11", (("CardData/chm_15.gif", "CardData/chm_16.gif"), ("CHM2X/chm_15.png", "CHM2X/chm_16.png"),)),
    ("206-12", (("SND2/2186.snd", "SND2/2187.snd"),)),
    ("206-13", (("OBS3/1262.obs", "OBS3/1263.obs"),)),
    ("206-14", (("OBS2/1248.obs", "OBS2/1249.obs"),)),
    ("206-15", (("TIS2X/0020.png", "TIS2X/0021.png"),)),
    ("207-9", (("TIS2X/0022.png", "TIS2X/0023.png"),)),
    ("207-10", (("CRD2X/0032_frame0.png", "CRD2X/0033_frame0.png"), ("CRD2X/0032_frame1.png", "CRD2X/0033_frame1.png"),)),
    ("207-11", (("CardData/chm_17.gif", "CardData/chm_18.gif"), ("CHM2X/chm_17.png", "CHM2X/chm_18.png"),)),
    ("207-12", (("SND2/2190.snd", "SND2/2191.snd"),)),
    ("207-13", (("OBS3/1264.obs", "OBS3/1265.obs"),)),
    ("207-14", (("OBS2/1246.obs", "OBS2/1247.obs"),)),
    ("207-15", (("TIS2X/0024.png", "TIS2X/0025.png"),)),
    ("208-9", (("TIS2X/0026.png", "TIS2X/0027.png"),)),
    ("208-10", (("CRD2X/0034_frame0.png", "CRD2X/0035_frame0.png"), ("CRD2X/0034_frame1.png", "CRD2X/0035_frame1.png"),)),
    ("208-11", (("CardData/chm_19.gif", "CardData/chm_20.gif"), ("CHM2X/chm_19.png", "CHM2X/chm_20.png"),)),
    ("208-12", (("SND2/2192.snd", "SND2/2193.snd"),)),
    ("208-13", (("OBS3/1266.obs", "OBS3/1267.obs"),)),
    ("208-14", (("OBS2/1244.obs", "OBS2/1245.obs"),)),
    ("208-15", (("TIS2X/0030.png", "TIS2X/0031.png"),)),
    ("209-9", (("TIS2X/0041.png", "TIS2X/0043.png"),)),
    ("209-10", (("CRD2X/0038_frame0.png", "CRD2X/0039_frame0.png"), ("CRD2X/0038_frame1.png", "CRD2X/0039_frame1.png"),)),
    ("209-11", (("CardData/chm_21.gif", "CardData/chm_22.gif"), ("CHM2X/chm_21.png", "CHM2X/chm_22.png"),)),
    ("209-12", (("SND2/2194.snd", "SND2/2195.snd"),)),
    ("209-13", (("OBS3/1268.obs", "OBS3/1269.obs"),)),
    ("209-14", (("OBS2/1242.obs", "OBS2/1243.obs"),)),
    ("209-15", (("Registry/SAva85.gif", "Registry/SAva86.gif"),)),
    ("210-9", (("TIS2X/0035.png", "TIS2X/0046.png"),)),
    ("210-10", (("CRD2X/0028_frame0.png", "CRD2X/0029_frame0.png"), ("CRD2X/0028_frame1.png", "CRD2X/0029_frame1.png"),)),
    ("210-11", (("CardData/chm_23.gif", "CardData/chm_24.gif"), ("CHM2X/chm_23.png", "CHM2X/chm_24.png"),)),
    ("210-12", (("SND2/2188.snd", "SND2/2190.snd"),)),
    ("210-13", (("OBS3/1270.obs", "OBS3/1271.obs"),)),
    ("210-14", (("OBS2/1240.obs", "OBS2/1241.obs"),)),
    ("210-15", (("OBS3/1272.obs", "OBS3/1273.obs"),)),
    ("211-9", (("TIS2X/0012.png", "TIS2X/0014.png"),)),
    ("211-10", (("CRD2X/0040_frame0.png", "CRD2X/0010_frame0.png"), ("CRD2X/0040_frame1.png", "CRD2X/0010_frame1.png"),)),
    ("211-11", (("CardData/chm_25.gif", "CardData/chm_26.gif"), ("CHM2X/chm_25.png", "CHM2X/chm_26.png"),)),
    ("211-12", (("OBS3/1274.obs", "OBS3/1275.obs"),)),
    ("211-13", (("OBS2/1230.obs", "OBS2/1231.obs"),)),
    ("211-14", (("Registry/SAva03.gif", "Registry/SAva04.gif"),)),
    ("211-15", (("OBS2/1232.obs", "OBS2/1233.obs"),)),
    ("212-9", (("OBS2/1199.obs", "OBS2/1200.obs"),)),
    ("212-10", (("OBS2/1201.obs", "OBS2/1202.obs"),)),
    ("212-11", (("OBS2/1203.obs", "OBS2/1204.obs"),)),
    ("212-12", (("OBS2/1205.obs", "OBS2/1206.obs"),)),
    ("212-13", (("CHM2X/chm_27.png", "CHM2X/chm_28.png"),)),
    ("212-14", (("CHM2X/chm_29.png", "CHM2X/chm_30.png"),)),
    ("212-15", (("CHM2X/chm_31.png", "CHM2X/chm_32.png"),)),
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
    for round_no in range(201, 213):
        got = [label for label in labels
               if label.startswith(f"{round_no}-")]
        assert got == [f"{round_no}-{n}"
                       for n in range(9, 16)], got
    entries = {entry for _, pairs in SWAP_CASES
               for pair in pairs for entry in pair}
    assert len(entries) == 201, len(entries)
    # 84건 전부 정체성 표에 고정돼 있어야 한다.
    missing = entries - set(REQUIRED_IDENTITIES)
    assert not missing, sorted(missing)
    workflow = (REPO / ".github/workflows/build.yml") \
        .read_text(encoding="utf-8")
    assert "python/test_audit_201_212_resources.py" \
        in workflow


def test_pak(items):
    if items is None:
        print("dice.pak 없음: pak 의존 검사 건너뜀")
        return
    assert len(items) == 1099, len(items)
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
    print("test_audit_201_212_resources OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
