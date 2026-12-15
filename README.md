# Weekly Weather & AI Report Generator

기상 레이더·구름물리 논문, AI 논문(전 분야), 주요 뉴스를 매주 골라 한국어로 요약하고,
HTML 메일로 발송하는 자동화 도구입니다.

> **v2 (2026-12-07~)** — 논문·뉴스는 무료 공개 소스에서 직접 수집하고, LLM(Gemini API, 폴백 Claude Code)은
> **선정과 요약만** 담당합니다. 링크·저자·저널은 원본 데이터에서 가져오므로 환각이 생기지 않습니다.
> 기존 Gemini 검색 기반 생성기(`weekly_report_generator.py`)는 참고용으로만 남아 있습니다.

## 리포트 구성

| 섹션 | 수량 | 출처 |
|------|------|------|
| 기상 레이더 / 구름물리 논문 | 2편 | OpenAlex, 지정 학술지 51종 (최근 3년, 주차별 주제 순환, IEEE·국내지 후보 자리 확보) |
| AI 논문 (전 분야, 기상 AI 포함) | 1편 | OpenAlex 인용 상위 + Hugging Face Daily Papers 추천 상위 + 기상 AI(지정 학술지, arXiv `physics.ao-ph`) |
| 주요 뉴스 (경제·정치/국제·사회·시장) | 분야별 | 연합뉴스 RSS + Google News RSS (최근 7일) |

- 논문 요약은 『대기』(한국기상학회) 학술 문체와 분야 표준 용어(입자크기분포, 융해층, 비차등위상차, 대기수상체 분류 등)를 따릅니다.
- 이미 보낸 논문·뉴스는 `.sent_items.json`에 기록되어 다음 주 후보에서 제외됩니다.

## 동작 방식

```
LaunchAgent (월 10:30 + 재시도 슬롯 + 로그인/부팅 시)
  └─ run_weekly_report.sh           주차 중복 발송 방지(.last_sent_week)
       └─ 20261207_weekly_report_v2.py --send
            1. 수집   OpenAlex · arXiv · Hugging Face · 연합뉴스/Google News RSS
            2. 선정·요약  gemini-3.8-flash → (60초 후) 재시도 → claude -p → 규칙 기반
            3. 렌더링  인라인 CSS HTML (output/YYYYMMDD_weekly_report.html)
            4. 발송   Gmail SMTP (smtp.gmail.com:587, STARTTLS, UTF-8 HTML 본문)
            5. 기록   발송 성공 시에만 .sent_items.json 갱신
```

- 선정·요약 단계가 모두 실패해도 규칙 기반 경로로 **메일은 항상 발송**됩니다. 실제 사용된 엔진은 메일 하단에 표시됩니다.
- LLM은 후보 ID(`R#`/`A#`/`N#`)와 한국어 제목·요약만 반환합니다. Gemini 검색 그라운딩은 쓰지 않습니다.
- 폴백인 `claude -p`는 도구 사용 금지(`--tools ""`), 설정·MCP 로딩 차단, JSON 스키마 강제로 호출됩니다.

## 발송 일정 (macOS LaunchAgent)

`~/Library/LaunchAgents/com.hsyoon.weekly_report.plist`가 `run_weekly_report.sh`를 실행합니다.

| 시각 | 역할 |
|------|------|
| **월 10:30** | 정규 발송 |
| 월 14:00 · 월 18:00 · 화 10:30 · 수 10:30 | 실패 시 재시도 |
| 로그인/부팅 시 (`RunAtLoad`) | Mac이 꺼져 있어 놓친 주 따라잡기 |

- 이번 주가 이미 발송되었으면(`.last_sent_week`) 바로 종료하므로 **주 1회만 발송**됩니다.
- 실패하면 주차 기록을 남기지 않고 macOS 알림을 띄운 뒤, 다음 슬롯에서 재시도합니다.
- 로그: `logs/weekly_report_YYYY-MM-DD.log`

## 설정 (`.env`)

스크립트 옆의 `.env`, 없으면 상위 폴더의 `../.env`를 읽습니다. **커밋하지 마세요.**

| 키 | 설명 |
|----|------|
| `CLAUDE_CODE_OAUTH_TOKEN` | `claude setup-token`으로 발급한 장기 토큰 (Claude 폴백용) |
| `EMAIL_USER` | 발신 Gmail 주소 |
| `EMAIL_PASSWORD` | Gmail 앱 비밀번호 |
| `EMAIL_RECIPIENT` | 수신자 |
| `EMAIL_CC` | 참조 (쉼표로 여러 명, 선택) |
| `OPENALEX_API_KEY` | OpenAlex 무료 개인 키 (선택, 권장 — 없으면 같은 IP의 일일 한도를 공유) |
| `GEMINI_API_KEY` | Gemini API 키 (1순위 엔진) |

## 로컬 실행

```bash
conda activate cli
pip install -r requirements.txt

python 20261207_weekly_report_v2.py            # 드라이런: HTML만 생성, 메일 발송 안 함
python 20261207_weekly_report_v2.py --no-ai    # AI 없이 규칙 기반 경로 테스트
python 20261207_weekly_report_v2.py --send     # 실제 발송 + 발송 이력 기록

./run_weekly_report.sh                         # 스케줄 경로 그대로 실행 (주차 중복 방지 포함)
```

실행 1회당 Gemini 호출 1번(약 $0.09, 2027년부터 약 $0.18, 유료 등급 기준)을 사용합니다. 드라이런도 같습니다.
Claude 폴백까지 쓰려면 Claude Code CLI(`~/.local/bin/claude`)와 구독 로그인이 필요합니다.

## GitHub Actions

`.github/workflows/weekly_report.yml`은 수동 실행(`workflow_dispatch`) 전용이며, **구버전 `weekly_report_generator.py`** 를 실행합니다.
v2는 GitHub Actions용으로 설정되어 있지 않습니다. 정규 발송은 로컬 LaunchAgent가 담당합니다.

## 파일 구성

| 파일 | 설명 |
|------|------|
| `20261207_weekly_report_v2.py` | 현재 생성기 (수집 → 선정·요약 → 렌더링 → 발송) |
| `run_weekly_report.sh` | LaunchAgent가 실행하는 러너 (주차 가드, 로그, 실패 알림) |
| `weekly_report_generator.py` | 구버전 Gemini 검색 기반 생성기 (미사용) |
| `CLAUDE.md` | 상세 설계, 장애 이력, 트러블슈팅 가이드 |
