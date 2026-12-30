# SmartSafeHub Apps Launcher (Phase 0)

## 구조 및 범위

- 기존 `uhttpd.main.json_script`에서 `HTTP_HOST`가 `apps.smartsafehub.com`인 정확한 `/` 요청만 read-only CGI로 내부 rewrite합니다. 대소문자, 끝의 점, 포트 표기를 처리합니다. 동일 호스트에서는 Launcher CGI 및 정확히 허용된 CSS, JavaScript, QR 경로만 접근할 수 있고, 다른 URL은 403입니다. IP의 `/` 및 관리 화면은 그대로 유지합니다.
- OpenWrt의 `dhcp.lan.interface_name`에 런처 도메인을 추가하고 첫 번째 dnsmasq 인스턴스에 로컬 전용 규칙을 설정합니다. dnsmasq의 `interface-name`은 LAN 장치의 현재 주소를 사용하므로 IP 변경 시 별도의 고정 IP 갱신 스크립트가 필요하지 않습니다. 표준 DHCP LAN 구성 기준이며 DHCP 서버를 비활성화하거나 다른 DNS를 사용하는 경우 IP 경로로 접속합니다. 다른 도메인의 DNS 처리와 방화벽 및 HTTPS 정책은 유지합니다.
- 기존 검증된 Hub 카탈로그의 정적 웹 UI 승인 정보에서 앱 ID, APK 이름, 표시 이름, 카테고리, 요약 및 승인된 PNG 아이콘 URL를 추출하여 `/etc/smartsafehub/apps-launcher.tsv`에 보관합니다. 설치 승인, 패키지 해시 검증, 설치·삭제 정책에는 사용하지 않습니다. 카탈로그 갱신에서 업데이트하며 내용이 같으면 다시 기록하지 않습니다. CGI는 기존 비동기 카탈로그 작업을 요청하고 네트워크 응답을 기다리지 않으며 APK 설치 여부와 웹 파일 소유권을 확인합니다. ArcDrop은 별도 CGI가 있는지도 확인합니다.
- 앱 링크는 기존 IP 기반 URL입니다. HTTP와 HTTPS는 브라우저에서 별개 origin이고 LAN IP 변경도 별개 origin이므로 저장 데이터의 자동 이전을 보장하지 않습니다. 현재는 HTTP Launcher에서 기존 HTTP 앱 경로를 유지합니다. 향후 신뢰된 HTTPS와 PWA를 적용할 때 앱 데이터 이전 정책을 검토합니다.
- Launcher는 읽기 전용이며 직접 연결된 LAN의 요청만 허용합니다. 관리자 UI 앱, RPC, 설치/제거 API를 노출하지 않습니다. 사용자 지정 방화벽에서 WAN/guest와 LAN을 개방하지 마세요. 기존 앱 자체 인증 및 보안 정책은 유지합니다. 앱 로고는 Hub의 HTTPS URL에서 브라우저가 직접 읽으며, 로딩에 실패하면 앱 또는 카테고리별 그래픽으로 표시합니다.
- 외부 DNS 레코드 또는 Hub의 공개 안내 페이지는 이 변경에 포함하지 않습니다. 제품 도메인의 HSTS `includeSubDomains`, 브라우저 HTTPS-Only 및 공유기의 `redirect_https=1`은 HTTP 접속을 막을 수 있습니다. 기존 보안 설정을 자동으로 해제하지 않습니다.

## App Space (r15): P0/P1

- 1280px 최대 콘텐츠 폭, 반응형 앱 카드(모바일 2열), 앱별 색상과 실행 버튼을 제공합니다. 한국어·영어·일본어 및 시스템 테마/수동 테마 전환을 지원합니다. 앱별 번역은 현재 제공되는 공식 앱의 로컬 문구를 사용하며 새 앱은 카탈로그의 원문을 표시합니다. 기존 3열 TSV 캐시는 그대로 읽을 수 있고 다음 카탈로그 갱신 시 새 형식으로 전환합니다.
- 카테고리, 검색, 정렬, 즐겨찾기, 최근 실행을 브라우저에서 처리합니다. 최근 실행은 최대 20개로 제한하고 현재 설치 목록에 없는 앱 기록은 제거합니다. 설정은 해당 브라우저의 localStorage에만 보관하고 Hub로 보내지 않습니다. 저장이 제한된 브라우저에서도 앱 링크는 정상 작동합니다. 실행 기록은 링크를 누른 기록이며 실제 앱 로드 성공을 의미하지 않습니다. IP 대체 경로와 도메인의 저장 공간은 서로 독립적입니다.
- 공유 창은 현재 LAN IPv4의 직접 접속 QR을 우선 표시합니다. 체크를 해제하면 대표 주소의 로컬 SVG를 표시합니다. HTTP 환경에서는 클립보드 복사 실패 시 주소를 선택해 직접 복사할 수 있습니다. LAN IP가 바뀌면 새 QR을 공유하세요.
- r16부터 승인된 `https://www.smartsafehub.com/media/app-icons/<32자리 소문자 hex>.png` URL을 HTML에 전달합니다. 기존 공유기 웹사이트와 같은 정책입니다. CSP로 이미지 출처를 제한하고 referrer를 보내지 않습니다. 공유기가 PNG를 다운로드하거나 저장하지 않으며, 인터넷이 없거나 아이콘 로딩에 실패하면 기존 SVG를 표시합니다. 앱 실행과 목록의 오프라인 기능은 유지됩니다.
- LAN에서 Launcher 페이지를 열면 기존 `ensure catalog` 작업을 요청합니다. 성공 TTL 600초와 실패 백오프(60초 재시도, 4회 실패 후 20분)를 그대로 재사용합니다. 새 카탈로그를 받은 뒤 다음 페이지 로드에 새 URL이 반영됩니다. 즉시 갱신이 필요하면 관리 화면 Apps에서 목록을 새로고침합니다. 기존 이미지 캐시의 파일명은 URL로 변환해 읽습니다. 패키지 업데이트 시 예전 PNG 캐시만 정리하고 기존 캐시 API를 제거합니다.
- Launcher 페이지, JS/CSS 및 QR은 동일한 CGI의 LAN/Host/Method 검증을 거칩니다. 허용 URL은 `/cgi-bin/smartsafehub-app-launcher/style.css`, `/launcher.mjs`, `/qr.mjs`, `/qr.svg` (동일 CGI 접두사)뿐입니다. 루트 IP의 관리 화면, 기존 앱의 IP 주소, SafeShield 차단 정책은 변경하지 않습니다. 새 데몬, npm 패키지, 공유기 런타임 라이브러리 추가가 없습니다.

## 테스트 및 배포

프런트엔드는 기존 규칙에 따라 로컬 Node.js 24 환경에서 `npm ci`, `npm run build`, `npm run build:demo`를 실행하고 변경된 빌드 결과물을 저장소 정책에 맞게 반영합니다. 이 소스 패치는 빌드 결과물을 포함하지 않습니다.

```sh
sh tests/test-apps-launcher.sh
(trap '' PIPE; sh tests/test-apps-launcher.sh)
node --test tests/runtime/apps-launcher.test.mjs
sh tests/test-root-url-rewrite.sh
sh tests/test-apps-launch.sh
sh tests/test-apps-contract.sh
sh tests/test-package-contract.sh
sh tests/test-openwrt-commands.sh
```

CI의 stock uhttpd가 설치된 환경에서는 실제 HTTP 호스트 라우팅도 검증합니다. SafeShield가 사용하는 사용자 지정 dnsmasq와 실제 LAN/WAN 네트워크 동작은 장치에서 별도로 검증해야 합니다.

## AX3000SM Beta 실기기 검증

공유기 SSH에서 다음을 확인합니다. `nslookup`의 서버는 공유기 자체입니다.

```sh
uci -q get dhcp.lan.interface_name
uci -q get uhttpd.main.json_script
uci -q get uhttpd.main.redirect_https
nslookup apps.smartsafehub.com 127.0.0.1
/usr/libexec/smartsafehub-apps-manager launcher-list
```

LAN 클라이언트에서 `LAN_IP`를 공유기의 실제 LAN 주소로 바꿔 테스트합니다.

```sh
LAN_IP=192.168.1.1
curl -i --resolve "apps.smartsafehub.com:80:$LAN_IP" http://apps.smartsafehub.com/
curl -i --resolve "apps.smartsafehub.com:80:$LAN_IP" http://apps.smartsafehub.com/cgi-bin/luci/
curl -i --resolve "apps.smartsafehub.com:80:$LAN_IP" http://apps.smartsafehub.com/ubus
curl -i "http://$LAN_IP/cgi-bin/smartsafehub-app-launcher"
```

Launcher와 IP 대체 경로 및 허용된 CSS/JS/QR은 200, 앱 호스트의 LuCI 및 ubus는 403이어야 합니다. 폐지된 로컬 아이콘 경로는 앱 호스트에서 403, IP 기반 CGI에서 404여야 합니다. 브라우저에서 도메인 접속 및 QR 코드 스캔, 기존 IP 경로 앱 데이터 유지, 앱 제거 후 목록 반영, LAN IP 변경 후 재접속을 확인합니다. SafeShield를 활성화한 상태에서 도메인 해석과 기존 차단 기능이 정상인지 확인합니다. WAN 및 게스트 Wi-Fi에서는 접근 불가해야 합니다. 외부 DNS/DoH, HSTS, HTTPS 강제 전환으로 도메인 접속이 불가능하면 현재 보안 설정을 변경하지 말고 IP 대체 경로를 검증합니다.

## DNS 보강 및 브라우저 접속 진단

### 1.1.1-r5 운영 확인

- 관리 화면에서 대표 주소는 그대로 제공하고 내 앱 열기 및 QR은 현재 사설 LAN IPv4를 우선 사용합니다. 주소를 확인할 수 없으면 버튼은 현재 호스트의 CGI를 열고 QR에는 대표 주소를 표시합니다. 공개 데모에서는 LAN API를 호출하지 않습니다.
- 표준 단일 dnsmasq 구성에서 `interface-name`은 LAN A/AAAA 응답을 제공하고 `server=/apps.smartsafehub.com/`은 이 이름 및 하위 이름을 외부로 전달하지 않도록 합니다. 해당 이름에 별도 로컬 레코드가 없다면 SVCB와 HTTPS에는 NODATA가 예상됩니다. 별도 DNS 인스턴스, 직접 지정한 DNS 또는 사용자 규칙이 있으면 실제 응답을 확인하세요.
- LAN 연결 및 주소 변경 8초 후와 기존 상태 수집 주기(최소 5분 간격)에 설정과 A를 검사합니다. 두 번 연속 실패해야 복구하며 자동 복구 시도 간격은 최소 30분입니다. 기존 프로세스를 사용하며 DNS 중지, DHCP 비활성화, 다중 인스턴스 또는 미저장 DHCP 설정이 있으면 자동 복구하지 않습니다. 패키지 삭제 시 기존 관리자가 만든 동일한 로컬 전용 규칙은 유지합니다.
- 공유기에서 `/usr/libexec/smartsafehub-apps-dns --diagnose`로 LAN 주소와 A/AAAA 조회 결과, 로컬 전용 규칙을 살핍니다. 이 명령의 종료 코드는 설정과 A 응답을 기준으로 합니다. BusyBox에서 조회가 제한되는 레코드는 별도로 확인합니다.

저장소가 있는 같은 LAN의 PC에서 다음 명령을 실행합니다. 두 번째 명령의 주소는 예시이며, 공유기 LAN의 실제 IPv6 주소마다 `--lan6`를 추가합니다. IPv6 응답이 없으면 옵션은 생략합니다.

```sh
python3 tools/check_launcher_dns.py 192.168.1.1
python3 tools/check_launcher_dns.py 192.168.1.1 --lan6 fd00::1
```

A는 지정한 LAN 주소만, AAAA는 지정한 IPv6 주소 또는 NODATA, HTTPS/SVCB는 NODATA여야 합니다. 공유기 재부팅, LAN 주소 변경, SafeShield 갱신 후 각각 확인하세요. 도구 자체는 `sh tests/test-launcher-dns.sh`로 검증합니다.

### 패키지 설치와 수동 복구

패키지 실행 환경에서는 UCI 설정 여부와 별개로 공유기 DNS(`127.0.0.1`)가 현재 LAN IPv4 주소를 응답하는지 확인합니다. 설정이 새로 추가됐거나 응답이 없거나 오래된 주소인 경우 실행 중인 dnsmasq를 한 번만 재시작하고 최대 세 번 확인합니다. 정상 상태라면 재시작하거나 UCI를 다시 저장하지 않습니다. LAN이 준비되지 않았거나 dnsmasq가 중지된 상태면 설정만 저장합니다. 실패 원인은 `logread`에 남기며 패키지 설치 자체를 중단하지 않습니다. 첫 부팅 UCI defaults는 기존대로 설정만 저장합니다.

공유기 SSH에서 읽기 전용 확인 및 필요시 수동 복구:

```sh
/usr/libexec/smartsafehub-apps-dns --check
/usr/libexec/smartsafehub-apps-dns --install --reload
logread -e smartsafehub-apps-dns
```

공유기의 DNS 확인 성공은 브라우저의 접속 성공을 보장하지 않습니다. 같은 LAN에 연결된 **PC**에서 아래 명령을 실행하세요. 공유기 자체에서 HTTP 요청하면 LAN 클라이언트 제한에 걸릴 수 있습니다.

```sh
nslookup apps.smartsafehub.com 192.168.1.1
nslookup apps.smartsafehub.com
curl --noproxy '*' -4 -i --max-time 8 --resolve apps.smartsafehub.com:80:192.168.1.1 http://apps.smartsafehub.com/
curl --noproxy '*' -4 -i --max-time 8 http://192.168.1.1/cgi-bin/smartsafehub-app-launcher
curl --noproxy '*' -4 -i --max-time 8 http://apps.smartsafehub.com/
```

- 강제 주소 지정 요청은 200이고 일반 도메인 요청만 실패하면 클라이언트 DNS, 캐시, VPN/프록시 또는 보안 DNS 설정을 확인합니다.
- 두 HTTP 경로 중 CGI만 성공하면 uHTTPd의 실제 JSON handler 로딩 및 호스트 라우팅을 확인합니다 (`ps w | grep '[u]httpd'`, `logread -e uhttpd`).
- CGI도 실패하면 반환된 HTTP 상태와 본문을 확인합니다 (403 LAN 제한, 404 파일/경로, 503 LAN 상태). 보안 검사를 제거하지 않습니다.
- curl HTTP는 성공하지만 브라우저만 실패하면 브라우저 주소창의 실제 scheme과 오류 코드를 확인합니다. 상위 도메인의 HSTS 또는 HTTPS-Only로 HTTPS가 강제되면 신뢰된 인증서 연동 전까지 IP 대체 경로를 이용합니다. 브라우저 보안 설정을 자동으로 변경하지 않습니다.
- A/AAAA를 모두 받는 환경에서는 IPv4/IPv6 경로를 각각 테스트합니다. DNS 재시작만으로는 클라이언트의 음성 DNS 캐시가 즉시 제거되지 않을 수 있습니다.

### r16 아이콘 진단

```sh
/usr/libexec/smartsafehub-apps-manager launcher-details
```

마지막 열에 Hub의 HTTPS PNG URL이 표시됩니다. `-`이면 승인된 아이콘 URL이 없는 상태입니다. Hub에서 변경 후 Apps 목록 갱신 및 Launcher 새로고침을 수행합니다. URL이 맞지만 이미지가 표시되지 않으면 클라이언트 인터넷 연결, 브라우저 개발자 도구의 이미지 HTTP 요청, CSP 및 SafeShield 정책을 확인합니다. 아이콘 파일 자체는 공유기에 보관하지 않습니다.

### 로컬 디자인 미리보기 (r16)

프로젝트 루트에서 실행합니다. 기본값은 가상 앱, `--catalog`는 공유기에서 받은 실제 카탈로그의 정적 웹 앱 목록(설치 여부를 모의 처리)입니다. 아이콘 파일은 복사하지 않습니다.

```sh
ssh root@192.168.1.1 'cat /tmp/smartsafehub/apps-catalog.json' > /tmp/ssh-apps-catalog.json
python3 tools/preview-launcher.py --catalog /tmp/ssh-apps-catalog.json
```

`http://127.0.0.1:8088/`에서 확인합니다. 새 카탈로그를 내보낸 후 미리보기 서버를 다시 실행하면 최신 URL이 반영됩니다. 실제 아이콘 요청은 브라우저가 Hub로 보내며 앱 실행은 모의 처리됩니다.

### 앱 둘러보기 (r17)

- 기존 승인 카탈로그의 정적 웹 앱을 설치 여부와 관계없이 표시합니다. 관리자용 LuCI 앱, 검증되지 않은 경로는 제외합니다. 설치된 패키지라도 웹 파일 소유권 또는 ArcDrop CGI 검증이 실패하면 확인 필요 상태로 표시합니다.
- 전체 앱, 설치된 앱(확인 필요 포함), 설치되지 않은 앱 필터를 검색·카테고리·정렬과 함께 사용할 수 있습니다. 기본 순서는 실행 가능한 앱 우선입니다. 미설치 앱의 즐겨찾기는 허용하지만 설치 안내 및 앱 관리 클릭은 최근 실행으로 기록하지 않습니다.
- 미설치 앱의 설치 안내와 확인 필요 앱의 관리 링크는 기존 LAN IP의 `/#apps`로 연결합니다. 설치·제거 및 복구는 기존 관리자 인증과 정책을 그대로 사용합니다. 카탈로그에 표시된다고 설치 성공을 보장하는 것은 아닙니다.
- `launcher-list`, `launcher-details`는 기존 설치된 실행 가능 앱 전용 계약을 유지하며, `launcher-store`는 마지막 열에 `installed`, `uninstalled`, `unavailable`을 반환합니다. 상태는 페이지 요청 시 재확인합니다.
- 로컬 미리보기 기본값은 처음 네 게임을 설치된 것으로 모의 처리하고 나머지는 미설치로 표시합니다. `--empty`는 모든 앱을 미설치로 표시합니다. `--catalog`로 실제 아이콘 URL을 사용할 수 있습니다.

### 관리용 앱 탐색 (r18)

- Hub에서 승인한 Jarbis, Travelmate, Wake-on-LAN, 네트워크 사용량 모니터를 설치 여부에 관계없이 표시합니다. 다른 승인 정적 웹 앱은 기존처럼 자동으로 표시합니다. Hub의 개별 경로 승인이 없는 관리용 앱과 별도 실행 UI가 없는 패키지는 표시하지 않습니다.
- 관리용 앱에는 관리자 전용 표시를 추가하고 설치된 경우만 기존 LAN IP의 승인된 LuCI 또는 스마트홈 경로로 연결합니다. 실제 관리 화면 인증 및 권한 정책은 그대로 유지하며 Launcher 호스트의 관리 URL 차단도 유지합니다. 관리용 앱의 설치 상태는 기존 Apps 상태와 동일하게 승인 UI 패키지의 설치 여부로 판단합니다.
- 표시 캐시에 `static`/`admin` 구분 열을 추가합니다. 이전 캐시는 정적 앱으로 읽으며, 다음 카탈로그 갱신 후 관리용 앱도 오프라인 목록에 포함됩니다. `launcher-store`는 상태 뒤에 종류 열을 반환합니다. 기존 `launcher-list`, `launcher-details`의 정적 앱 계약은 유지합니다.
- 로컬 미리보기에도 관리용 앱이 포함됩니다. `--catalog`를 지정하면 승인된 관리용 앱의 실제 메타데이터와 아이콘 URL을 사용합니다.

### 서버 메타데이터 및 설치 안내 (r19)

- 앱 이름과 카드 소개는 Hub 카탈로그의 `name`, `summary`를 사용합니다. 언어 변경 시 Launcher 메뉴와 카테고리만 번역하며 서버 문구는 덮어쓰지 않습니다. 소개가 없으면 비워 둡니다.
- 기존 카탈로그 갱신 후 페이지를 새로고침하면 변경 내용이 반영됩니다. 로컬 미리보기의 기본 목록은 가상 데이터이므로 실제 설명을 보려면 `--catalog`를 지정합니다.
- 설치 안내 및 확인 필요 앱의 관리 링크는 새 탭에서 열립니다. 설치된 앱의 실행 동작 및 관리자 인증 정책은 변경하지 않습니다.

### 앱 탐색 탭 및 통합 필터

- 전체 앱, 내 앱, 즐겨찾기, 최근 실행을 탐색 탭으로 제공합니다. 내 앱에는 설치된 앱과 확인 필요 앱이 표시됩니다.
- 설치 상태와 카테고리는 필터 버튼으로 열고, 적용 버튼을 눌러야 목록에 반영됩니다. 닫기 또는 Escape는 변경을 취소합니다.
- 내 앱과 최근 실행에서는 설치 상태가 고정됩니다. 카테고리 조건은 탭을 이동해도 유지되며, 필터 초기화로 해제할 수 있습니다.
- 모바일에서는 필터가 하단 시트로 열리고, 검색 옆 정렬 버튼은 아이콘으로 표시됩니다. 데스크톱에서는 필터 버튼 주변에 작은 창이 열립니다.
