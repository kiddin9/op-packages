// Copyright (C) 2022-2026 Sirpdboy <herboy2008@gmail.com>
// Licensed to the public under the Apache License 2.0

'use strict';

import * as fs from 'fs';
import { cursor } from 'uci';

const LOCK_FILE = '/var/lock/partexp.lock';
const LOG_FILE = '/tmp/partexp.log';
const STATUS_FILE = '/tmp/partexp.status';
const CONFIG_FILE = '/etc/config/partexp';

function read_trimmed(path) {
	let v = fs.readfile(path);
	return (type(v) === 'string') ? trim(v) : '';
}

function basename(p) {
	if (type(p) !== 'string' || p === '')
		return '';
	let s = replace(p, /\/+$/, '');
	let idx = rindex(s, '/');
	return (idx >= 0) ? substr(s, idx + 1) : s;
}

function dirname(p) {
	if (type(p) !== 'string' || p === '')
		return '';
	let s = replace(p, /\/+$/, '');
	let idx = rindex(s, '/');
	if (idx < 0)
		return '.';
	if (idx === 0)
		return '/';
	return substr(s, 0, idx);
}

function decode_mount_path(raw) {
	if (type(raw) !== 'string' || raw === '')
		return '';
	let s = replace(raw, '\\040', ' ');
	s = replace(s, '\\011', '\t');
	s = replace(s, '\\012', '\n');
	s = replace(s, '\\134', '\\');
	return s;
}

function has_bin(name) {
	for (let dir in ['/usr/sbin', '/sbin', '/usr/bin', '/bin']) {
		if (fs.stat(dir + '/' + name))
			return true;
	}
	return false;
}

function format_mb(mb) {
	let val = int(mb ?? 0);
	if (val >= 1048576)
		return sprintf('%.2f TB', val / 1048576.0);
	if (val >= 1024)
		return sprintf('%.1f GB', val / 1024.0);
	return sprintf('%d MB', val);
}

function format_bytes(bytes) {
	let b = bytes + 0.0;
	if (b >= 1099511627776.0)
		return sprintf('%.2f TB', b / 1099511627776.0);
	if (b >= 1073741824.0)
		return sprintf('%.2f GB', b / 1073741824.0);
	if (b >= 1048576.0)
		return sprintf('%.1f MB', b / 1048576.0);
	if (b >= 1024.0)
		return sprintf('%.1f KB', b / 1024.0);
	return sprintf('%d B', int(b));
}

function is_pid_alive(pid_str) {
	if (!pid_str || !match(pid_str, /^[0-9]+$/))
		return false;
	if (!fs.stat('/proc/' + pid_str))
		return false;
	let comm = read_trimmed('/proc/' + pid_str + '/comm');
	if (comm !== '' && index(comm, 'partexp') >= 0)
		return true;
	let cmd = fs.readfile('/proc/' + pid_str + '/cmdline') ?? '';
	return (index(cmd, 'partexp') >= 0);
}

function is_task_running() {
	if (!fs.stat(LOCK_FILE))
		return false;
	let pid = read_trimmed(LOCK_FILE);
	if (is_pid_alive(pid))
		return true;
	fs.unlink(LOCK_FILE);
	return false;
}

function get_task_state() {
	if (is_task_running())
		return 'running';
	let st = read_trimmed(STATUS_FILE);
	if (st === 'success' || st === 'need_reboot' || st === 'error')
		return st;
	return 'idle';
}

function is_supported_disk_name(name) {
	if (match(name, /^mmcblk[0-9]+(boot|rpmb)/))
		return false;
	if (match(name, /^(sd[a-z]+|vd[a-z]+|xvd[a-z]+|hd[a-z]+|sata[a-z]+|mmcblk[0-9]+|nvme[0-9]+n[0-9]+)$/))
		return true;
	return false;
}

function detect_disk_bus(dev_name, real_syspath) {
	if (match(dev_name, /^nvme/))
		return 'NVMe';
	if (match(dev_name, /^mmcblk/))
		return 'eMMC/SD';
	if (match(dev_name, /^(vd|xvd)/))
		return 'VirtIO';
	if (type(real_syspath) === 'string' && index(real_syspath, '/usb') >= 0)
		return 'USB';
	return 'SATA/SCSI';
}

function parse_mounts() {
	let by_mp = {};
	let by_mm = {};
	let content = fs.readfile('/proc/self/mountinfo') ?? '';
	for (let line in split(content, '\n')) {
		if (line === '')
			continue;
		let sep = index(line, ' - ');
		if (sep < 0)
			continue;
		let left = split(substr(line, 0, sep), ' ');
		let right = split(substr(line, sep + 3), ' ');
		if (length(left) < 5 || length(right) < 2)
			continue;
		let mm = left[2];
		let mp = decode_mount_path(left[4]);
		let fstype = right[0];
		let src = decode_mount_path(right[1]);
		let sopts = (length(right) >= 3) ? right[2] : '';

		by_mp[mp] = {
			majmin: mm,
			mountpoint: mp,
			fstype: fstype,
			source: src,
			super_opts: sopts
		};
		if (!by_mm[mm])
			by_mm[mm] = [];
		push(by_mm[mm], mp);
	}
	return { by_mp, by_mm };
}

function parse_swaps() {
	let swaps = {};
	let content = fs.readfile('/proc/swaps') ?? '';
	let first = true;
	for (let line in split(content, '\n')) {
		if (first) {
			first = false;
			continue;
		}
		let t = trim(line);
		if (t === '')
			continue;
		let m = match(t, /^([^ \t]+)/);
		if (m) {
			let dev = decode_mount_path(m[1]);
			swaps[dev] = true;
		}
	}
	return swaps;
}

function resolve_backing_syspath(syspath) {
	if (!syspath)
		return '';
	let bname = basename(syspath);
	if (match(bname, /^loop[0-9]+$/)) {
		let bf = read_trimmed('/sys/class/block/' + bname + '/loop/backing_file');
		if (bf !== '' && fs.stat(bf)) {
			let resolved = fs.realpath('/sys/class/block/' + basename(bf));
			if (resolved)
				return resolved;
		}
	}
	return syspath;
}

function parse_block_info() {
	let map = {};
	let fp = fs.popen('/sbin/block info 2>/dev/null', 'r');
	if (!fp)
		return map;
	let out = fp.read('all') ?? '';
	fp.close();

	for (let line in split(out, '\n')) {
		let m = match(line, /^(\/dev\/[^:]+):(.*)$/);
		if (!m)
			continue;
		let dev = m[1];
		let rest = m[2];
		let uuid_m = match(rest, /UUID="([^"]*)"/);
		let label_m = match(rest, /LABEL="([^"]*)"/);
		let type_m = match(rest, /TYPE="([^"]*)"/);
		map[dev] = {
			uuid: uuid_m ? uuid_m[1] : '',
			label: label_m ? label_m[1] : '',
			fstype: type_m ? type_m[1] : ''
		};
	}
	return map;
}

function resolve_system_storage(mounts, blk_map) {
	let root_fstype = '';
	let sys_part_dev = '';
	let sys_part_num = 0;
	let sys_disk_name = '';
	let active_overlay_dev = '';
	let syspath = '';

	let root_m = mounts.by_mp['/'];
	if (root_m)
		root_fstype = root_m.fstype;

	if (root_fstype === 'overlay') {
		let ov_src = '';
		if (root_m && root_m.super_opts) {
			let um = match(root_m.super_opts, /(^|,)upperdir=([^,]+)/);
			if (um)
				ov_src = replace(um[2], /\/upper$/, '');
		}
		if (ov_src === '' || !fs.stat(ov_src)) {
			if (fs.stat('/overlay'))
				ov_src = '/overlay';
			else if (fs.stat('/rom/overlay'))
				ov_src = '/rom/overlay';
		}
		if (ov_src !== '' && mounts.by_mp[ov_src]) {
			let raw_ov_sys = fs.realpath('/sys/dev/block/' + mounts.by_mp[ov_src].majmin);
			let is_loop_ov = raw_ov_sys && match(basename(raw_ov_sys), /^loop[0-9]+$/);
			let ov_sys = resolve_backing_syspath(raw_ov_sys);
			if (ov_sys && !is_loop_ov)
				active_overlay_dev = '/dev/' + basename(ov_sys);
		}
		if (mounts.by_mp['/rom']) {
			syspath = fs.realpath('/sys/dev/block/' + mounts.by_mp['/rom'].majmin);
			syspath = resolve_backing_syspath(syspath);
		}
		if (!syspath && active_overlay_dev !== '')
			syspath = fs.realpath('/sys/class/block/' + basename(active_overlay_dev));
	} else if (root_m) {
		syspath = fs.realpath('/sys/dev/block/' + root_m.majmin);
		syspath = resolve_backing_syspath(syspath);
	}

	if (!syspath && mounts.by_mp['/boot']) {
		syspath = fs.realpath('/sys/dev/block/' + mounts.by_mp['/boot'].majmin);
	}
	if (!syspath) {
		for (let d in blk_map) {
			if (blk_map[d].fstype === 'squashfs') {
				syspath = fs.realpath('/sys/class/block/' + basename(d));
				if (syspath)
					break;
			}
		}
	}

	if (syspath) {
		if (fs.stat(syspath + '/partition')) {
			sys_part_dev = '/dev/' + basename(syspath);
			sys_part_num = int(read_trimmed(syspath + '/partition') || '0');
			sys_disk_name = basename(dirname(syspath));
		} else {
			sys_disk_name = basename(syspath);
		}
	}

	let can_expand_root = (
		(root_fstype === 'ext4' || root_fstype === 'btrfs') &&
		sys_disk_name !== '' && sys_part_dev !== ''
	);

	let protected_devs = {};
	if (sys_part_dev !== '')
		protected_devs[sys_part_dev] = true;
	if (sys_disk_name !== '')
		protected_devs['/dev/' + sys_disk_name] = true;
	if (active_overlay_dev !== '')
		protected_devs[active_overlay_dev] = true;

	for (let mp in ['/', '/rom', '/boot', '/boot/efi', '/efi', '/overlay', '/rom/overlay']) {
		if (!mounts.by_mp[mp])
			continue;
		let psys = fs.realpath('/sys/dev/block/' + mounts.by_mp[mp].majmin);
		psys = resolve_backing_syspath(psys);
		if (psys)
			protected_devs['/dev/' + basename(psys)] = true;
	}

	return {
		root_fstype,
		sys_part_dev,
		sys_part_num,
		sys_disk_name,
		active_overlay_dev,
		can_expand_root,
		protected_devs
	};
}

function build_mounts_overview(mounts) {
	let list = [];
	let candidates = ['/', '/overlay', '/opt', '/tmp'];

	for (let mp in candidates) {
		let minfo = mounts.by_mp[mp];
		if (!minfo && mp !== '/')
			continue;
		if (mp === '/overlay' && mounts.by_mp['/'] && mounts.by_mp['/'].fstype === 'overlay')
			continue;

		let vfs = fs.statvfs(mp);
		if (!vfs || !vfs.blocks)
			continue;

		let frsize = (vfs.frsize || vfs.bsize || 4096) + 0.0;
		let total_b = vfs.blocks * frsize;
		let free_b = vfs.bfree * frsize;
		let avail_b = vfs.bavail * frsize;
		let used_b = total_b - free_b;
		if (used_b < 0)
			used_b = 0;

		let pct = (total_b > 0) ? int((used_b * 100.0) / total_b + 0.5) : 0;
		if (pct > 100)
			pct = 100;

		push(list, {
			mountpoint: mp,
			fstype: minfo ? minfo.fstype : '',
			source: minfo ? minfo.source : '',
			total_human: format_bytes(total_b),
			used_human: format_bytes(used_b),
			avail_human: format_bytes(avail_b),
			percent: pct
		});
	}
	return list;
}

function ensure_uci_config() {
	if (!fs.stat(CONFIG_FILE)) {
		fs.mkdir('/etc/config');
		fs.writefile(CONFIG_FILE,
			"config global 'global'\n" +
			"\toption target_function '/opt'\n" +
			"\toption target_disk ''\n" +
			"\toption keep_config '1'\n" +
			"\toption format_type '0'\n" +
			"\toption custom_mount ''\n" +
			"\toption fs_label ''\n" +
			"\toption wipe_disk '0'\n"
		);
	}
	let ctx = cursor();
	ctx.load('partexp');
	if (!ctx.get('partexp', 'global')) {
		ctx.set('partexp', 'global', 'global');
		ctx.save('partexp');
		ctx.commit('partexp');
	}
	return ctx;
}

function read_saved_config() {
	let ctx = ensure_uci_config();
	return {
		target_function: ctx.get('partexp', 'global', 'target_function') || '/opt',
		target_disk: ctx.get('partexp', 'global', 'target_disk') || '',
		keep_config: ctx.get('partexp', 'global', 'keep_config') || '1',
		format_type: ctx.get('partexp', 'global', 'format_type') || '0',
		custom_mount: ctx.get('partexp', 'global', 'custom_mount') || '',
		fs_label: ctx.get('partexp', 'global', 'fs_label') || '',
		wipe_disk: ctx.get('partexp', 'global', 'wipe_disk') || '0'
	};
}

function validate_and_save_config(args) {
	let tf = trim(args.target_function ?? '');
	let td = trim(args.target_disk ?? '');
	let kc = trim(args.keep_config ?? '1');
	let ft = trim(args.format_type ?? '0');
	let cm = trim(args.custom_mount ?? '');
	let fl = trim(args.fs_label ?? '');
	let wd = trim(args.wipe_disk ?? '0');

	if (tf !== '/' && tf !== '/overlay' && tf !== '/opt' && tf !== '/mnt')
		return { ok: false, message: 'Invalid target_function parameter' };

	if (td !== '' && !match(td, /^[a-zA-Z0-9_-]+$/))
		return { ok: false, message: 'Invalid target_disk parameter' };

	kc = (kc === '1' || kc === 'true' || kc === 'yes') ? '1' : '0';
	wd = (wd === '1' || wd === 'true' || wd === 'yes') ? '1' : '0';
	if (tf === '/')
		wd = '0';

	if (ft === '')
		ft = '0';
	if (ft !== '0' && ft !== 'ext4' && ft !== 'f2fs' && ft !== 'btrfs' && ft !== 'exfat' && ft !== 'ntfs')
		return { ok: false, message: 'Invalid format_type parameter' };

	if (cm !== '') {
		cm = replace(cm, /\/+$/, '');
		if (!match(cm, /^\/(mnt|media|srv)\/[a-zA-Z0-9_-][a-zA-Z0-9._-]*(\/[a-zA-Z0-9_-][a-zA-Z0-9._-]*)*$/))
			return { ok: false, message: 'Custom mount path must be a valid subdirectory under /mnt/, /media/, or /srv/' };
		let lst = fs.lstat(cm);
		if (lst && lst.type === 'lnk')
			return { ok: false, message: 'Custom mount path cannot be a symbolic link' };
	}

	if (fl !== '' && !match(fl, /^[a-zA-Z0-9._-]{1,16}$/))
		return { ok: false, message: 'Filesystem label must be 1-16 alphanumeric characters' };

	let ctx = ensure_uci_config();
	ctx.set('partexp', 'global', 'target_function', tf);
	ctx.set('partexp', 'global', 'target_disk', td);
	ctx.set('partexp', 'global', 'keep_config', kc);
	ctx.set('partexp', 'global', 'format_type', ft);
	ctx.set('partexp', 'global', 'custom_mount', cm);
	ctx.set('partexp', 'global', 'fs_label', fl);
	ctx.set('partexp', 'global', 'wipe_disk', wd);

	if (!ctx.save('partexp') || !ctx.commit('partexp'))
		return { ok: false, message: 'Failed to commit UCI configuration' };

	return { ok: true };
}

const methods = {
	get_devices: {
		call: function() {
			let mounts = parse_mounts();
			let swaps = parse_swaps();
			let blk_map = parse_block_info();
			let sys = resolve_system_storage(mounts, blk_map);
			let cfg = read_saved_config();

			let entries = fs.lsdir('/sys/class/block') || [];
			sort(entries);

			let devices = [];
			for (let dev_name in entries) {
				let bpath = '/sys/class/block/' + dev_name;
				if (fs.stat(bpath + '/partition') || fs.stat(bpath + '/loop') || fs.stat(bpath + '/dm'))
					continue;
				if (!is_supported_disk_name(dev_name))
					continue;
				if (read_trimmed(bpath + '/ro') === '1')
					continue;

				let size_sec_s = read_trimmed(bpath + '/size');
				if (!match(size_sec_s, /^[0-9]+$/))
					continue;
				let size_sectors = int(size_sec_s);
				let size_mb = int(size_sectors / 2048);
				if (size_mb <= 0)
					continue;

				let dev_path = '/dev/' + dev_name;
				let real_sys = fs.realpath(bpath) || bpath;
				let bus = detect_disk_bus(dev_name, real_sys);

				let model = read_trimmed(bpath + '/device/model');
				if (model === '')
					model = read_trimmed(bpath + '/device/name');

				let is_sys = (dev_name === sys.sys_disk_name);
				let has_prot = !!(is_sys || sys.protected_devs[dev_path]);

				let disk_mm = read_trimmed(bpath + '/dev');
				let disk_mps = (disk_mm !== '' && mounts.by_mm[disk_mm]) ? mounts.by_mm[disk_mm] : [];
				let raw_mp = (length(disk_mps) > 0) ? disk_mps[0] : (swaps[dev_path] ? '[SWAP]' : '');
				let disk_binfo = blk_map[dev_path] || {};
				let raw_fstype = disk_binfo.fstype || ((raw_mp !== '' && raw_mp !== '[SWAP]' && mounts.by_mp[raw_mp]) ? mounts.by_mp[raw_mp].fstype : '');
				if (dev_path === sys.active_overlay_dev)
					has_prot = true;

				let sub_entries = fs.lsdir(bpath) || [];
				let part_list = [];
				let max_end_sector = 0;

				for (let sub in sub_entries) {
					let pdir = bpath + '/' + sub;
					if (!fs.stat(pdir + '/partition'))
						continue;
					let pnum = int(read_trimmed(pdir + '/partition') || '0');
					let pstart = int(read_trimmed(pdir + '/start') || '0');
					let psize = int(read_trimmed(pdir + '/size') || '0');

					// Skip 2-sector MBR extended container placeholder entries
					if (psize <= 16)
						continue;

					let pend = pstart + psize;
					if (pend > max_end_sector)
						max_end_sector = pend;

					let pdev = '/dev/' + sub;
					let pmm = read_trimmed(pdir + '/dev');
					let mps = (pmm !== '' && mounts.by_mm[pmm]) ? mounts.by_mm[pmm] : [];
					let mp_str = (length(mps) > 0) ? mps[0] : (swaps[pdev] ? '[SWAP]' : '');

					let binfo = blk_map[pdev] || {};
					let fstype = binfo.fstype || (swaps[pdev] ? 'swap' : '');
					if (fstype === '' && mp_str !== '' && mp_str !== '[SWAP]' && mounts.by_mp[mp_str])
						fstype = mounts.by_mp[mp_str].fstype;

					let is_prot = !!(
						sys.protected_devs[pdev] ||
						(is_sys && sys.sys_part_num > 0 && pnum <= sys.sys_part_num)
					);
					if (is_prot)
						has_prot = true;

					let psize_mb = int(psize / 2048);
					push(part_list, {
						name: sub,
						dev: pdev,
						num: pnum,
						size_mb: psize_mb,
						size_human: format_mb(psize_mb),
						fstype: fstype,
						label: binfo.label || '',
						uuid: binfo.uuid || '',
						mountpoint: mp_str,
						is_active_overlay: (pdev === sys.active_overlay_dev),
						protected: is_prot
					});
				}

				sort(part_list, function(a, b) {
					return a.num - b.num;
				});

				let pcount = length(part_list);
				let free_mb = 0;
				if (pcount === 0)
					free_mb = (raw_fstype !== '') ? 0 : size_mb;
				else if (size_sectors > max_end_sector)
					free_mb = int((size_sectors - max_end_sector) / 2048);

				push(devices, {
					name: dev_name,
					dev: dev_path,
					bus: bus,
					model: model,
					size: size_mb,
					size_human: format_mb(size_mb),
					free_mb: free_mb,
					free_human: format_mb(free_mb),
					is_system: is_sys,
					has_protected: has_prot,
					raw_fstype: (pcount === 0) ? raw_fstype : '',
					raw_mountpoint: (pcount === 0) ? raw_mp : '',
					partitions: pcount,
					part_list: part_list
				});
			}

			return {
				boot_id: read_trimmed('/proc/sys/kernel/random/boot_id'),
				system_disk: (sys.sys_disk_name !== '') ? ('/dev/' + sys.sys_disk_name) : '',
				system_disk_name: sys.sys_disk_name,
				system_part: sys.sys_part_dev,
				active_overlay_dev: sys.active_overlay_dev,
				rootfs_fstype: sys.root_fstype,
				can_expand_root: sys.can_expand_root,
				pkg_mgr: has_bin('apk') ? 'apk' : 'opkg',
				tools: {
					ext4: has_bin('mkfs.ext4'),
					f2fs: has_bin('mkfs.f2fs'),
					btrfs: has_bin('mkfs.btrfs'),
					exfat: has_bin('mkfs.exfat'),
					ntfs: (has_bin('mkfs.ntfs') || has_bin('mkntfs'))
				},
				mounts_overview: build_mounts_overview(mounts),
				config: cfg,
				devices: devices
			};
		}
	},

	get_status: {
		call: function() {
			return {
				running: is_task_running(),
				state: get_task_state(),
				boot_id: read_trimmed('/proc/sys/kernel/random/boot_id')
			};
		}
	},

	get_log: {
		args: {
			position: 'str'
		},
		call: function(req) {
			let args = req.args || {};
			let pos_s = trim(args.position ?? '0');
			let pos = match(pos_s, /^[0-9]+$/) ? int(pos_s) : 0;

			let running = is_task_running();
			let state = get_task_state();

			if (!fs.stat(LOG_FILE)) {
				return {
					log: '',
					running: running,
					complete: !running,
					reset: (pos > 0),
					state: state,
					position: '0'
				};
			}

			let raw = fs.readfile(LOG_FILE) ?? '';
			let total = length(raw);
			let was_reset = false;

			if (pos < 0 || pos > total) {
				pos = 0;
				was_reset = true;
			}

			if (pos === 0 && total > 262144) {
				let start_off = total - 262144;
				let nl_after = index(substr(raw, start_off), '\n');
				pos = (nl_after >= 0) ? (start_off + nl_after + 1) : start_off;
				was_reset = true;
			}

			let end_off = total;
			if (running && end_off > pos) {
				// Snap end_off to the last complete newline to prevent splitting multi-byte UTF-8 characters
				let slice = substr(raw, pos, end_off - pos);
				let last_nl = rindex(slice, '\n');
				if (last_nl >= 0)
					end_off = pos + last_nl + 1;
				else
					end_off = pos;
			}

			let chunk = (end_off > pos) ? substr(raw, pos, end_off - pos) : '';

			return {
				log: chunk,
				running: running,
				complete: !running,
				reset: was_reset,
				state: state,
				position: sprintf('%d', end_off)
			};
		}
	},

	save_config: {
		args: {
			target_function: 'str',
			target_disk: 'str',
			keep_config: 'str',
			format_type: 'str',
			custom_mount: 'str',
			fs_label: 'str',
			wipe_disk: 'str'
		},
		call: function(req) {
			let args = req.args || {};
			if (!args.target_function)
				return { success: false, message: 'Missing target_function parameter' };

			let res = validate_and_save_config(args);
			if (!res.ok)
				return { success: false, message: res.message };

			return { success: true, message: 'Configuration saved' };
		}
	},

	autopart: {
		args: {
			target_function: 'str',
			target_disk: 'str',
			keep_config: 'str',
			format_type: 'str',
			custom_mount: 'str',
			fs_label: 'str',
			wipe_disk: 'str'
		},
		call: function(req) {
			let args = req.args || {};
			if (is_task_running())
				return { success: false, message: 'Another partition operation is already in progress' };

			if (args.target_function) {
				let res = validate_and_save_config(args);
				if (!res.ok)
					return { success: false, message: res.message };
			} else {
				ensure_uci_config();
			}

			fs.mkdir('/var/lock');
			fs.writefile(LOG_FILE, '');
			fs.writefile(STATUS_FILE, 'running\n');

			system('/usr/bin/partexp autopart --from-rpcd </dev/null >>/tmp/partexp.log 2>&1 & echo $! > /var/lock/partexp.lock');
			let pid = read_trimmed(LOCK_FILE);

			return {
				success: true,
				pid: pid,
				message: 'Partition expansion started'
			};
		}
	}
};

return { 'luci.partexp': methods };
