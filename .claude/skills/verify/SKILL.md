---
name: verify
description: soma-meetings(macOS 메뉴바 앱 + Gemini 어댑터 스크립트)의 앱 실행·커밋 전 검증 절차. Swift 코어 테스트와 Python 어댑터 테스트를 돌리고, 요약 프롬프트·schema 를 바꿨으면 실제 녹취 1건으로 final 요약을 받아 본다.
---

# soma-meetings verify

- 자동 검증: `swift test && python3 -m unittest discover -s scripts -p 'test_*.py' && rm -rf scripts/__pycache__ && echo "verify: pass swift+python"`

## Launch

- 앱: `bash scripts/build_app.sh` 로 `dist/Soma Meetings.app` 을 만들고 연다. 설치본(사람이 쓰는 앱)과 번들 ID 가 같아 나란히 띄우지 않는다 — 검증은 아래 Drive 의 헤드리스 경로로 한다.

## Doctor

- `python3 scripts/gemini_meeting_intelligence.py --dry-run < /dev/null` 은 네트워크 없이 모델·thinking 설정을 보인다(빈 prompt 면 오류 문구가 정상).

## Drive

- 프롬프트·schema 변경: worktree 의 `Sources/SomaMeetingsCore/*.swift` 와 작은 `main.swift`(`TranscriptParser.parse` → `AnalysisRequest(reason: "final")` → `AnalysisPromptBuilder.buildPrompt`)를 `swiftc -module-name SomaMeetingsCore` 로 임시 디렉터리에서 빌드해 녹취 1건의 final 프롬프트를 만든다. 그 프롬프트를 `SOMA_MEETINGS_REASON=final python3 scripts/gemini_meeting_intelligence.py --key-file <키 경로>` 에 넣어 응답 JSON 을 받는다.
- 앱 `Summaries/` 에는 쓰지 않는다.

## Evidence

- 응답 JSON, stderr 의 `Gemini usage` 줄, 소요 시간을 보고 경로에 남긴다. 키는 남기지 않는다.

## Cleanup

- 임시 디렉터리의 빌드 산출물만 지운다. `scripts/__pycache__` 는 지운다.

## Helpers

- 없음.
