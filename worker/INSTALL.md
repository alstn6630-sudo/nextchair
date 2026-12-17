# 넥스트체어 Cloudflare Worker (다운로드 페이지 + 오류 보고 받기)

API 키는 필요 없습니다. 대시보드에서 직접 합니다. 현재 주소: `https://emr.dentlst.workers.dev`

## 설치·갱신 (코드가 바뀔 때마다 같은 방법)
1. Cloudflare 대시보드 → Workers & Pages → 해당 Worker → [Edit code].
2. 기존 코드를 지우고 `report-worker.js` 내용을 붙여 넣은 뒤 [Deploy].
3. 확인: 브라우저로 주소를 열면 "최신 버전 …" 페이지가 나와야 합니다. `/download`는 최신 설치 zip으로 이동합니다.
4. (선택) 받은 보고를 보관하려면: Storage & Databases → KV → Create namespace(`nextchair-reports`). Worker → Settings → Bindings → Add → KV namespace → 변수 이름 `REPORTS`, 위 네임스페이스 선택. 보고가 90일 보관되고 보낸 사람당 시간당 20건으로 제한됩니다. 연결하지 않으면 횟수 제한이 없습니다.
5. 보고 보기: KV의 `report:` 로 시작하는 키들, 또는 Worker → Observability(Logs). Logs가 비어 있으면 Observability가 꺼져 있는지 확인하세요(켜는 법은 대시보드 안내를 따릅니다).

## 주소와 기능
- `GET /` : 최신 버전 번호, 배포일, 바뀐 점, 다운로드 버튼. 동료에게는 이 주소를 주면 됩니다.
- `GET /download` : 최신 설치 zip(`nextchair-버전-full.zip`)으로 바로 이동. 릴리스에 이 파일이 없으면 릴리스 페이지로 갑니다.
- `POST /report` : 앱의 오류 보고 접수. 다른 경로의 POST는 404입니다.
- 최신 버전 정보는 GitHub에서 읽어 와 메모리에 10분 보관합니다(GitHub 호출이 실패하면 이전 값을 쓰고 90초 뒤 다시 시도). 새 릴리스를 올린 뒤 최대 10분 동안은 이전 버전이 보일 수 있습니다.

## 받는 내용
버전, 윈도우 버전, 시각, 오류 종류, 조회 단계 이름, 예외 형식 이름. 자유 글은 받지 않으므로 환자 정보가 들어올 수 없습니다. 형식만 맞으면 누구나 보낼 수 있으므로 보고는 참고용으로만 보세요.
