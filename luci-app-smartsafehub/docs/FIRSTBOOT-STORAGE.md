# First-boot storage expansion (contract 1)

Approved ROM only. The `79_smartsafehub_storage` hook runs after the recovery/failsafe hooks and before `80_mount_root`. It does not use a network command, write a bootloader environment, or reinstall kernel/rootfs. The OEM restore contract remains unchanged (265 LEB).

**Safety boundary:** a deliberate Factory installation of this image must be treated as a data-reset operation. Factory and Sysupgrade share ROM content. Therefore the hook also requires a strict model, layout and mount check, and a volume that is not in use, before deleting anything.

**Volume rule (AX3000SM from 1.1.0-r5, AX3000Q from 1.1.0-r4, AX3000SE from 1.1.1-r3):** the hook follows [`mount_root`](https://github.com/openwrt/fstools/blob/master/libfstools/overlay.c), which runs next. Unless `.fs_state` is `2` (ready), `mount_root` deletes everything in the volume except `sysupgrade.tgz`. The hook therefore recreates the volume only if `mount_root` would clear it anyway:

| Volume | Result |
| --- | --- |
| No `.fs_state`, or `1` (pending), whatever files the OEM firmware left | Expand |
| Empty: all 265 LEBs are unwritten (`EMPTY id=...`) | Expand |
| Absent after a power loss | Create only |
| Any other `.fs_state`, or a `sysupgrade.tgz` settings backup | `SKIP_IN_USE` |
| Cannot be mounted and holds any stored byte, or a read error | `SKIP_READONLY_PROBE` |
| The temporary mount cannot be verified | `SKIP_MOUNT_CHECK` |

OEM file names are not checked. Before 1.1.0-r5, AX3000SM required a nonempty `etc/econf` and `otf` and logged `SKIP_NOT_OEM` otherwise.

- Requires approved ROM marker, exact AX3000SM board, Beta or Stable firmware metadata, read-only squashfs root and no UBIFS/overlay mount in both namespaces.
- Exact 0/1/3/4 preserved dynamic UBI volumes and optional dynamic ID 2; current volume must be 265 LEB or absent, free >=64 LEB.
- Read-only mount and classify; unmount before any mutation. Recheck the snapshot and mount safety before removal.
- If the volume is not in use, remove only rootfs_data; create ID 2 using actual remaining space. If absent, create only (no deletion). Verify unchanged other volumes and exact allocation. Initialize the newly created UBIFS by RW mount and unmount.
- A failed mount/unmount is not retried. Unsafe unmount stops preinit. Other failures log and leave standard mount_root/factory_pending handling available; do not claim success. A later boot with absent rootfs_data may perform create-only recovery. A normal OpenWrt overlay or fully allocated volume is not deleted.

## Test on spare AX3000SM

1. Back up settings and data, then restore verified OEM firmware. Test both cases: save a setting in the OEM firmware first, and install again without saving anything.
2. Install the approved Beta Factory with Installer. Do not run Sysupgrade.
3. Look for `SmartSafeHub firstboot storage: REMOVE_OEM overlay_lebs=265`, `CREATE overlay_lebs=...`, `READY overlay_lebs=...` before `mount_root`. A SKIP message means the pilot did not modify that volume.
4. Verify identity schema 6, `ubinfo -a`, `df -h /overlay`, and UBIFS max LEB. Expect actual ~76.8 MiB only for previously observed 704-LEB layout; do not hardcode that capacity.
5. If a SKIP message appears, collect `dmesg | grep 'firstboot storage'` and `ls -la /overlay` before a reboot (do not upload config contents). Do not retry destructive operations. The existing optional manual Sysupgrade remains an exceptional fallback.
6. Set a password and Wi-Fi name; install a test app or create a test file, reboot, check UUID and data persist. Verify an ordinary Sysupgrade with settings retention and a smaller existing OpenWrt overlay does not trigger deletion.
7. Restore OEM using existing contract 7 protocol and verify persistence, then repeat Factory installation for 15.x and 16.x. Test interruption on a spare device with UART only.

## AX3000Q (1.1.0-r2)

The same hook runs on AX3000Q when its ROM has both `ax3000q-recovery-v1` and `storage-firstboot-v1`. The pipeline adds both markers. Differences from AX3000SM:

- Exactly three dynamic volumes. Accepted ID sets for kernel, rootfs and rootfs_data are 1/2/3 (new device), 1/2/0 (after OEM restoration) and 0/1/2 (after Sysupgrade, and seen after a Factory installation on 2026-12-26). Any other set is `SKIP_LAYOUT`.
- The data volume is recreated under the same ID. If it is absent after a power loss, it is created at ID 3, or 2 when the kernel is ID 0.
- Data and free LEBs must total 767, the only expanded size that the Installer accepts for OEM restoration. Expect `READY overlay_lebs=767` and `available_lebs` 0 in identity schema 6.
- When the hook skips, 265/502 LEB remain and the Installer requires the authenticated Sysupgrade step instead.

AX3000SE (1.1.1-r3) follows the same rules with the same two markers. Its OEM firmware has the same device tree and partitions as AX3000Q. The volume layout is not yet confirmed on a real AX3000SE; any other layout logs `SKIP_LAYOUT` and nothing is changed.

From 1.1.0-r3, all models also write these messages to the kernel log. After boot, run `dmesg | grep 'firstboot storage'`. `SKIP_ROM`, `SKIP_MOUNTED` and `SKIP_RECORD` mean that the ROM, mount or firmware record check failed.

On 2026-12-26 a 1.1.0-r2 Beta Factory installation on AX3000Q did not expand and kept 265 LEB. The reason was not recorded. On the same day 1.1.0-r3 logged `SKIP_NOT_OEM`: the volume held a file system from earlier firmware whose files did not match the AX3000SM directory check. `mount_root` then reported that the overlay was not fully initialized and cleared it, so the original file names are unknown. 1.1.0-r4 then expanded AX3000Q to 767 LEB, both from OEM firmware and after a repeated installation.

Also on 2026-12-26 a 1.1.0-r4 Beta Factory installation on AX3000SM logged `SKIP_NOT_OEM`. The OEM firmware had just been restored and installation followed without saving a setting, which probably left no `etc/econf` files. 1.1.0-r5 was then installed on a real AX3000SM after an OEM restoration, on macOS on 2026-12-26 and on Windows on 2026-12-27. Both installations completed and the maintainer reported no problems. The `READY` message and the expanded capacity were not recorded for these runs.
