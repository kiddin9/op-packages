# SafeShield statistics: state and journal recovery.
# Loaded together with the other statistics/*.awk modules by safeshield-statsd.

function state_file_updated_at(path,    line, fields, count, meta_seen, meta_updated, expected_queries, expected_blocked, bucket_queries, bucket_blocked) {
	if (path == "") {
		return -1
	}

	meta_seen = 0
	meta_updated = 0
	expected_queries = 0
	expected_blocked = 0
	bucket_queries = 0
	bucket_blocked = 0

	while ((getline line < path) > 0) {
		count = split(line, fields, "\t")
		if (count >= 5 && fields[1] == "meta") {
			meta_seen = 1
			meta_updated = numeric(fields[3], 0)
			expected_queries = numeric(fields[4], 0)
			expected_blocked = numeric(fields[5], 0)
		}
		else if (count >= 4 && fields[1] == "bucket") {
			bucket_queries += numeric(fields[3], 0)
			bucket_blocked += numeric(fields[4], 0)
		}
	}
	close(path)

	if (!meta_seen) {
		return -1
	}
	if (bucket_queries != expected_queries || bucket_blocked != expected_blocked) {
		return -1
	}

	return meta_updated
}

function state_file_generation_id(path,    line, fields, count) {
	if (path == "") {
		return ""
	}
	if ((getline line < path) <= 0) {
		close(path)
		return ""
	}
	close(path)
	count = split(line, fields, "\t")
	if (count < 15 || fields[1] != "meta") {
		return ""
	}
	return decode_state_field(fields[15])
}

function state_file_snapshot_seq(path,    line, fields, count, sequence) {
	if (path == "") {
		return -1
	}

	sequence = -1
	while ((getline line < path) > 0) {
		count = split(line, fields, "\t")
		if (count >= 16 && fields[1] == "meta") {
			sequence = numeric(fields[16], 0)
			break
		}
	}
	close(path)
	return sequence
}

# Read the generation and its reservation together. A reservation alone
# cannot establish that a dataset still exists after a reset.
function read_reservation(path,    line, fields, count) {
	reserved_generation = ""
	reserved_limit = 0
	if (path == "") {
		return
	}
	if ((getline line < path) > 0) {
		count = split(line, fields, "\t")
		if (count >= 3 && fields[1] == "reserve" && numeric(fields[3], 0) > 0) {
			reserved_generation = decode_state_field(fields[2])
			reserved_limit = numeric(fields[3], 0)
		}
	}
	close(path)
}

# Only rank committed transactions. Keep the known candidates and the last
# complete transaction, so an unrelated tail cannot hide matching history.
function scan_journal(path, live, base, reserved,    line, fields, count, txn, gen, seq, stamp, latest, last_seq, last_stamp, stamps, sequences) {
	persistent_journal_snapshot_seq = -1
	persistent_journal_updated_at = -1
	recovery_generation = (live != "") ? live : base
	if (path == "") {
		return
	}
	latest = ""
	last_stamp = -1
	while ((getline line < path) > 0) {
		count = split(line, fields, "\t")
		if (fields[1] == "begin") {
			txn = (count >= 11) ? fields[2] : ""
			gen = (count >= 12) ? decode_state_field(fields[12]) : ""
			seq = (count >= 13) ? numeric(fields[13], 0) : -1
			stamp = numeric(fields[4], 0)
		}
		else if (count >= 2 && fields[1] == "commit" && txn != "" && fields[2] == txn) {
			txn = ""
			latest = gen
			last_seq = seq
			last_stamp = stamp
			if (gen == live || gen == base || gen == reserved) {
				stamps[gen] = stamp
				sequences[gen] = seq
			}
		}
	}
	close(path)
	if (live == "" && reserved != "" && (reserved in stamps)) {
		recovery_generation = reserved
	}
	if (recovery_generation == "") {
		recovery_generation = latest
	}
	if (recovery_generation in stamps) {
		persistent_journal_updated_at = stamps[recovery_generation]
		persistent_journal_snapshot_seq = sequences[recovery_generation]
	}
	else if (recovery_generation == latest && last_stamp >= 0) {
		persistent_journal_updated_at = last_stamp
		persistent_journal_snapshot_seq = last_seq
	}
	journal_generation_conflict = (latest != "" && latest != recovery_generation)
}

function load_state_file(path,    line, fields, count, bucket, key, mac, ip, hostname, client_id, duid, composite) {
	if (path == "") {
		return 0
	}

	while ((getline line < path) > 0) {
		count = split(line, fields, "\t")
		if (count >= 5 && fields[1] == "meta") {
			started_at = numeric(fields[2], 0)
			updated_at = numeric(fields[3], 0)
			total_queries = numeric(fields[4], 0)
			total_blocked = numeric(fields[5], 0)
			if (count >= 6) {
				devices_truncated = numeric(fields[6], 0) ? 1 : 0
			}
			if (count >= 7) {
				persistent_updated_at = numeric(fields[7], 0)
			}
			if (count >= 10) {
				persistence_healthy = numeric(fields[10], 1) ? 1 : 0
			}
			if (count >= 11) {
				persistent_error_count = numeric(fields[11], 0)
			}
			if (count >= 12) {
				persistent_last_error_at = numeric(fields[12], 0)
			}
			if (count >= 13) {
				persistent_compacted_at = numeric(fields[13], 0)
			}
			if (count >= 14) {
				last_journal_completed_bucket = numeric(fields[14], 0)
			}
			if (count >= 15) {
				generation_id = decode_state_field(fields[15])
			}
			if (count >= 16) {
				snapshot_seq = numeric(fields[16], 0)
			}
			if (count >= 17) {
				snapshot_seq_reserved_through = numeric(fields[17], 0)
			}
			loaded_state = 1
		}
		else if (count >= 8 && fields[1] == "source") {
			source_instance_id = decode_state_field(fields[2])
			source_transport_scope = decode_state_field(fields[3])
			source_client_capacity = numeric(fields[4], 0)
			source_tracked_clients = numeric(fields[5], 0)
			source_untracked_queries = numeric(fields[6], 0)
			source_total_queries = numeric(fields[7], 0)
			source_total_blocked = numeric(fields[8], 0)
			source_available = (count >= 9 && numeric(fields[9], 0)) ? 1 : 0
			source_error_count = (count >= 10) ? numeric(fields[10], 0) : 0
			source_last_error_at = (count >= 11) ? numeric(fields[11], 0) : 0
			source_untracked_blocked = (count >= 12) ? numeric(fields[12], 0) : 0
			source_initialized = (source_instance_id != "") ? 1 : 0
		}
		else if (count >= 4 && fields[1] == "source_client") {
			key = decode_state_field(fields[2])
			if (key != "") {
				source_client_queries[key] = numeric(fields[3], 0)
				source_client_blocked[key] = numeric(fields[4], 0)
			}
		}
		else if (count >= 4 && fields[1] == "bucket") {
			bucket = numeric(fields[2], 0)
			if (bucket > 0) {
				queries[bucket] = numeric(fields[3], 0)
				blocked[bucket] = numeric(fields[4], 0)
			}
		}
		else if (count >= 7 && fields[1] == "device") {
			key = decode_state_field(fields[2])
			mac = decode_state_field(fields[3])
			ip = decode_state_field(fields[4])
			hostname = decode_state_field(fields[5])
			client_id = (count >= 8) ? decode_state_field(fields[8]) : ""
			duid = (count >= 9) ? decode_state_field(fields[9]) : ""
			register_device(key, mac, ip, hostname, client_id, duid)
		}
		else if (count >= 5 && fields[1] == "device_bucket") {
			key = decode_state_field(fields[2])
			bucket = numeric(fields[3], 0)
			if (key != "" && bucket > 0) {
				key = register_device(key, "", "", "")
				if (key != "") {
					composite = device_bucket_key(key, bucket)
					device_hour_queries[composite] += numeric(fields[4], 0)
					device_hour_blocked[composite] += numeric(fields[5], 0)
				}
			}
		}
	}
	close(path)
	return loaded_state
}

function load_journal_file(path, min_updated_at, min_snapshot_seq, expected_generation,    line, fields, count, line_no, current_txn, current_start, active_end, txn_updated, txn_started, txn_truncated, txn_completed, txn_healthy, txn_error_count, txn_last_error, txn_generation_id, txn_snapshot_seq, txn_snapshot_reserved, key, mac, ip, hostname, client_id, duid, bucket, composite, committed_end) {
	if (path == "") {
		return 0
	}

	# First pass records only complete transaction ranges. A power loss can leave
	# a partial append at the tail (or before a later retry); those records must
	# never be replayed unless their matching commit marker is present.
	line_no = 0
	current_txn = ""
	current_start = 0
	while ((getline line < path) > 0) {
		line_no++
		count = split(line, fields, "\t")
		if (fields[1] == "begin" && count < 11) {
			current_txn = ""
			continue
		}
		if (count >= 11 && fields[1] == "begin") {
			current_txn = fields[2]
			current_start = line_no
		}
		else if (count >= 2 && fields[1] == "commit" && current_txn != "" && fields[2] == current_txn) {
			committed_end[current_start] = line_no
			current_txn = ""
			current_start = 0
		}
	}
	close(path)

	line_no = 0
	current_txn = ""
	active_end = 0
	while ((getline line < path) > 0) {
		line_no++
		count = split(line, fields, "\t")
		if (fields[1] == "begin" && count < 11) {
			current_txn = ""
			continue
		}
		if (count >= 11 && fields[1] == "begin") {
			current_txn = fields[2]
			active_end = committed_end[line_no] + 0
			if (active_end <= 0) {
				current_txn = ""
				continue
			}
			txn_updated = numeric(fields[4], 0)
			txn_started = numeric(fields[5], 0)
			txn_truncated = numeric(fields[6], 0) ? 1 : 0
			txn_completed = numeric(fields[8], 0)
			txn_healthy = numeric(fields[9], 1) ? 1 : 0
			txn_error_count = numeric(fields[10], 0)
			txn_last_error = numeric(fields[11], 0)
			txn_generation_id = (count >= 12) ? decode_state_field(fields[12]) : ""
			if (expected_generation != "" && txn_generation_id != expected_generation) {
				current_txn = ""
				continue
			}
			txn_snapshot_seq = (count >= 13) ? numeric(fields[13], 0) : 0
			txn_snapshot_reserved = (count >= 14) ? numeric(fields[14], 0) : 0

			# Schema-v3 journal transactions carry generation-scoped snapshot_seq.
			# Prefer it over wall-clock timestamps so a backward NTP correction does
			# not make a newer committed transaction look older than the base state.
			if (min_snapshot_seq >= 0 && txn_snapshot_seq > 0) {
				if (txn_snapshot_seq <= min_snapshot_seq) {
					current_txn = ""
					active_end = 0
					continue
				}
			}
			else if (min_updated_at >= 0 && txn_updated <= min_updated_at) {
				current_txn = ""
				active_end = 0
				continue
			}
			continue
		}
		if (current_txn == "" || line_no > active_end) {
			continue
		}
		if (count >= 4 && fields[1] == "bucket") {
			bucket = numeric(fields[2], 0)
			if (bucket > 0) {
				queries[bucket] = numeric(fields[3], 0)
				blocked[bucket] = numeric(fields[4], 0)
			}
			continue
		}
		if (count >= 5 && fields[1] == "device") {
			key = decode_state_field(fields[2])
			mac = decode_state_field(fields[3])
			ip = decode_state_field(fields[4])
			hostname = decode_state_field(fields[5])
			client_id = (count >= 6) ? decode_state_field(fields[6]) : ""
			duid = (count >= 7) ? decode_state_field(fields[7]) : ""
			register_device(key, mac, ip, hostname, client_id, duid)
			continue
		}
		if (count >= 5 && fields[1] == "device_bucket") {
			key = decode_state_field(fields[2])
			bucket = numeric(fields[3], 0)
			if (key != "" && bucket > 0) {
				key = register_device(key, "", "", "")
				if (key != "") {
					composite = device_bucket_key(key, bucket)
					device_hour_queries[composite] = numeric(fields[4], 0)
					device_hour_blocked[composite] = numeric(fields[5], 0)
				}
			}
			continue
		}
		if (count >= 2 && fields[1] == "delete_device") {
			key = decode_state_field(fields[2])
			if (key != "") {
				journal_replaying = 1
				remove_device(key)
				journal_replaying = 0
			}
			continue
		}
		if (count >= 2 && fields[1] == "commit" && fields[2] == current_txn && line_no == active_end) {
			if (txn_started > 0) {
				started_at = txn_started
			}
			if (txn_generation_id != "") {
				generation_id = txn_generation_id
			}
			if (txn_snapshot_seq > snapshot_seq) {
				snapshot_seq = txn_snapshot_seq
			}
			if (txn_snapshot_reserved > snapshot_seq_reserved_through) {
				snapshot_seq_reserved_through = txn_snapshot_reserved
			}
			devices_truncated = txn_truncated
			if (txn_completed > last_journal_completed_bucket) {
				last_journal_completed_bucket = txn_completed
			}
			persistent_updated_at = txn_updated
			persistence_healthy = txn_healthy
			persistent_error_count = txn_error_count
			persistent_last_error_at = txn_last_error
			updated_at = txn_updated
			loaded_state = 1
			current_txn = ""
			active_end = 0
		}
	}
	close(path)
	journal_replaying = 0
	return loaded_state
}
