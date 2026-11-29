# 최초 설치 확인 API (schema 2)

Installer 0.1.22 이상과 함께 사용한다. 로그인 전에 직접 연결된 기본 IPv4 LAN에서 읽기 전용 GET을 요청한다.

```
GET http://192.168.1.1/cgi-bin/smartsafehub-install-status
```

```json
{"schema":2,"device_code":"iptime-ax3000sm","build_id":"20260913T070000Z-abcdef123456"}
```

- `/tmp/sysinfo/board_name`을 명시적 AX3000SM/SE 표로 변환하고 `/rom/usr/share/smartsafehub/firmware.json`의 schema/device_code/build_id와 대조한다. ROM 없는 이미지, 미지원 보드 및 잘못된 메타데이터는 503. UCI/overlay/Hub 응답을 대신 사용하지 않는다.
- Hub의 제품 릴리스 버전은 이미지 빌드 이후 결정되므로 ROM에 존재하지 않는다. Installer는 HTTPS로 받은 SHA-256 검증 매니페스트의 build_id와 비교하며, 화면에는 매니페스트의 제품 버전을 표시한다. 공유기가 제품 버전 자체를 보고한다는 뜻은 아니다.
- GET만 허용. 쿼리 금지. JSON/no-store. 자격 증명, MAC, IP, 시리얼 등 반환 금지. RPC ACL/로그인/기존 root rewrite를 변경하지 않는다.
- CGI의 실제 소켓 SERVER_ADDR/REMOTE_ADDR, netifd LAN 상태와 직접 연결 역방향 IPv4 경로를 검사한다. 기본 fw4 WAN/게스트 입력 차단이 필수다. CGI에서 실제 ingress 인터페이스를 확인할 수 없으므로 사용자 지정 SNAT, 브리지 또는 방화벽 허용 설정에 대한 독립적인 ingress 보장은 없다. WAN 원격 관리/게스트→LAN 허용 환경에 노출하지 않는다. HTTP는 암호학적 인증이 아니다.

## 배포 전 실물 인수 테스트

1. Factory 이미지에 r3 이상을 포함하여 새 이미지 build_id를 Hub에 등록/게시한다. ROM의 `schema`, `device_code`, `build_id`가 매니페스트와 같은지 확인한다.
2. AX3000SM/SE 각각 WAN 분리, PC LAN 직결, DHCP 복원 후 GET 200 및 필드 3개를 확인한다. 로그인 화면도 확인한다.
3. WAN, 게스트 및 포트포워딩 경로에서 응답이 차단되는지 실제 fw4 환경에서 확인한다. GET 외 메서드, 쿼리, 다른 주소, ROM 누락 및 다른 보드 정보도 거부되어야 한다.
4. Installer 일치/불일치/미지원, 복원 실패, MAC 변경, DHCP 지연을 검증한다. 확인 API만 재시도하며 플래시는 재시도하지 않는다.

기존 펌웨어는 API가 없으므로 기존 수동 확인을 유지한다. 본 패키지만 설치해도 ROM에 원래의 build_id가 존재하면 API가 동작하나, 이전 Factory 이미지에 소급 포함되지는 않는다.
