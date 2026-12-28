"""dice.pak 북마크 자동 불러오기 정적 검사.

버그: 불러온 뒤 앱을 종료하고 다시 실행하면 이전
dice.pak을 찾지 못했다. 원인은 보안 범위 접근을
끈 뒤에 북마크를 만든 것이었다. 접근이 켜진 동안
북마크를 만들고, 검증 통과한 파일은 앱 안에도
복사해 북마크가 깨져도 복사본으로 열어야 한다.
"""
from pathlib import Path


def _app_source() -> str:
    here = Path(__file__).resolve()
    for candidate in (
        here.parent.parent / "FourLeafApp.swift",
        here.parents[2] / "repo" / "FourLeafApp.swift",
    ):
        if candidate.exists():
            return candidate.read_text(encoding="utf-8")
    raise AssertionError("FourLeafApp.swift를 찾지 못함")


def test_pak_bookmark() -> None:
    src = _app_source()
    # 북마크는 loadArchive 안에서 접근이 켜진 동안 만든다
    load_archive = src.split(
        "private nonisolated static func loadArchive(")[1]
    load_archive = load_archive.split(
        "private nonisolated static func validateEntryContent(")[0]
    assert "startAccessingSecurityScopedResource()" in load_archive
    assert "url.bookmarkData(" in load_archive
    assert "return (archive, maps, bookmark, stagedCopyURL," \
        in load_archive
    # 검증 통과한 파일은 임시 복사본에 쓰고, 세대 검사를
    # 통과한 적용 단계에서만 앱 안 복사본으로 바꾼다.
    # 오래된 불러오기가 복사본을 덮으면 안 된다
    # (182회차 9번).
    assert "cachedPakURL()" in load_archive
    assert "data.write(to: staged, options: .atomic)" \
        in load_archive
    assert "data.write(to: cached, options: .atomic)" \
        not in load_archive
    assert "replaceItemAt(cached," in src
    assert "withItemAt: staged" in src
    assert src.index("guard generation == self.loadGeneration") \
        < src.index("replaceItemAt(cached,")
    # 접근 중에 만든 북마크를 저장한다
    assert "bookmark: loaded.bookmark" in src
    assert "forKey: bookmarkKey" in src
    # saveBookmark도 접근을 켜고 만든다
    save = src.split("private func saveBookmark(url: URL) {")[1]
    save = save.split("private func restoreBookmark() {")[0]
    assert save.index("startAccessingSecurityScopedResource()") \
        < save.index("url.bookmarkData(")
    assert "stopAccessingSecurityScopedResource()" in save
    # 복원 실패 시 앱 안 복사본으로 이어간다
    restore = src.split("private func restoreBookmark() {")[1]
    restore = restore.split("// 플레이어별 구분 색")[0]
    assert "cachedPakURL()" in restore
    assert "load(url: cached," in restore
    assert "fromCachedCopyFallback: true" in restore
    assert "fallbackToCachedCopy: true" in restore
    assert "fallbackToCachedCopy: Bool = false" in src


if __name__ == "__main__":
    test_pak_bookmark()
    print("test_pak_bookmark OK")
