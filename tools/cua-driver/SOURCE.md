# cua-driver 파일 출처 기록

- 버전(VERSION 파일): 0.73.2-nightly.20261206.47607791400
- 받은 곳(URL): [모름] 처음 받을 때의 주소를 기록해 두지 않았습니다. 이 파일들은 개발 PC에서 가져온 것이며, 해시(SHA256SUMS)로 변조 여부만 확인합니다.
- 받은 날: [모름] (VERSION의 nightly 날짜는 2026-12-06)
- 서명 확인(2026-12-17, Get-AuthenticodeSignature): 아래 5개 파일은 상태 Valid, 서명자 Cua AI, Inc. (San Francisco, CA, US). cua_driver_abi.h는 실행 파일이 아니라 서명 없음.
  - cua-cursor-theme.exe, cua-driver-uia.exe, cua-driver.exe, cua_driver_node_runtime.node, cua_driver_sdk.dll
- 확인 방법: tools\cua-driver\SHA256SUMS 의 `<sha256>  <파일이름>` 목록과 비교합니다(앱이 도구를 시작하기 전에 확인). 도구를 바꾸면 이 목록과 위 서명 확인을 다시 만듭니다.
- nightly → 안정판 교체는 EMR 자동화 회귀 위험이 있어 1.1에서 하지 않았습니다(별도 실측 필요).
