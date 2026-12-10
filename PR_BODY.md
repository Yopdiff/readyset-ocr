## Phase 1: 출퇴근 날씨 (ECCC)

### 바뀐 내용
- **홈 NEXT SHIFT 카드에 출퇴근 날씨 줄 추가**
  - 알람·리마인더 줄과 같은 모양의 한 줄입니다. 첫째 줄은 안내, 둘째 줄은 `To work … · After work …`입니다.
  - 안내 문장은 예보 숫자(강수 확률, wind chill, 돌풍, 기온 변화)로 만들고, 상황에 맞는 이모지가 붙습니다.
  - 우선순위: 극한 추위 > 어는 비 > 눈 > 비 > 강풍 > 추위 > 평범한 날
  - 근무 직전에는 다음 정각 예보로 출근 날씨를 보여 줍니다. 1시간 이내일 때만입니다.
- **리마인더 알림에 날씨 줄 추가**
  - 저장된 예보만 사용합니다. 알림 때문에 API를 추가로 부르지 않습니다.
  - 새 예보, 요청 실패, 날씨 켜기·끄기, 도시 변경 때 아직 울리지 않은 알림을 다시 예약합니다.
- **Settings > Weather**
  - 날씨 켜기·끄기, ECCC 도시 검색 목록, `Use my current location`이 있습니다.
  - 위치는 버튼을 누를 때 한 번만, 대략적으로 받습니다. 가장 가까운 도시는 기기 안에서 150 km 이내로 찾습니다.
- **요청 규칙**
  - 날씨가 켜져 있고, 도시를 골랐고, 근무 중이거나 36시간 안에 근무가 있을 때만 요청합니다.
  - 10분 간격 제한, 동시 요청 1개, 도시별 캐시를 둡니다.
  - 실패해도 캐시를 유지하고, 백그라운드 새로고침은 하지 않습니다.
- **알람·리마인더 줄 유지:** 시간이 지나도 줄이 사라지지 않습니다 (`Time passed`, `Off`, `Set a shift reminder ›`, `No upcoming shift`).
- **About과 날씨 화면에 데이터 출처 표시:** "Data Source: Environment and Climate Change Canada"
- **Dev:** Reminder test 화면에 안내 문장 예시 목록을 추가했습니다 (가짜 예보).
- **Package.swift:** 위치 권한(Location When In Use)을 추가했습니다. iPad Playgrounds에서 추가한 것과 같은 내용입니다.

### 파일
- 새 파일: `Features/Weather/Weather.swift`
- 수정: `App/ContentView.swift`, `Alarms/ReminderScheduler.swift`, `Features/Home/HomeView.swift`, `Features/Home/HomeComponents.swift`, `Features/Settings/SettingsView.swift`, `Features/Settings/AboutView.swift`, `Dev/ReminderTestView.swift`, `Package.swift`

### iPad(Swift Playgrounds)에서 확인한 것
- [x] 오류 없이 빌드·실행
- [x] 시간이 지난 알람·리마인더 줄 유지
- [x] Settings > Weather: 켜기·끄기, 도시 선택, 도시 목록을 못 받았을 때의 오류와 재시도
- [x] 앱 시작·복귀 때 자동 새로고침, About의 출처 문구
- [x] 홈 날씨 줄: 36시간 안 근무, 먼 근무, 근무 없음, 날씨 끔
- [x] 근무 직전에 출근 날씨가 Unavailable로 바뀌지 않음
- [x] 리마인더 알림 내용에 날씨 줄 포함 (Reminder test 목록에서 확인)
- [x] 날씨 끄기·켜기와 새 예보 때 알림 내용 갱신
- [x] 안내 문장 예시 12개 (Reminder test > Commute advice samples)
- [x] Use my current location (위치 권한 요청, 가까운 도시 선택)

### 참고
- 바람 값은 이번 업데이트 뒤에 받은 예보부터 들어갑니다.
- 알림 내용은 예약할 때 정해집니다. 앱을 다시 열지 않으면 마지막으로 예약된 내용이 울립니다.
- Reminder test의 `Unknown time` 표시는 예전부터 있던 개발 화면의 표시 문제이고, 이번 변경과 관계없습니다.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01Tmews4XbVfimbdBg6WWbKk
