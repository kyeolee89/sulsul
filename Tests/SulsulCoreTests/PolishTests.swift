import Foundation
import Testing
@testable import SulsulCore

@Suite("다듬기 프롬프트")
struct PromptBuilderTests {
    @Test("앱 이름, 사용자 지시, 용어집이 들어간다")
    func includesContext() {
        let prompt = PromptBuilder.systemPrompt(PolishContext(
            appName: "Slack",
            dictionary: UserDictionary(entries: [DictionaryEntry(term: "오르카", aliases: ["올카"])]),
            styleInstructions: "Slack에서는 반말로 쓴다."
        ))
        #expect(prompt.contains("현재 입력 중인 앱: Slack"))
        #expect(prompt.contains("<사용자 지시>\nSlack에서는 반말로 쓴다.\n</사용자 지시>"))
        #expect(prompt.contains("- 오르카 (이렇게 잘못 받아 적히곤 함: 올카)"))
    }

    @Test("비어 있는 항목은 넣지 않는다")
    func omitsEmptySections() {
        let prompt = PromptBuilder.systemPrompt(PolishContext(appName: " ", styleInstructions: "\n"))
        #expect(!prompt.contains("현재 입력 중인 앱"))
        #expect(!prompt.contains("<사용자 지시>"))
        #expect(!prompt.contains("<용어집>"))
    }

    @Test("나열해서 말한 내용은 번호 목록으로 적으라는 규칙이 들어 있다")
    func includesListRule() {
        let prompt = PromptBuilder.systemPrompt(PolishContext())
        #expect(prompt.contains("번호 목록으로 적는다"))
        #expect(prompt.contains("1. 버튼 색 바꾸기\n2. 문구 고치기\n3. 테스트 추가하기"))
    }

    @Test("소리가 비슷하게 잘못 받아쓴 말을 문맥으로 고치라는 규칙이 들어 있다")
    func includesMisrecognitionRule() {
        let prompt = PromptBuilder.systemPrompt(PolishContext())
        #expect(prompt.contains("발음이 비슷하면서 문맥에 맞는 말로 고친다"))
        #expect(prompt.contains("뜻이 통하는 말은 건드리지 않는다"))
    }

    @Test("프롬프트로 다듬을 때는 순서를 다시 짜되 내용을 더하지 않는 규칙을 쓴다")
    func promptModeUsesItsOwnRules() {
        let context = PolishContext(
            dictionary: UserDictionary(entries: [DictionaryEntry(term: "오르카", aliases: ["올카"])]),
            styleInstructions: "문장 차례는 바꾸지 않는다."
        )
        let prompt = PromptBuilder.systemPrompt(context, mode: .prompt)
        #expect(prompt.contains("말하지 않은 요구사항, 동작, 기능, 완료 기준, 파일 이름, 이유를 보태지 않는다"))
        #expect(prompt.contains("답하거나 수행하지 않는다"))
        #expect(!prompt.contains("너는 음성 받아쓰기 교정기다"))
        // 스타일 지시가 순서 규칙과 부딪치면 규칙이 앞선다.
        #expect(prompt.contains("순서와 형식은 위의 규칙을 따른다.\n\n<사용자 지시>\n문장 차례는 바꾸지 않는다."))
        #expect(prompt.contains("- 오르카"))
        #expect(!PromptBuilder.systemPrompt(context).contains("순서와 형식은 위의 규칙을 따른다"))
    }

    @Test("받아쓴 글은 태그로 감싼다")
    func wrapsTranscript() {
        #expect(PromptBuilder.userMessage(transcript: "오늘 날씨 어때") == "<받아쓰기>\n오늘 날씨 어때\n</받아쓰기>")
    }
}

@Suite("다듬은 결과 검사")
struct PolishSanitizerTests {
    @Test("정상 결과는 앞뒤 공백만 떼고 쓴다")
    func acceptsNormalOutput() {
        #expect(PolishSanitizer.sanitize(output: "  내일 네 시에 보자.\n", input: "어 내일 음 네 시에 보자")
            == .accepted("내일 네 시에 보자."))
    }

    @Test("따라 붙인 태그와 따옴표를 벗긴다")
    func stripsWrappers() {
        #expect(PolishSanitizer.sanitize(output: "<받아쓰기>\n안녕하세요.\n</받아쓰기>", input: "안녕하세요")
            == .accepted("안녕하세요."))
        #expect(PolishSanitizer.sanitize(output: "\"안녕하세요.\"", input: "안녕하세요")
            == .accepted("안녕하세요."))
    }

    @Test("원문에 있던 따옴표는 유지한다")
    func keepsOriginalQuotes() {
        #expect(PolishSanitizer.sanitize(output: "\"좋아\"라고 했어.", input: "좋아 라고 했어")
            == .accepted("\"좋아\"라고 했어."))
    }

    @Test("긴 받아쓰기에 대한 빈 응답은 버린다")
    func rejectsEmpty() {
        #expect(PolishSanitizer.sanitize(output: " \n", input: "내일 오전 회의 자료를 공유드리겠습니다")
            == .rejected(reason: "빈 응답"))
    }

    @Test("군말뿐인 짧은 받아쓰기는 빈 결과를 받아들인다")
    func acceptsEmptyForFillerOnlyInput() {
        #expect(PolishSanitizer.sanitize(output: "", input: "어 음") == .accepted(""))
        #expect(PolishSanitizer.sanitize(output: "[없음]", input: "음 그 뭐지 그러니까") == .accepted(""))
    }

    @Test("긴 받아쓰기를 통째로 비우면 버린다")
    func rejectsSentinelForLongInput() {
        let input = "내일 오전 회의 자료를 공유드리겠습니다. 확인 부탁드립니다."
        #expect(PolishSanitizer.sanitize(output: "[없음]", input: input) == .rejected(reason: "빈 응답"))
    }

    @Test("말로 하지 않은 서식 표시가 붙으면 버린다")
    func rejectsInventedMarkup() {
        // 실제로 모델이 군말뿐인 입력에 내놓았던 응답
        #expect(PolishSanitizer.sanitize(output: "<다음 줄에 출력 없음>\n```", input: "어 음 그").isRejected)
        #expect(PolishSanitizer.sanitize(output: "<출력 없음>", input: "어 음 그").isRejected)
    }

    @Test("번호 목록으로 바뀐 결과는 받아들인다")
    func acceptsNumberedList() {
        let input = "수정할 게 세 가지 있어 첫째 로그인 버튼 색 바꾸고 둘째 에러 메시지 문구 고치고 셋째 테스트 추가해줘"
        let output = "수정할 게 세 가지 있어.\n1. 로그인 버튼 색 바꾸기\n2. 에러 메시지 문구 고치기\n3. 테스트 추가하기"
        #expect(PolishSanitizer.sanitize(output: output, input: input) == .accepted(output))
    }

    @Test("프롬프트로 정리한 글은 받아들이고, 말하지 않은 내용을 덧붙여 길어진 글은 버린다")
    func checksPromptOutput() {
        let input = "지금 알림 화면이 좀 복잡하거든 그래서 종류별로 묶어 주면 좋겠고 밤에는 안 가게 해 주고 기존에 꺼 둔 설정은 절대 바뀌면 안 돼"
        let output = "알림 화면을 정리해 줘. 지금은 좀 복잡해.\n\n할 일:\n1. 종류별로 묶어 줘.\n2. 밤에는 안 가게 해 줘.\n\n조건: 기존에 꺼 둔 설정은 절대 바뀌면 안 돼."
        #expect(PolishSanitizer.sanitize(output: output, input: input) == .accepted(output))
        let padded = output + "\n\n완료 기준:\n- 모든 알림 종류가 묶여 있다.\n- 밤 시간 테스트가 통과한다.\n- 기존 설정이 유지되는지 자동 테스트로 확인하고 결과를 표로 보고한다."
        #expect(PolishSanitizer.sanitize(output: padded, input: input).isRejected)
    }

    @Test("음차를 원어로 바꿔 조금 늘어난 결과는 받아들인다")
    func acceptsTransliterationGrowth() {
        #expect(PolishSanitizer.sanitize(output: "GitHub Actions 워크플로", input: "깃허브 액션 워크플로")
            == .accepted("GitHub Actions 워크플로"))
    }

    @Test("질문에 답해 길어진 응답은 버린다")
    func rejectsAnswers() {
        let answer = String(repeating: "오늘 서울의 날씨는 대체로 맑고 낮 기온은 이십 도 안팎입니다. ", count: 4)
        #expect(PolishSanitizer.sanitize(output: answer, input: "오늘 날씨 어때").isRejected)
    }

    @Test("크게 줄인 응답은 버린다")
    func rejectsSummaries() {
        let input = String(repeating: "회의에서 나온 이야기를 하나씩 정리해서 공유드리겠습니다 ", count: 3)
        #expect(PolishSanitizer.sanitize(output: "회의 내용 공유.", input: input).isRejected)
    }

    @Test("군말이 많아 짧아진 짧은 문장은 받아들인다")
    func acceptsShortCleanup() {
        #expect(PolishSanitizer.sanitize(output: "안녕.", input: "어 음 그 뭐지 안녕") == .accepted("안녕."))
    }
}

@Suite("군말 판별")
struct TranscriptFilterTests {
    @Test("군말과 문장부호뿐이면 내용이 없다고 본다")
    func detectsFillerOnly() {
        #expect(TranscriptFilter.isOnlyFillers("어"))
        #expect(TranscriptFilter.isOnlyFillers("음... 어,"))
        #expect(TranscriptFilter.isOnlyFillers(" "))
    }

    @Test("짧아도 뜻이 있는 말은 남긴다")
    func keepsRealWords() {
        #expect(!TranscriptFilter.isOnlyFillers("네"))
        #expect(!TranscriptFilter.isOnlyFillers("응"))
        #expect(!TranscriptFilter.isOnlyFillers("어 네"))
        #expect(!TranscriptFilter.isOnlyFillers("음식"))
    }
}

@Suite("Claude Code 출력 해석")
struct ClaudeCodeOutputTests {
    private func parse(_ json: String) -> Result<PolishResult, Error>? {
        ClaudeCodeSession.parseResultLine(Data(json.utf8), started: Date())
    }

    @Test("결과 줄에서 글과 호출 시간을 읽는다")
    func parsesSuccess() throws {
        let outcome = try #require(parse(#"{"type":"result","subtype":"success","is_error":false,"duration_api_ms":812,"result":"내일 네 시에 보자."}"#))
        let result = try outcome.get()
        #expect(result.text == "내일 네 시에 보자.")
        #expect(result.apiMilliseconds == 812)
    }

    @Test("결과가 아닌 줄은 건너뛴다")
    func skipsOtherLines() {
        #expect(parse(#"{"type":"system","subtype":"init"}"#) == nil)
        #expect(parse(#"{"type":"assistant","message":{}}"#) == nil)
        #expect(parse("") == nil)
        #expect(parse("json 아님") == nil)
    }

    @Test("로그인 만료를 구분한다")
    func detectsAuthenticationFailure() throws {
        let outcome = try #require(parse(#"{"type":"result","is_error":true,"result":"Failed to authenticate: this login reached its time limit and cannot be renewed."}"#))
        #expect(throws: PolishError.self) { try outcome.get() }
        guard case .failure(let error as PolishError) = outcome, case .authentication = error else {
            Issue.record("로그인 오류로 분류하지 않았다")
            return
        }
    }

    @Test("구독 플랜의 사용 한도를 구분하고, 잠깐의 호출 제한과는 섞지 않는다")
    func detectsUsageLimit() throws {
        let detail = "You've hit your 5-hour limit · resets 8:20pm (Asia/Seoul)"
        let outcome = try #require(parse(#"{"type":"result","is_error":true,"result":"You've hit your 5-hour limit · resets 8:20pm (Asia/Seoul)"}"#))
        #expect(throws: PolishError.usageLimit(detail)) { try outcome.get() }
        #expect(PolishError.usageLimit(detail).localizedDescription == "Claude 사용 한도에 도달했습니다")
        #expect(PolishError.usageLimit(detail).failureReason == detail)
        #expect(ClaudeCodeSession.classify("Claude usage limit reached. Your limit will reset at 3pm") == .usageLimit("Claude usage limit reached. Your limit will reset at 3pm"))
        #expect(ClaudeCodeSession.classify("Rate limit reached") == .failed("Rate limit reached"))
        #expect(ClaudeCodeSession.classify("Not logged in · Please run /login") == .authentication("Not logged in · Please run /login"))
    }

    @Test("그 밖의 오류는 메시지를 전한다")
    func reportsOtherFailures() throws {
        let outcome = try #require(parse(#"{"type":"result","is_error":true,"result":"Rate limit reached"}"#))
        guard case .failure(let error as PolishError) = outcome else {
            Issue.record("오류가 아니다")
            return
        }
        #expect(error == .failed("Rate limit reached"))
    }
}

@Suite("다듬기 경로")
struct PolishPipelineTests {
    private let dictionary = UserDictionary(entries: [DictionaryEntry(term: "GitHub", aliases: ["깃허브"])])

    @Test("사전 치환한 글을 모델에 넘기고, 다듬은 결과에도 한 번 더 치환한다")
    func replacesBeforeAndAfterPolishing() async {
        let session = StubSession(outcome: .success("깃허브에 올렸어."))
        let outcome = await PolishPipeline.run("어 깃허브에 올렸어", dictionary: dictionary, session: session)
        #expect(session.transcript == "어 GitHub에 올렸어")
        #expect(outcome.input == "어 GitHub에 올렸어")
        #expect(outcome.text == "GitHub에 올렸어.")
        #expect(outcome.polished)
        #expect(outcome.failure == nil)
    }

    @Test("다듬기를 끄면 사전 치환만 한다")
    func replacesOnlyWithoutSession() async {
        let outcome = await PolishPipeline.run("깃허브에 올렸어", dictionary: dictionary, session: nil)
        #expect(outcome.text == "GitHub에 올렸어")
        #expect(!outcome.polished)
        #expect(outcome.failure == nil)
    }

    @Test("모델의 답이 이상하면 사전 치환만 한 글을 쓴다")
    func fallsBackWhenOutputIsRejected() async {
        let answer = String(repeating: "네, 깃허브에 올리는 방법을 알려 드리겠습니다. ", count: 4)
        let outcome = await PolishPipeline.run("깃허브에 올렸어", dictionary: dictionary, session: StubSession(outcome: .success(answer)))
        #expect(outcome.text == "GitHub에 올렸어")
        #expect(!outcome.polished)
        guard case .rejected = outcome.failure else {
            Issue.record("이상한 답을 받아들였다")
            return
        }
    }

    @Test("다듬기가 실패하면 사전 치환만 한 글을 쓰고 까닭을 알린다")
    func fallsBackOnError() async {
        let outcome = await PolishPipeline.run(
            "깃허브에 올렸어", dictionary: dictionary, session: StubSession(outcome: .failure(.authentication("expired")))
        )
        #expect(outcome.text == "GitHub에 올렸어")
        #expect(!outcome.polished)
        #expect(outcome.failure?.summary == "Claude 로그인이 만료되었습니다")
    }
}
