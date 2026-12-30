# 최초 설치 확인 API (schema 6/5 및 기존 schema 2/3/4)

AX3000SM의 Installer 1.0.8부터 LuCI 0.2.37-r9 이상의 다음 경로를 사용한다.

```text
GET http://192.168.1.1/cgi-bin/smartsafehub-install-identity?schema=5
```

이 경로는 `/rom`의 설치 상태 CGI를 실행하여 기존 Overlay의 구형 CGI 충돌을 피한다. schema 5는 기존 ROM 식별 및 저장공간 필드와 `bootloader_mac`, `lan_mac`, `overlay_metadata`를 반환한다. U-Boot 환경은 AX3000SM, AX3000Q 및 AX3000SE의 MTD 레이아웃에서 읽기 전용으로 조회하며, 오류 또는 CRC 경고는 503이다. 실제 LAN 인터페이스 MAC을 함께 확인한다. MAC 값은 schema 5/6에서만 제한된 LAN에 제공하며, 장치 인증이나 전체 U-Boot 환경 노출을 의미하지 않는다. `overlay_metadata`는 활성 Build ID와 ROM Build ID를 비교한 진단 정보일 뿐 초기화를 증명하지 않는다.

r11부터 같은 경로의 `schema=6`은 schema 5 필드에 다음 `allocation`을 추가한다. 예시:

```json
{"schema":6,"device_code":"iptime-ax3000sm","build_id":"20260913T070000Z-abcdef123456","storage":"persistent","bootloader_mac":"b0:38:6c:02:35:48","lan_mac":"b0:38:6c:02:35:4b","overlay_metadata":"matches","allocation":{"overlay_lebs":265,"available_lebs":439,"overlay_total_kib":28467}}
```

`allocation`은 모델별 동적 볼륨 구성(AX3000SM 5개, AX3000Q와 AX3000SE 3개), 정상 마운트, ROM/활성 정보 일치, 범위 검사 및 `/overlay`의 실제 파일시스템 용량 확인을 통과할 때만 제공한다. 그 외에는 `null`이다. 1 LEB = 124 KiB이며 미할당량은 확장 가능성이지 실제 용량 증가 보장이 아니다. schema 5는 필드 추가 없이 기존 응답을 유지한다. 이 API는 저장공간을 수정하지 않는다.

기존 schema 2/3/4 계약은 아래와 같다.

LuCI 0.2.37-r7 및 Installer 1.0.5 이상은 uhttpd 호환 쿼리 방식으로 저장공간을 확인한다. 로그인 전에 직접 연결된 기본 IPv4 LAN에서 읽기 전용 GET을 요청한다.

```
GET http://192.168.1.1/cgi-bin/smartsafehub-install-status?schema=4
```

```json
{"schema":4,"device_code":"iptime-ax3000sm","build_id":"20260913T070000Z-abcdef123456","storage":"persistent"}
```

- `/tmp/sysinfo/board_name`을 명시적 AX3000SM/SE/Q 표로 변환하고 `/rom/usr/share/smartsafehub/firmware.json`의 schema/device_code/build_id와 대조한다. ROM 없는 이미지, 미지원 보드 및 잘못된 메타데이터는 503. UCI/overlay/Hub 응답을 대신 사용하지 않는다.
- Hub의 제품 릴리스 버전은 이미지 빌드 이후 결정되므로 ROM에 존재하지 않는다. Installer는 HTTPS로 받은 SHA-256 검증 매니페스트의 build_id와 비교하며, 화면에는 매니페스트의 제품 버전을 표시한다. 공유기가 제품 버전 자체를 보고한다는 뜻은 아니다.
- GET만 허용. 쿼리는 없음 또는 정확한 `schema=2`, `schema=3`, `schema=4`, `schema=5`, `schema=6`만 허용한다. 중복/인코딩/추가 파라미터는 400. 커스텀 헤더는 사용하지 않는다. schema 3은 `factory_pending`을 `volatile`로 반환하며, schema 2는 영구 저장공간이 확인되지 않으면 503을 반환한다. JSON/no-store. 기존 schema 2~4에서는 MAC을 반환하지 않으며 모든 schema에서 자격 증명, IP, 시리얼 등 반환 금지. RPC ACL/로그인/기존 root rewrite를 변경하지 않는다.
- CGI의 실제 소켓 SERVER_ADDR/REMOTE_ADDR, netifd LAN 상태와 직접 연결 역방향 IPv4 경로를 검사한다. 기본 fw4 WAN/게스트 입력 차단이 필수다. CGI에서 실제 ingress 인터페이스를 확인할 수 없으므로 사용자 지정 SNAT, 브리지 또는 방화벽 허용 설정에 대한 독립적인 ingress 보장은 없다. WAN 원격 관리/게스트→LAN 허용 환경에 노출하지 않는다. HTTP는 암호학적 인증이 아니다.

## 배포 전 실물 인수 테스트

1. Factory 이미지에 0.2.37-r7 이상을 포함하여 새 이미지 build_id를 Hub에 등록/게시한다. ROM의 `schema`, `device_code`, `build_id`가 매니페스트와 같은지 확인한다.
2. AX3000SM/SE 각각 WAN 분리, PC LAN 직결, DHCP 복원 후 schema 4 GET 200 및 필드 4개를 확인한다. `persistent`가 아니면 완료하지 않는다. AX3000SM이 `factory_pending`이면 동일 빌드 Sysupgrade를 설정 유지 없이 설치한다. 로그인 화면도 확인한다.
3. WAN, 게스트 및 포트포워딩 경로에서 응답이 차단되는지 실제 fw4 환경에서 확인한다. GET 외 메서드, 허용되지 않는 쿼리, 다른 주소, ROM 누락 및 다른 보드 정보도 거부되어야 한다.
4. Installer 일치/불일치/미지원, 복원 실패, MAC 변경, DHCP 지연을 검증한다. 확인 API만 재시도하며 플래시는 재시도하지 않는다.

구형 펌웨어의 identity-only 응답은 AX3000SM 영구 저장공간 확인을 대체할 수 없다. 본 패키지만 설치해도 ROM에 원래의 build_id가 존재하면 API가 동작하나, 이전 Factory 이미지에 소급 포함되지는 않는다.

복구 공개키: `GET /cgi-bin/smartsafehub-recovery-key?schema=1`만 허용한다. 기존 LAN1/소스 IP/Host/ROM/비밀번호/공개키 검증과 인증·쿠키 거부 정책은 유지한다.

## AX3000Q와 AX3000SE 설치

두 모델은 보드와 저장공간 구성이 같아 같은 코드를 사용한다. 아래 세 값이 모두 일치해야 상태를 반환한다.

| 모델 | 보드 | ROM | U-Boot `product_id` |
| --- | --- | --- | --- |
| AX3000Q | `iptime,ax3000q` | `iptime-ax3000q` | `ax3000q` |
| AX3000SE | `iptime,ax3000se` | `iptime-ax3000se` | `ax3kse` |

AX3000SE의 `product_id`는 제조사 펌웨어의 모델 표시에서 확인한 값이며 실제 기기에서 아직 읽어 보지 않았다. 다르면 503을 반환하고 설치 확인과 복원을 진행하지 않는다. 이때 `fw_printenv product_id` 결과를 확인한다.

허용하는 볼륨 배치는 두 가지다. 세 볼륨의 이름, 타입, 손상 여부, 갱신 상태와 두 마운트 표를 함께 검사하며 다른 순열과 추가 볼륨은 거부한다.

| 상태 | kernel | rootfs | rootfs_data |
| --- | --- | --- | --- |
| Factory 설치 후 | 1 | 2 | 3 또는 0 |
| Sysupgrade 설치 후 | 0 | 1 | 2 |

- 1.1.0-r2부터 첫 부팅 때 자동 확장한 저장공간은 Factory 설치 후의 번호를 유지한 채 767 LEB가 된다. 자세한 조건은 [FIRSTBOOT-STORAGE.md](FIRSTBOOT-STORAGE.md)를 참고한다.
- AX3000SM의 `factory_pending` 판정은 적용하지 않는다.
- 미할당 0 LEB도 유효한 값이다. Installer는 확장된 저장공간을 확인한 뒤 별도 동의를 받아 복원을 준비한다.
- schema 6의 용량 정보는 조회 전용이며, 이 API로 저장공간 재할당이나 제조사 복원을 실행할 수 없다.
- 기존 장치에서 패키지만 갱신하면 ROM의 CGI는 바뀌지 않는다.

### ROM 계약 (`ax3000q_v1`)

펌웨어 빌드와 Installer는 설치 확인 CGI 두 개의 SHA-256을 고정해 검사한다. 파일을 수정하면 AX3000Q와 AX3000SE 정식 빌드가 실패하고, 배포된 Installer로 복원할 수 없다. 꼭 바꿔야 한다면 `hub-data-pipeline`의 `scripts/openwrt-packages/recovery-rom.py`와 `smartsafehub-installer`의 `src-tauri/src/recovery/q-check.sh`를 함께 수정하고 새 Installer를 먼저 배포한다.

1.1.1-r3에서 AX3000SE를 추가하며 상태 CGI가 바뀌었다. Installer 1.2.0은 이전 파일과 새 파일을 모두 허용한다. Installer 1.1.0은 새 파일이 든 AX3000Q를 복원하지 못하고 삭제 전에 멈춘다.

## 공통 복구 진입점 (1.0.0-r8)

세 모델 모두 35_smartsafehub_recovery, smartsafehub-recovery,
smartsafehub-recovery-key를 사용한다. 새 기기는 보드와 ROM 표식,
허용 명령 및 부팅 방식을 먼저 정의하고 다른 모델의 명령 거부도 시험한다.

- AX3000SM은 기존 전용 SSH를 사용한다. 패키지가 먼저 업데이트된 경우
  recovery-pilot.sh의 sshrec_known_rom에 기록한 SM ROM 파일 세 개가 모두
  일치해야 예외를 적용한다. 변경 시 이전 배포 이미지의 세 파일을 함께
  검증하고 서로 다른 세대가 섞인 조합은 거부한다.
  1.0.0-r8부터 1.1.1-r2까지 배포한 두 세트는 AX3000Q에서도 허용한다.
- AX3000Q는 Installer 1.0.38과 r8 전체 이미지가 필요하다. arm-failsafe는
  OpenWrt 기본 Failsafe를 한 번 예약하고 expand는 같은 빌드로 확장한다.
  이전 Q ROM에서는 패키지 단독 업데이트로 새 복구 경로를 사용할 수 없다.
- AX3000SE는 AX3000Q와 같은 표식과 명령을 사용하며 Installer 1.2.0과
  1.1.1-r3 이상의 전체 이미지가 필요하다. 이전 SE ROM은 허용하지 않는다.
