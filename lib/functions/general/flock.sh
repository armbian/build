#!/usr/bin/env bash
#
# SPDX-License-Identifier: GPL-2.0
#
# Copyright (c) 2013-2026 Igor Pecovnik, igor@armbian.com
#
# This file is a part of the Armbian Build Framework
# https://github.com/armbian/build/

# Take an exclusive flock on an open fd. While another process holds it, report every interval
# seconds until it is free, or fail after max_wait seconds (0: wait as long as it takes).
# Call: wait_for_flock fd "what is waited for" [interval=10] [max_wait=0]
function wait_for_flock() {
	declare fd="${1}" what="${2}"
	declare -i interval="${3:-10}" max_wait="${4:-0}" since="${SECONDS}"

	if flock -n "${fd}"; then
		display_alert "Lock obtained" "${what}" "debug"
		return 0
	fi

	display_alert "Waiting for lock" "${what}" "info"
	until flock -w "${interval}" "${fd}"; do
		display_alert "Still waiting for lock" "waited $((SECONDS - since))s; Ctrl+C to abort" "warn"
		if [[ "${max_wait}" -gt 0 && $((SECONDS - since)) -ge "${max_wait}" ]]; then
			display_alert "Lock wait timeout" "exceeded ${max_wait}s: ${what}" "err"
			exit_with_error "flock() timed out after $((SECONDS - since))s" "${what}"
		fi
	done
	display_alert "Lock obtained after waiting" "$((SECONDS - since))s" "info"
}
