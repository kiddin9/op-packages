# 최초 설치 확인 API (schema 6/5 및 기존 schema 2/3/4)

AX3000SM의 Installer 1.0.8부터 LuCI 0.2.37-r9 이상의 다음 경로를 사용한다.

```text
GET http://192.168.1.1/cgi-bin/smartsafehub-install-identity?schema=5
```

이 경로는 `/rom`의 설치 상태 CGI를 실행하여 기존 Overlay의 구형 CGI 충돌을 피한다. schema 5는 기존 ROM 식별 및 저장공간 필드와 `bootloader_mac`, `lan_mac`, `overlay_metadata`를 반환한다. U-Boot 환경은 AX3000SM의 확인된 MTD 레이아웃에서 읽기 전용으로 조회하며, 오류 또는 CRC 경고는 503이다. 실제 LAN 인터페이스 MAC을 함께 확인한다. MAC 값은 schema 5/6에서만 제한된 LAN에 제공하며, 장치 인증이나 전체 U-Boot 환경 노출을 의미하지 않는다. `overlay_metadata`는 활성 Build ID와 ROM Build ID를 비교한 진단 정보일 뿐 초기화를 증명하지 않는다.

r11부터 같은 경로의 `schema=6`은 schema 5 필드에 다음 `allocation`을 추가한다. 예시:

```json
{"schema":6,"device_code":"iptime-ax3000sm","build_id":"20260913T070000Z-abcdef123456","storage":"persistent","bootloader_mac":"b0:38:6c:02:35:48","lan_mac":"b0:38:6c:02:35:4b","overlay_metadata":"matches","allocation":{"overlay_lebs":265,"available_lebs":439,"overlay_total_kib":28467}}
```

`allocation`은 정확한 5개 동적 볼륨, 정상 마운트, ROM/활성 정보 일치, 범위 검사 및 `/overlay`의 실제 파일시스템 용량 확인을 통과할 때만 제공한다. 그 외에는 `null`이다. 1 LEB = 124 KiB이며 미할당량은 확장 가능성이지 실제 용량 증가 보장이 아니다. schema 5는 필드 추가 없이 기존 응답을 유지한다. 이 API는 저장공간을 수정하지 않는다.

기존 schema 2/3/4 계약은 아래와 같다.

LuCI 0.2.37-r7 및 Installer 1.0.5 이상은 uhttpd 호환 쿼리 방식으로 저장공간을 확인한다. 로그인 전에 직접 연결된 기본 IPv4 LAN에서 읽기 전용 GET을 요청한다.

```
GET http://192.168.1.1/cgi-bin/smartsafehub-install-status?schema=4
```

```json
{"schema":4,"device_code":"iptime-ax3000sm","build_id":"20260913T070000Z-abcdef123456","storage":"persistent"}
```

- `/tmp/sysinfo/board_name`을 명시적 AX3000SM/SE 표로 변환하고 `/rom/usr/share/smartsafehub/firmware.json`의 schema/device_code/build_id와 대조한다. ROM 없는 이미지, 미지원 보드 및 잘못된 메타데이터는 503. UCI/overlay/Hub 응답을 대신 사용하지 않는다.
- Hub의 제품 릴리스 버전은 이미지 빌드 이후 결정되므로 ROM에 존재하지 않는다. Installer는 HTTPS로 받은 SHA-256 검증 매니페스트의 build_id와 비교하며, 화면에는 매니페스트의 제품 버전을 표시한다. 공유기가 제품 버전 자체를 보고한다는 뜻은 아니다.
- GET만 허용. 쿼리는 없음 또는 정확한 `schema=2`, `schema=3`, `schema=4`, `schema=5`, `schema=6`만 허용한다. 중복/인코딩/추가 파라미터는 400. 커스텀 헤더는 사용하지 않는다. schema 3은 `factory_pending`을 `volatile`로 반환하며, schema 2는 AX3000SM의 영구 저장공간이 확인되지 않으면 503을 반환한다. JSON/no-store. 기존 schema 2~4에서는 MAC을 반환하지 않으며 모든 schema에서 자격 증명, IP, 시리얼 등 반환 금지. RPC ACL/로그인/기존 root rewrite를 변경하지 않는다.
- CGI의 실제 소켓 SERVER_ADDR/REMOTE_ADDR, netifd LAN 상태와 직접 연결 역방향 IPv4 경로를 검사한다. 기본 fw4 WAN/게스트 입력 차단이 필수다. CGI에서 실제 ingress 인터페이스를 확인할 수 없으므로 사용자 지정 SNAT, 브리지 또는 방화벽 허용 설정에 대한 독립적인 ingress 보장은 없다. WAN 원격 관리/게스트→LAN 허용 환경에 노출하지 않는다. HTTP는 암호학적 인증이 아니다.

## 배포 전 실물 인수 테스트

1. Factory 이미지에 0.2.37-r7 이상을 포함하여 새 이미지 build_id를 Hub에 등록/게시한다. ROM의 `schema`, `device_code`, `build_id`가 매니페스트와 같은지 확인한다.
2. AX3000SM/SE 각각 WAN 분리, PC LAN 직결, DHCP 복원 후 schema 4 GET 200 및 필드 4개를 확인한다. AX3000SM에서 `persistent`가 아니면 완료하지 않는다. `factory_pending`이면 동일 빌드 Sysupgrade를 설정 유지 없이 설치한다. AX3000SE는 `unknown`을 반환한다. 로그인 화면도 확인한다.
3. WAN, 게스트 및 포트포워딩 경로에서 응답이 차단되는지 실제 fw4 환경에서 확인한다. GET 외 메서드, 허용되지 않는 쿼리, 다른 주소, ROM 누락 및 다른 보드 정보도 거부되어야 한다.
4. Installer 일치/불일치/미지원, 복원 실패, MAC 변경, DHCP 지연을 검증한다. 확인 API만 재시도하며 플래시는 재시도하지 않는다.

구형 펌웨어의 identity-only 응답은 AX3000SM 영구 저장공간 확인을 대체할 수 없다. 본 패키지만 설치해도 ROM에 원래의 build_id가 존재하면 API가 동작하나, 이전 Factory 이미지에 소급 포함되지는 않는다.

복구 공개키: `GET /cgi-bin/smartsafehub-recovery-key?schema=1`만 허용한다. 기존 LAN1/소스 IP/Host/ROM/비밀번호/공개키 검증과 인증·쿠키 거부 정책은 유지한다.
