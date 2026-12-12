import Testing
@testable import SulsulCore

@Suite("동기화 차이 보기")
struct SyncDiffTests {
    @Test("diff -u 결과를 서버에만, 이 Mac 에만 있는 줄로 나눈다")
    func parsesUnifiedDiff() {
        let output = """
        == 사전
        --- 서버
        +++ 이 Mac
        @@ -1,3 +1,3 @@
         표기,잘못 받아 적히는 말
        -Claude,클로드
        +Claude,클로드|클라우드
         술술,
        @@ -10,2 +10,3 @@
         꿀딜,
        +--- 밑줄,
        \\ No newline at end of file
        == 다듬기 지시
        같습니다

        """
        let diff = SyncDiff.parse(output)
        #expect(diff.sections.map(\.title) == ["사전", "다듬기 지시"])
        let dictionary = diff.sections[0]
        #expect(dictionary.lines == [
            .init(.same, "표기,잘못 받아 적히는 말"),
            .init(.server, "Claude,클로드"),
            .init(.local, "Claude,클로드|클라우드"),
            .init(.same, "술술,"),
            .init(.gap, "…"),
            .init(.same, "꿀딜,"),
            .init(.local, "--- 밑줄,"),
        ])
        #expect(dictionary.summary == "서버에만 1줄, 이 Mac 에만 2줄")
        #expect(dictionary.differs)
        #expect(!diff.sections[1].differs)
        #expect(diff.sections[1].summary == "같습니다")
        #expect(diff.differs)
    }

    @Test("이 Mac 이 기본 다듬기 지시를 쓰면 서버 것을 모두 서버 줄로 본다")
    func defaultStyle() {
        let output = "== 사전\n같습니다\n== 다듬기 지시\n이 Mac은 기본값을 씁니다. 서버 것:\n존댓말로\n짧게\n\n"
        let diff = SyncDiff.parse(output)
        #expect(!diff.sections[0].differs)
        #expect(diff.sections[1].notes == ["이 Mac 은 기본 다듬기 지시를 씁니다"])
        #expect(diff.sections[1].lines == [.init(.server, "존댓말로"), .init(.server, "짧게")])
        #expect(diff.differs)
    }

    @Test("서버에 아직 없으면 다르다고 본다")
    func serverEmpty() {
        let diff = SyncDiff.parse("== 사전\n서버에 아직 없습니다\n== 다듬기 지시\n서버에 아직 없습니다\n")
        #expect(diff.differs)
        #expect(diff.sections[0].summary == "서버에 아직 없습니다")
    }
}
