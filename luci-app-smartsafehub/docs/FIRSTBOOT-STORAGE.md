# AX3000SM first-boot storage pilot (contract 1)

Beta approved ROM only. The new `79_smartsafehub_storage` hook runs after the recovery/failsafe hooks and before `80_mount_root`. It does not use a network command, write a bootloader environment, or reinstall kernel/rootfs. The OEM restore contract remains unchanged (265 LEB).

**Safety boundary:** this is an operator-approved experimental ROM, not proof of factory provenance. A deliberate Factory installation of this image must be treated as a data-reset operation. Factory and Sysupgrade share ROM content. Therefore the hook also requires a strict model, layout, mount and positive OEM directory-shape check before deleting anything. The observed OEM paths `/data/etc/econf` and `/data/otf` motivate the fixture; the actual complete OEM directory tree has not yet been verified. Only `etc` and `otf` are allowed at the volume root; only `econf` at `etc`, with nonempty configuration. Unknown files, hidden entries, OpenWrt `upper`/`work`, backup archives, requests, symlinks and other sizes are rejected. No attempt is made to interpret OEM config contents or depend on a firmware version. A specially crafted matching filesystem is not distinguishable by shape alone. Do not enable on Stable or on devices containing unbacked-up data.

- Requires approved ROM marker, exact AX3000SM board, beta firmware metadata, read-only squashfs root and no UBIFS/overlay mount in both namespaces.
- Exact 0/1/3/4 preserved dynamic UBI volumes and optional dynamic ID 2; current volume must be 265 LEB or absent, free >=64 LEB.
- Read-only mount and classify; unmount before any mutation. Recheck the snapshot and mount safety before removal.
- If OEM shape is confirmed, remove only rootfs_data; create ID 2 using actual remaining space. If absent, create only (no deletion). Verify unchanged other volumes and exact allocation. Initialize the newly created UBIFS by RW mount and unmount.
- A failed mount/unmount is not retried. Unsafe unmount stops preinit. Other failures log and leave standard mount_root/factory_pending handling available; do not claim success. A later boot with absent rootfs_data may perform create-only recovery. A normal OpenWrt overlay or fully allocated volume is not deleted.

## Test on spare AX3000SM

1. Back up settings and data, restore verified OEM firmware, confirm setting persistence. Start UART capture.
2. Install approved r12 Beta Factory with Installer. Do not run Sysupgrade.
3. Look for `SmartSafeHub firstboot storage: REMOVE_OEM overlay_lebs=265`, `CREATE overlay_lebs=...`, `READY overlay_lebs=...` before `mount_root`. A SKIP message means the pilot did not modify that volume.
4. Verify identity schema 6, `ubinfo -a`, `df -h /overlay`, and UBIFS max LEB. Expect actual ~76.8 MiB only for previously observed 704-LEB layout; do not hardcode that capacity.
5. If `SKIP_NOT_OEM`, collect names/types only via `ls -la /overlay /overlay/etc /overlay/etc/econf /overlay/otf` after boot (do not upload config contents). The shape must be investigated before broadening the allowlist. Do not retry destructive operations. The existing optional manual Sysupgrade remains an exceptional fallback.
6. Set a password and Wi-Fi name; install a test app or create a test file, reboot, check UUID and data persist. Verify an ordinary Sysupgrade with settings retention and a smaller existing OpenWrt overlay does not trigger deletion.
7. Restore OEM using existing contract 7 protocol and verify persistence, then repeat Factory installation for 15.x and 16.x. Test interruption on a spare device with UART only.
