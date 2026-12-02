# Soma Meetings

macOS 상단 메뉴바에 상주하면서 Soma transcript(`.txt`) 폴더를 감시하고, 미팅이 시작되면 실시간 Transcript Floating Overlay를 띄워주는 경량 앱입니다.

기본 상태에서는 **Transcript 단일 패널**로 동작하며, 필요할 때만 헤더의 `✨` 버튼, 메뉴바, 또는 설정에서 **Meeting Intelligence 요약 패널**을 켤 수 있습니다.

## 주요 기능

- **메뉴바 상주 (`LSUIElement`)**: Dock 아이콘 없이 상단 메뉴바에서 상태 확인 및 오버레이 제어
- **미팅 시작 자동 감지**: Soma 녹음 폴더(`com.somadevelopmentco.soma.plist`의 `CustomChatLogDirectory` 또는 직접 선택한 폴더)에 새 `.txt`가 생기거나 진행 중인 파일에 발화가 추가되면 자동으로 Floating Overlay 표시
- **실시간 Transcript**: 증분 tail, `[MM:SS]` 타임스탬프/화자 표시, 자동 스크롤
- **Meeting Intelligence 요약 (선택 기능 · 기본 OFF)**:
  - 현재 이슈 (`currentIssue`)
  - 핵심 요약 (`meetingSummary.overview` & `keyPoints`)
  - 미해결 질문 (`meetingSummary.openQuestions`)
  - 완료된 회의 요약은 로컬 캐시에 저장해 불필요한 재요약 방지

## 요구사항

- macOS 14 이상
- Swift 6 toolchain

## 실행 및 빌드

```sh
swift test
swift run SomaMeetings
```

`.app` 번들 생성:

```sh
chmod +x scripts/build_app.sh
./scripts/build_app.sh
open "dist/Soma Meetings.app"
```

## Meeting Intelligence 설정 (Google AI Studio 기본 내장)

`.app` 번들에 [gemini_meeting_intelligence.py](scripts/gemini_meeting_intelligence.py)가 기본 포함되어 있어, **Custom LLM Command**를 비워둔 채로도 키만 저장하면 바로 동작합니다.

- 라이브 증분 요약: `gemini-3.5-flash-lite` (`thinkingLevel: MINIMAL`)
- 종료/수동 전체 요약: `gemini-3.8-flash` (`thinkingLevel: LOW`)

API 키 저장 및 연결 테스트:

```sh
python3 scripts/gemini_meeting_intelligence.py --save-key
python3 scripts/gemini_meeting_intelligence.py --smoke-test
```

키 파일은 `~/Library/Application Support/SomaMeetings/gemini-api-key`에 `600` 권한으로 저장되며, `GEMINI_API_KEY` 환경변수를 사용할 수도 있습니다.

다른 LLM 스크립트를 쓰고 싶다면 설정의 **Custom LLM Command**에 실행 명령을 직접 입력하세요.

- **입력 (`stdin`)**: 한국어 지시사항 + JSON payload (`meetingMetadata`, `transcriptContext`, `previousAnalysisSnapshot`, `reason`)
- **환경변수**:
  - `MEETING_RESCUE_LLM_MODEL_PRESET` / `SOMA_MEETINGS_MODEL_PRESET`
  - `MEETING_RESCUE_LLM_MODEL` / `SOMA_MEETINGS_MODEL`
  - `SOMA_MEETINGS_REASON`
- **출력 (`stdout`)**: 아래 구조의 JSON 객체 (`currentIssue`, `meetingSummary` 중 하나 이상 포함, 추가 필드는 자동 무시)

```json
{
  "currentIssue": {
    "summary": "현재 논의 중인 핵심 이슈",
    "openQuestions": ["현재 시점의 짧은 미해결 쟁점"]
  },
  "meetingSummary": {
    "overview": "회의 전체 핵심 요약",
    "keyPoints": [
      {
        "id": "kp-1",
        "text": "핵심 포인트",
        "evidence": [{"timestamp": "04:13", "speaker": "김철수", "excerpt": "관련 발화"}]
      }
    ],
    "openQuestions": [
      {
        "id": "oq-1",
        "text": "남은 질문",
        "evidence": [{"timestamp": "05:02", "speaker": "이영희", "excerpt": "관련 발화"}]
      }
    ]
  }
}
```

## 라이선스

[MIT](LICENSE)
