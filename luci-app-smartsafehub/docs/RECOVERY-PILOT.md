# AX3000SM 자동 복구 모드 비파괴 시험 (프로토콜 1)

> 개발용 시험 기능입니다. 일반 배포용 펌웨어에 활성화하지 마세요.
> 실제 OpenWrt 빌드 커밋 및 AX3000SM 실물 검증 전에는 Installer의 자동 복원을 연결하지 않습니다.
> 이 단계에는 UBI 볼륨 삭제, `mount_root`, 파일 업로드, 임의 셸 명령 또는 공식 펌웨어 기록 기능이 없습니다.

## 1. Phase 1 구현 범위

- `35_smartsafehub_recovery`: 기존 Preinit의 물리 Failsafe 입력 확인 다음에 실행합니다. 자동 경로에서 기존 무인증 Failsafe Hook을 호출하거나 `/tmp/failsafe`를 생성하지 않습니다.
- `smartsafehub-recovery`: 정상 부팅의 기존 root SSH 인증을 재사용합니다. 별도 RPC/HTTP API, 서비스, 패키지, 비밀번호 변경은 없습니다.
- 요청은 `rootfs_data`에 마운트된 `/overlay/.smartsafehub-recovery.request` (overlay의 `upper` 외부)에 저장합니다. overlayfs가 사용 중인 upper를 직접 수정하거나 요청을 구성 백업에 포함할 필요가 없습니다. 요청은 스키마·모델·세션·일회성 클라이언트 공개키·호스트 공개키의 정확한 5개 행만 허용합니다. 기존 Ed25519 호스트 개인키는 `/overlay/upper/etc/dropbear/`에서 읽어 RAM으로 복사하고, 요청에는 개인키나 비밀번호를 쓰지 않습니다.
- 시험 ROM에서는 먼저 UBIFS를 읽기 전용으로 열어 요청을 찾고, 요청이 있을 때만 RW로 다시 마운트합니다. 소비·sync·umount 및 두 mount namespace의 검사까지 성공해야 자동 분기합니다. 정상 이미지에서는 ROM 표식이 없으므로 이 작업도 실행하지 않습니다.
- `FAILSAFE=true`이면 물리 입력이 우선합니다. 요청을 찾았다면 소비하되 자동 SSH를 시작하지 않습니다. unmount가 불확실하면 정상 mount_root나 기존 Failsafe Hook으로 진행하지 않고 LAN1을 내린 후 중단합니다.
- 자동 SSH는 LAN1의 192.168.1.1:22, 키 인증, 포워딩 금지 및 고정 명령을 사용합니다. `status <session>`과 `cancel <session>`만 허용합니다. 세션은 진입 후 단조 시간 기준 300초입니다. 취소/만료 시 정상 재부팅을 시도합니다. 이는 **삭제 기능이 없는 이번 시험에만 해당**합니다. 추후 삭제를 허용하는 단계에서는 삭제 시작 후 정상 재부팅을 별도로 막아야 합니다.
- 정상 SSH 로그인에 사용하는 기존 root 비밀번호 또는 등록 키로 인증한 뒤, 복구용 일회성 키를 별도로 전달합니다. 복구 SSH 호스트 키는 기존 신뢰된 Ed25519 호스트 키와 같습니다. 신규 SSH 활성화나 호스트 키 자동 신뢰는 하지 않습니다.

## 2. 시험 빌드 전 확인 (Phase 2 진입 조건)

실제 빌드 VM의 OpenWrt 소스 루트에서 실행합니다. 아래 결과와 `.config`, 실제 이미지의 rootfs 파일 목록을 시험 기록에 남깁니다. 브랜치 이름만으로 호환성을 판정하지 않습니다.

```sh
git rev-parse HEAD
git status --short
ls -1 package/base-files/files/lib/preinit
cat package/base-files/files/etc/preinit
cat package/base-files/files/lib/preinit/30_failsafe_wait
cat package/base-files/files/lib/preinit/40_run_failsafe_hook
cat package/base-files/files/lib/preinit/80_mount_root
grep -A15 -B3 'iptime,ax3000sm' target/linux/mediatek/filogic/base-files/etc/board.d/02_network
grep -E '^CONFIG_(TARGET|PACKAGE_(dropbear|luci-app-smartsafehub)|BUSYBOX|KERNEL_UBIFS)' .config
```

다음 항목을 실제 빌드 기준으로 검토합니다.

- `35_`가 `30_` 이후, `40_`/`80_` 이전에 `preinit_main`에서 실행되며, 이 시점에 UBI 장치, UBIFS, `/tmp/sysinfo/board_name` 및 `/tmp` tmpfs가 준비되어 있는지.
- `/dev/ubi0`의 MTD/UBI 구조(115343360/131072/126976 바이트, `ubi0_2=rootfs_data`), 정상 `/overlay`의 UBIFS 마운트와 upper 경로가 구현과 같은지.
- LAN1이 `pi_ifname=lan1`, CPU Ethernet이 `eth0`, WAN이 `eth1`인지. 다른 포트/무선이 자동 SSH에 접근할 수 없는지.
- Dropbear의 `-s -j -k -F -E -p -r -D -c` 옵션과 Ed25519 키, `authorized_keys`의 no-pty/no-agent-forwarding/no-port-forwarding/no-X11-forwarding 옵션을 지원하는지. ROM의 root shell 계정 및 `/etc/dropbear` 경로, BusyBox의 `ls -ldn`, `cmp`, `mount`, `umount`, `sync`, `ip`, `awk`, `grep`, `reboot`, `mktemp` 지원을 확인합니다.
- 기존 루트 디렉터리 및 `/rom`의 SquashFS, 이미지 크기, 기존 `luci-app-smartsafehub` ROM 포함 여부. APK 라이브 업데이트만으로 활성화되지 않아야 합니다.

확인이 하나라도 불가하면 표식을 추가하지 않고 시험을 보류합니다. 기존 빌드 설정으로 일반 이미지를 먼저 만들어 ROM 파일을 확인하고, 검토된 **AX3000SM 전용 시험 이미지의 빌드 overlay**에만 다음 파일을 추가합니다. 실제 파이프라인이 다른 overlay 경로를 사용하면 그 경로를 확인한 뒤 적용합니다. 일반 OpenWrt 빌드의 예입니다.

```sh
mkdir -p files/usr/share/smartsafehub
printf 'pilot-v1\n' > files/usr/share/smartsafehub/recovery-pilot-v1
```

이 표식은 패키지에 넣지 않습니다. 시험 이미지 생성 후 build overlay의 표식을 제거하고, 일반 배포 이미지에는 없는지 검사합니다. 실제 펌웨어를 생성할 때는 기존 프로젝트의 정상 빌드 명령을 그대로 사용합니다. 이번 패치에는 파이프라인 소스가 포함되지 않았으므로 빌드 자동화 변경은 없습니다.

## 3. 정상 부팅 후 사전 확인

UART 및 원래 펌웨어로 복원 가능한 별도 시험 AX3000SM에서만 진행합니다. 현재 설정을 백업하고 WAN 및 LAN2~4 케이블을 분리합니다. PC를 LAN1에 연결한 뒤 IPv4를 `192.168.1.100/24`로 지정합니다. 다른 네트워크 연결을 통해 192.168.1.1에 도달하지 않도록 확인합니다.

UART의 정상 부팅 콘솔에서 다음을 확인합니다(자동 복구 모드에서는 셸을 제공하지 않습니다).

```sh
cat /tmp/sysinfo/board_name
cat /rom/usr/share/smartsafehub/recovery-pilot-v1
ls -l /rom/lib/preinit/35_smartsafehub_recovery \
  /rom/usr/libexec/smartsafehub-recovery \
  /rom/usr/lib/smartsafehub/recovery-pilot.sh
cat /proc/mounts
cat /sys/class/ubi/ubi0/mtd_num
cat /sys/class/ubi/ubi0_2/name
ls -l /etc/dropbear/dropbear_ed25519_host_key
ip link show
/usr/sbin/dropbear -h 2>&1
/usr/bin/dropbearkey -y -f /etc/dropbear/dropbear_ed25519_host_key
```

호스트 키 출력에서 `ssh-ed25519` 공개키 문자열을 UART로 확인합니다. 키 파일 자체는 PC로 복사하지 않습니다. 기존 SSH를 사용할 수 없거나 root 비밀번호가 아직 설정되지 않았거나 Ed25519 호스트 키가 overlay upper에 없으면 시험을 중단합니다.

## 4. PC에서 인증 및 자동 진입 시험 (macOS/Linux OpenSSH)

기존 SSH known_hosts를 삭제하거나 `StrictHostKeyChecking=no` 또는 `accept-new`를 사용하지 않습니다. 시험 전용 디렉터리에 UART로 확인한 공개키를 등록합니다. 아래 `HOST_KEY`에는 **UART로 확인한 공개키의 Base64 필드만** 넣습니다.

```sh
umask 077
PILOT_DIR=$(mktemp -d)
HOST_KEY='UART에서 확인한 Ed25519 공개키 Base64 필드'
printf '192.168.1.1 ssh-ed25519 %s\n' "$HOST_KEY" > "$PILOT_DIR/known_hosts"
ssh-keygen -q -t ed25519 -N '' -f "$PILOT_DIR/client"
CLIENT_KEY=$(awk '{print $2}' "$PILOT_DIR/client.pub")
SESSION=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
```

정상 SSH에서 이미 설정한 관리자 인증을 사용합니다. 첫 명령이 `RECOVERY_PILOT_SUPPORTED schema=1 model=iptime,ax3000sm host=ssh-ed25519 ...`를 반환하고 마지막 공개키가 `HOST_KEY`와 같은지 비교합니다. 실패하면 진행하지 않습니다.

```sh
ssh -o StrictHostKeyChecking=yes -o HostKeyAlgorithms=ssh-ed25519 \
  -o UserKnownHostsFile="$PILOT_DIR/known_hosts" root@192.168.1.1 \
  /usr/libexec/smartsafehub-recovery support
```

아래 명령은 실제 재부팅을 요청합니다. UART를 보고 WPS 없이 자동 분기되는지 확인합니다. 정상 부팅에 그대로 머물거나 연결이 끊기면 자동 재시도하지 마세요.

```sh
ssh -o StrictHostKeyChecking=yes -o HostKeyAlgorithms=ssh-ed25519 \
  -o UserKnownHostsFile="$PILOT_DIR/known_hosts" root@192.168.1.1 \
  /usr/libexec/smartsafehub-recovery arm "$SESSION" "$CLIENT_KEY" "$HOST_KEY"
```

UART에서 `SmartSafeHub recovery pilot: request consumed; overlay unmounted.`를 확인합니다. 다음 시험 전용 SSH 함수는 기존 관리자 인증 대신 임시 클라이언트 키만 사용합니다.

```sh
pilot_ssh() {
  ssh -o BatchMode=yes -o StrictHostKeyChecking=yes \
    -o HostKeyAlgorithms=ssh-ed25519 -o IdentitiesOnly=yes \
    -o UserKnownHostsFile="$PILOT_DIR/known_hosts" \
    -o ConnectTimeout=5 -i "$PILOT_DIR/client" root@192.168.1.1 "$@"
}
pilot_ssh "status $SESSION"
```

기대 응답: `RECOVERY_PILOT_READY schema=1 model=iptime,ax3000sm session=<세션> root=ro-squashfs overlay=unmounted`. `status`는 자신의 mountinfo와 PID 1의 mountinfo에서 읽기 전용 SquashFS, RAM `/tmp`, Overlay/UBIFS 미마운트를 검사합니다. UBI 삭제 또는 루트 마운트는 호출하지 않습니다.

### 거부 및 복귀 시험

- 잘못된 세션, `id`, 빈 명령, 임의 셸 문자열 및 `prepare` 명령이 거부되어야 합니다. `pilot_ssh "status wrong"`, `pilot_ssh id`로 확인합니다.
- 다른 임시 키, 호스트 키가 잘못된 known_hosts, 비밀번호 인증만 허용한 클라이언트, 공개키 없는 SSH가 거부되어야 합니다. 새 시험 키 및 별도 known_hosts를 사용하고 원래 파일은 유지합니다.
- SSH 포워딩, PTY 요청 및 WAN/LAN2~4 접근이 거부되어야 합니다. WAN 접근 시험은 인터넷과 분리된 시험망에서만 수행합니다.
- 자동 진입 전 `arm` 명령으로 요청이 기록된 뒤 정상 부팅 상태에 남아 있는 경우에만, 기존 root SSH로 `/usr/libexec/smartsafehub-recovery cancel "$SESSION"`을 실행할 수 있습니다. `RECOVERY_PILOT_CANCELLED`를 확인합니다. 재부팅이 이미 진행 중이면 이 명령을 반복하지 않습니다.
- 복구 모드에서 `pilot_ssh "cancel $SESSION"` 실행 후 UART에서 정상 재부팅을 확인합니다. 별도의 시험에서는 아무 작업도 하지 않고 300초 제한 후 복귀하는지도 확인합니다.
- 정상 부팅 후 UART에서 `test ! -e /overlay/.smartsafehub-recovery.request && echo CONSUMED`를 실행하고, 기존 설정/앱/계정이 유지되는지 검증합니다. 한 번 더 정상 재부팅하여 자동 진입하지 않는지 확인합니다.
- 수동 WPS/LED/UDP Failsafe 및 기존 정상 부팅을 회귀 시험합니다. 시험 ROM에서도 물리 입력 우선 처리 및 요청이 없는 경로를 확인합니다.
- 저장/소비 중 전원 차단은 복구 가능한 별도 기기에서 UART로 수행합니다. 요청 소비 전 실패는 요청이 남을 수 있으나, 소비가 확인되기 전 자동 세션을 제공하지 않아야 합니다. unmount 실패로 중단되면 무인증 셸 또는 정상 overlay mount로 진행하지 않는지 확인합니다. 전원 차단 후 잔존 요청의 처리도 기록합니다.

시험 종료 후 PC 네트워크를 원상 복구하고 시험 전용 임시 디렉터리를 삭제합니다. 시험 ROM은 일반 배포에 사용하지 않습니다.

## 5. Phase 3 승인 조건

위 시험과 실제 이미지 크기 검증을 모두 통과한 뒤에만 Installer 인증/네트워크 트랜잭션/복원 세션 연동을 시작합니다. 이 문서는 Phase 2 실행 지침이며 통과 기록이 아닙니다. Installer 1.1.6의 수동 백업 동작은 이 패치에서 수정하지 않습니다. 실물에서 부팅 및 키 검증이 실패하면 표식 없이 재빌드하고 설계를 보강합니다.

## Restore release candidate (0.2.36-r8)

The reported AX3000SM/macOS physical restoration on r6 succeeded with a manually configured PC address. DHCP-only restoration and immediate cancellation remain to be physically verified. r8 removes the key display and generic RPC. The dedicated read-only CGI requires the fixed installer source, factory LAN address, direct route, resolved neighbor and learned bridge FDB entry on LAN1. It requires a configured root password, matching Pilot ROM, correct model and existing root-owned key validation; destructive restoration separately requires the Restore marker. Only public data travels over HTTP; the password is sent over pinned SSH. The HTTP bootstrap is not independent attestation; the operator must directly cable LAN1 and isolate all other networks. Missing or ambiguous FDB evidence fails closed. It never arms recovery or discloses the private key. The Installer still pins SSH and asks for deletion consent. No marker is included in the normal package. Rebuild a restricted beta ROM before testing the r8 recovery changes. The manual WPS/RESET paths remain available.

Starting with LuCI 0.2.37-r7 and Installer 1.0.5, the key endpoint uses `GET /cgi-bin/smartsafehub-recovery-key?schema=1` instead of a custom HTTP header. The query is a protocol selector only, not authentication; all existing LAN1 and key checks remain mandatory.
