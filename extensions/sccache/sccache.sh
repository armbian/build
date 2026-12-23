# shellcheck shell=bash
# @description Compile-cache backend that wraps kernel, U-Boot, ATF and Crust compiles in sccache. Enable only one compile-cache backend at a time. The `SCCACHE_*` variables select the store: local disk (default), WebDAV, S3, Redis and others. `SCCACHE_DISCOVERY=yes` takes a server announced on the local network.
#
# SPDX-License-Identifier: GPL-2.0
# Copyright (c) 2013-2026 Igor Pecovnik, igor@armbian.com
# This file is a part of the Armbian Build Framework https://github.com/armbian/build/
#
# Compile-cache backend: sccache (https://github.com/mozilla/sccache).
#
# Wraps compiler invocations for kernel / u-boot / ATF / Crust through the
# `sccache` binary. Same wiring shape as extensions/ccache.sh — it implements
# compile_prepare_vars (env exports), compile_wrapper_pre/_post (stats), and
# per-artifact *_make_config hooks that point the `env -i` make environments
# at the saved sccache environment.
#
# The backend is whatever the SCCACHE_* environment selects, as documented by
# sccache; the default is the local disk under ${SRC}/cache/sccache.
#
# Enable explicitly via ENABLE_EXTENSIONS=sccache; the legacy USE_CCACHE
# toggle enables no backend.
#
# Mutually exclusive with extensions/ccache.sh: each backend registers in
# COMPILE_CACHE_BACKENDS and core rejects more than one.

declare -g SCCACHE_VERSION=${SCCACHE_VERSION:-0.21.0} # https://github.com/mozilla/sccache/releases

# Prefixes of what sccache reads (docs/Configuration.md, docs/Gcs.md): its own
# settings, the S3, GCS, Azure, OSS and COS credentials, and the GitHub Actions cache runtime.
declare -g -a __ext_sccache_env_prefixes=(SCCACHE_ AWS_ GOOGLE_ ACTIONS_ AZURE_ ALIBABA_CLOUD_ TENCENTCLOUD_)

function _ext_sccache_env_vars() {
	local prefix var
	for prefix in "${__ext_sccache_env_prefixes[@]}"; do
		for var in $(compgen -v "${prefix}" || true); do
			[[ -n "${!var}" ]] && echo "${var}"
		done
	done
	return 0
}

# `env -i make` drops the environment, so the shim restores it from this file.
# Rewritten whenever the extension changes a variable.
function _ext_sccache_write_env_file() {
	# It holds cache credentials, so it is not in WORKDIR, which PRESERVE_WORKDIR=yes keeps after the build.
	export ARMBIAN_SCCACHE_ENV="${__ext_sccache_run_dir}/env"
	local var val tmp
	tmp="$(mktemp "${ARMBIAN_SCCACHE_ENV}.XXXXXX")"
	for var in $(_ext_sccache_env_vars); do
		val="${!var}"
		printf "export %s='%s'\n" "${var}" "${val//\'/\'\\\'\'}"
	done > "${tmp}"
	# sccache binds a startup socket in TMPDIR; the build's TMPDIR is WORKDIR, which can be too long for one.
	printf "export TMPDIR='%s'\n" "${__ext_sccache_run_dir}" >> "${tmp}"
	mv -f "${tmp}" "${ARMBIAN_SCCACHE_ENV}"
}

# Set address variables, whose loopback host must become host.docker.internal in Docker.
function _ext_sccache_endpoint_vars() {
	local var
	for var in $(_ext_sccache_env_vars); do
		case "${var}" in
			*ENDPOINT* | *_URL | SCCACHE_REDIS | SCCACHE_MEMCACHED) echo "${var}" ;;
		esac
	done
	return 0
}

function extension_prepare_config__sccache() {
	# Configuration-only commands (config-dump-json) compile nothing: no download, no write to cache/tools.
	if [[ "${CONFIG_DEFS_ONLY}" == "yes" ]]; then
		return 0
	fi
	_ext_sccache_bootstrap_binary
}

# Download + verify the pinned sccache binary into cache/tools/sccache/,
# and overlay it with a thin shim — both named "sccache". The real binary
# stays in the versioned ${bin_dir}; the shim lives in ${bin_dir}/shim (added
# to PATH) and references it by absolute path. Idempotent: fast path skips
# when both files are in place.
#
# Naming: the shim's filename MUST be "sccache" (not "sccache-wrap" or
# similar). The u-boot top-level Makefile parses CROSS_COMPILE with a
# sed expression that matches optional "<word>ccache <space>" before the
# target prefix; a dash in the wrapper name pollutes that capture group
# and breaks MK_ARCH/HOST_ARCH detection (lib/efi_loader breaks with
# "operator '==' has no left operand" / #error Unsupported Host
# architecture). See u-boot Makefile lines ~230-245.
function _ext_sccache_bootstrap_binary() {
	local ver="v${SCCACHE_VERSION}"
	local triple
	triple="$(_ext_sccache_host_triple)" ||
		exit_with_error "${EXTENSION}: no sccache release for this host architecture" "$(uname -m)"

	local tools_dir="${SRC}/cache/tools/sccache"
	local bin_dir="${tools_dir}/sccache-${ver}-${triple}"
	local real="${bin_dir}/sccache"
	# Per version, so concurrent builds on different pins keep their own shim.
	local shim_dir="${bin_dir}/shim"
	local shim="${shim_dir}/sccache"

	declare -g __ext_sccache_bin_dir="${shim_dir}"

	mkdir -p "${tools_dir}" "${shim_dir}"
	_ext_sccache_write_cachedir_tag "${tools_dir}"

	# Fast path: the binary is present. The shim is always rewritten, cache/tools may hold one from an older extension.
	if [[ -x "${real}" ]]; then
		_ext_sccache_write_shim "${shim}" "${real}"
		display_alert "${EXTENSION}: cached sccache binary" "${ver} (${triple})" "cachehit"
		return 0
	fi

	if [[ "${OFFLINE_WORK}" == "yes" && ! -x "${real}" ]]; then
		exit_with_error "${EXTENSION}: cannot bootstrap sccache" \
			"OFFLINE_WORK=yes but binary missing at ${real} — run once online or pre-seed cache/tools/sccache/"
	fi

	if [[ ! -x "${real}" ]]; then
		mkdir -p "${bin_dir}"
		local url="https://github.com/mozilla/sccache/releases/download/${ver}/sccache-${ver}-${triple}.tar.gz"
		# A private scratch dir per build and an atomic rename into place, so
		# concurrent first-time builds never read each other's partial files.
		local tmp
		tmp="$(mktemp -d "${bin_dir}/.download-XXXXXX")"
		local tarball="${tmp}/sccache.tar.gz"

		display_alert "${EXTENSION}: downloading sccache" "${ver} (${triple})" "info"
		run_host_command_logged curl --fail --location --silent --show-error --output "${tarball}" "${url}" ||
			{
				rm -rf "${tmp}"
				exit_with_error "${EXTENSION}: failed to download" "${url}"
			}
		# Each release publishes the tarball's checksum next to it, as a bare hash.
		run_host_command_logged curl --fail --location --silent --show-error --output "${tarball}.sha256" "${url}.sha256" ||
			{
				rm -rf "${tmp}"
				exit_with_error "${EXTENSION}: failed to download" "${url}.sha256"
			}

		local sha got
		sha="$(awk '{print $1; exit}' "${tarball}.sha256")"
		got="$(sha256sum "${tarball}" | awk '{print $1}')"
		if [[ -z "${sha}" || "${got}" != "${sha}" ]]; then
			rm -rf "${tmp}"
			exit_with_error "${EXTENSION}: SHA256 mismatch" "expected ${sha}, got ${got}"
		fi

		run_host_command_logged tar -xzf "${tarball}" -C "${tmp}" --strip-components=1 "sccache-${ver}-${triple}/sccache" ||
			{
				rm -rf "${tmp}"
				exit_with_error "${EXTENSION}: tar extract failed" "${tarball}"
			}
		chmod +x "${tmp}/sccache"
		mv -f "${tmp}/sccache" "${real}"
		rm -rf "${tmp}"
	fi

	_ext_sccache_write_shim "${shim}" "${real}"
	display_alert "${EXTENSION}: installed sccache" "${ver} (${triple})" "ext"
}

# Concurrent builds share the shim and wrappers; a rename never exposes a half-written script.
function _ext_sccache_install_script() {
	local dst="$1" tmp
	tmp="$(mktemp "${dst}.XXXXXX")"
	cat > "${tmp}"
	chmod 0755 "${tmp}"
	mv -f "${tmp}" "${dst}"
}

# CROSS_COMPILE='sccache <prefix>-' puts sccache in front of ld, ar, strip and the like too, and sccache
# fails on tools that are not compilers. ccache passes them through, so the shim does the same.
function _ext_sccache_write_shim() {
	local shim="$1" real="$2"
	_ext_sccache_install_script "${shim}" <<- SCCACHE_SHIM
		#!/bin/sh
		# Auto-generated by extensions/sccache/sccache.sh — do not edit.
		# REAL=${real}
		[ -r "\${ARMBIAN_SCCACHE_ENV:-}" ] && . "\${ARMBIAN_SCCACHE_ENV}"
		case "\$1" in
		    -*) exec "${real}" "\$@" ;;
		esac
		b=\${1##*/}
		case "\$b" in
		    *-gcc | *-g++ | *-cc | *-c++ | *-clang | *-clang++ \\
		        | gcc | g++ | cc | c++ | clang | clang++ | rustc)
		        # Sources with .incbin must not be cached. The assembler inserts the named file into the object,
		        # but the preprocessor leaves the directive as is, so sccache hashes the file's name and not its
		        # contents. When only that file changes, sccache returns the object with the old contents, and the
		        # build succeeds. In the kernel this affects the config in /proc/config.gz (kernel/configs.c), the
		        # vDSO (vdso-wrap.S) and the trusted certificates (system_certificates.S). ccache does not cache
		        # such sources either.
		        for f in "\$@"; do
		            case "\$f" in
		                *.c | *.S | *.s | *.cc | *.cpp)
		                    grep -qs '[.]incbin' "\$f" && exec "\$@" ;;
		            esac
		        done
		        exec "${real}" "\$@" ;;
		    *)
		        exec "\$@" ;;
		esac
	SCCACHE_SHIM
}

# HOSTCC/HOSTCXX in kernel and u-boot are bare gcc/g++, outside CROSS_COMPILE;
# ccache catches them via /usr/lib/ccache, these wrappers in front of PATH likewise.
function _ext_sccache_write_host_cc_wrappers() {
	local dir="$1" name real
	for name in gcc g++ cc c++; do
		real="$(PATH="${PATH//"${dir}:"/}" command -v "${name}")" || continue
		_ext_sccache_install_script "${dir}/${name}" <<- SCCACHE_HOST_CC
			#!/bin/sh
			# Auto-generated by extensions/sccache/sccache.sh — do not edit.
			exec "${dir}/sccache" "${real}" "\$@"
		SCCACHE_HOST_CC
	done
	return 0
}

# Write a Cache Directory Tagging Standard marker so tools like
# `tar --exclude-caches`, Borg, Restic, Duplicity, rsync filters and
# similar skip the directory during backups / archival. Spec:
# https://bford.info/cachedir/  — the first 43 bytes must be the exact
# `Signature: 8a477f597d28d172789f06886806bc55` line.
function _ext_sccache_write_cachedir_tag() {
	local dir="$1"
	local tag="${dir}/CACHEDIR.TAG"
	[[ -f "${tag}" ]] && return 0
	mkdir -p "${dir}"
	cat > "${tag}" <<- 'CACHEDIR_TAG'
		Signature: 8a477f597d28d172789f06886806bc55
		# This file is a cache directory tag created by the Armbian
		# sccache extension. For information about cache directory tags
		# see https://bford.info/cachedir/
	CACHEDIR_TAG
}

# Print the Rust target triple in the name of the release file for this host; return 1 if there is none.
function _ext_sccache_host_triple() {
	case "$(uname -m)" in
		x86_64 | amd64) echo "x86_64-unknown-linux-musl" ;;
		aarch64 | arm64) echo "aarch64-unknown-linux-musl" ;;
		armv7l | armv7) echo "armv7-unknown-linux-musleabi" ;;
		i686 | i386) echo "i686-unknown-linux-musl" ;;
		riscv64) echo "riscv64gc-unknown-linux-musl" ;;
		loongarch64) echo "loongarch64-unknown-linux-musl" ;;
		s390x) echo "s390x-unknown-linux-musl" ;;
		*) return 1 ;;
	esac
}

# Main env setup. Runs from prepare_compilation_vars — late enough for
# extension config to settle, early enough for ${CCACHE} substitution
# inside run_*_make_internal to see the exported value.
function compile_prepare_vars__sccache() {
	COMPILE_CACHE_BACKENDS+=("sccache")

	# Core prefixes ${CCACHE} to the compiler for kernel, u-boot, ATF and Crust.
	export CCACHE="sccache"
	if [[ -n "${__ext_sccache_bin_dir}" ]]; then
		_ext_sccache_write_host_cc_wrappers "${__ext_sccache_bin_dir}"
		export PATH="${__ext_sccache_bin_dir}:${PATH}"
	fi

	if [[ "${ARMBIAN_RUNNING_IN_CONTAINER}" != "yes" ]]; then
		_ext_sccache_discover_backend native
	fi

	local var
	# The container applies config and CLI values again, so loopback endpoints
	# are rewritten here; the host hook only adds the host-gateway mapping.
	if [[ "${ARMBIAN_RUNNING_IN_CONTAINER}" == "yes" ]]; then
		for var in $(_ext_sccache_endpoint_vars); do
			_ext_sccache_rewrite_loopback "${var}" || true
		done
	fi

	# Keep the local disk cache on the build tree's volume, like ccache's ${SRC}/cache/ccache.
	# The disk backend and the disk level of a chain use it; a remote-only backend ignores it.
	export SCCACHE_DIR="${SCCACHE_DIR:-${COMPILE_CACHE_DIR:-${SRC}/cache/sccache}}"
	# Set here and not when the extension loads, so that configs loaded later can set COMPILE_CACHE_SIZE.
	export SCCACHE_CACHE_SIZE="${SCCACHE_CACHE_SIZE:-${COMPILE_CACHE_SIZE:-5G}}"
	# Each build owns its daemon, so that stopping it never stops the daemon of another build or of the user.
	# Its socket is in a private directory under /tmp: WORKDIR can be too long for a socket path.
	declare -g __ext_sccache_run_dir
	__ext_sccache_run_dir="$(mktemp -d /tmp/armbian-sccache.XXXXXX)"
	add_cleanup_handler _ext_sccache_stop_server
	export SCCACHE_SERVER_UDS="${__ext_sccache_run_dir}/socket"
	_ext_sccache_write_env_file

	if _ext_sccache_disk_used; then
		_ext_sccache_lock_local_cache
	fi
	local disk_only=no
	if _ext_sccache_disk_only; then
		disk_only=yes
	fi
	# No idle exit, so it lasts until the kernel build; stopped at build exit.
	SCCACHE_IDLE_TIMEOUT="${SCCACHE_IDLE_TIMEOUT:-0}" sccache --start-server > /dev/null 2>&1 || true

	# Without the probe there is no fallback to the local disk: if the server is down, a single
	# backend fails every compile, and a chain goes on without that level.
	if [[ "${disk_only}" != "yes" && "${COMPILE_CACHE_SKIP_PROBE}" != "yes" && "${SCCACHE_SKIP_PROBE}" != "yes" ]]; then
		_ext_sccache_probe_backend
	fi
}

function _ext_sccache_stop_server() {
	sccache --stop-server > /dev/null 2>&1 || true
	rm -rf "${__ext_sccache_run_dir}"
}

# Same true values as sccache's bool_from_env_var.
function _ext_sccache_gha_configured() {
	[[ -n "${SCCACHE_GHA_VERSION}" ]] && return 0
	case "${SCCACHE_GHA_ENABLED,,}" in
		true | on | 1) return 0 ;;
	esac
	return 1
}

# Set variables of the remote backends (docs/Configuration.md, "cache configs"). Passwords and tokens
# are included: discovery must not send them to a server the user did not name.
function _ext_sccache_remote_vars() {
	local var
	for var in $(_ext_sccache_env_vars); do
		case "${var}" in
			SCCACHE_GHA_ENABLED) _ext_sccache_gha_configured && echo "${var}" ;;
			SCCACHE_BUCKET | SCCACHE_ENDPOINT | SCCACHE_REGION | SCCACHE_S3_* | SCCACHE_REDIS* | \
				SCCACHE_MEMCACHED* | SCCACHE_GCS_* | SCCACHE_AZURE_* | SCCACHE_GHA_* | SCCACHE_WEBDAV_* | \
				SCCACHE_OSS_* | SCCACHE_COS_* | SCCACHE_MULTILEVEL_*)
				echo "${var}"
				;;
		esac
	done
	return 0
}

# With SCCACHE_DISCOVERY=yes, take the cache server from its DNS-SD announcement (_sccache._tcp; TXT records
# in README.server-setup.md) when the user named none. Run on the host: mDNS does not reach the build container.
# Opt-in, because whoever can announce a server supplies the compiled objects.
# "native": sccache runs on this host and reads its default config file, which the container does not see.
function _ext_sccache_discover_backend() {
	if [[ "${SCCACHE_DISCOVERY}" != "yes" ]]; then
		return 0
	fi
	local conf_file="${XDG_CONFIG_HOME:-${HOME}/.config}/sccache/config"
	if [[ "${1:-}" == "native" && -z "${SCCACHE_CONF}" && -f "${conf_file}" ]]; then
		display_alert "${EXTENSION}: no cache server discovery" "${conf_file} exists" "info"
		return 0
	fi
	local var
	for var in ${SCCACHE_CONF:+SCCACHE_CONF} $(_ext_sccache_remote_vars); do
		if [[ "${var}" != SCCACHE_MULTILEVEL_* ]]; then
			display_alert "${EXTENSION}: no cache server discovery" "${var} is set" "info"
			return 0
		fi
	done

	# A chain starts only if all its levels are configured, so look for those it names.
	# Without a chain one server is enough, in the order sccache itself picks among several backends.
	local type chain=",${SCCACHE_MULTILEVEL_CHAIN//[[:space:]]/},"
	chain="${chain,,}"
	local -a wanted=()
	for type in s3 redis webdav; do
		if [[ "${chain}" == ",," || "${chain}" == *",${type},"* ]]; then
			wanted+=("${type}")
		fi
	done
	if [[ ${#wanted[@]} -eq 0 ]]; then
		return 0
	fi

	if ! command -v avahi-browse > /dev/null; then
		display_alert "${EXTENSION}: no cache server discovery" "avahi-browse is not installed (package avahi-utils)" "wrn"
		return 0
	fi

	# Resolved lines: =;interface;protocol;name;type;domain;hostname;address;port;"txt" "txt"…
	local status proto address port txt defect
	local -A servers=() txts=()
	while IFS=';' read -r status _ proto _ _ _ _ address port txt; do
		if [[ "${status}" == "=" && "${proto}" == "IPv4" && "${txt}" =~ \"type=(redis|s3|webdav)\" ]]; then
			type="${BASH_REMATCH[1]}"
			if [[ " ${wanted[*]} " != *" ${type} "* || -n "${servers[${type}]:-}" ]]; then
				continue
			fi
			defect="$(_ext_sccache_announcement_defect "${type}" "${txt}")"
			if [[ -n "${defect}" ]]; then
				display_alert "${EXTENSION}: ignoring announced cache server" "${type} at ${address}:${port}: ${defect}" "wrn"
				continue
			fi
			servers[${type}]="${address}:${port}"
			txts[${type}]="${txt}"
		fi
	done < <(timeout 5 avahi-browse -rpt _sccache._tcp 2> /dev/null | LC_ALL=C sort || true)

	local used=""
	for type in "${wanted[@]}"; do
		if [[ -z "${servers[${type}]:-}" ]]; then
			if [[ "${chain}" != ",," ]]; then
				display_alert "${EXTENSION}: no announced cache server" "${type}, named in SCCACHE_MULTILEVEL_CHAIN" "wrn"
			fi
			continue
		fi
		# An announcement carries no S3 credentials, so without a chain S3 is taken only if the user has some.
		if [[ "${type}" == "s3" && "${chain}" == ",," && -z "${AWS_ACCESS_KEY_ID}${AWS_PROFILE}" ]]; then
			continue
		fi
		_ext_sccache_use_announced "${type}" "${servers[${type}]}" "${txts[${type}]}"
		display_alert "${EXTENSION}: discovered cache server" "${type} at ${servers[${type}]}" "info"
		used="${type}"
		if [[ "${chain}" == ",," ]]; then
			break
		fi
	done
	if [[ "${chain}" == ",," && -z "${used}" ]]; then
		display_alert "${EXTENSION}: no usable cache server announced" "using the local disk" "wrn"
	fi
	return 0
}

# Print why an announcement cannot be used, nothing if it can.
function _ext_sccache_announcement_defect() {
	local type="$1" txt="$2"
	if [[ "${type}" == "s3" && ! "${txt}" =~ \"bucket=[^\"]+\" ]]; then
		echo "no bucket= record"
	fi
	# Appended to host:port, a path without the slash can change the host: "@other.host/".
	if [[ "${type}" == "webdav" && "${txt}" =~ \"path=([^/\"][^\"]*)\" ]]; then
		printf 'path=%q does not start with "/"\n' "${BASH_REMATCH[1]}"
	fi
	return 0
}

# Set the variables of one backend from its announced address and TXT records.
function _ext_sccache_use_announced() {
	local type="$1" server="$2" txt="$3"
	case "${type}" in
		redis)
			export SCCACHE_REDIS_ENDPOINT="redis://${server}"
			if [[ "${txt}" =~ \"password=([^\"]+)\" ]]; then
				export SCCACHE_REDIS_PASSWORD="${BASH_REMATCH[1]}"
			fi
			;;
		s3)
			export SCCACHE_ENDPOINT="http://${server}"
			if [[ "${txt}" =~ \"bucket=([^\"]+)\" ]]; then
				export SCCACHE_BUCKET="${BASH_REMATCH[1]}"
			fi
			if [[ "${txt}" =~ \"region=([^\"]+)\" ]]; then
				export SCCACHE_REGION="${BASH_REMATCH[1]}"
			fi
			;;
		webdav)
			local path="/"
			if [[ "${txt}" =~ \"path=([^\"]+)\" ]]; then
				path="${BASH_REMATCH[1]}"
			fi
			export SCCACHE_WEBDAV_ENDPOINT="http://${server}${path}"
			;;
	esac
	return 0
}

# Whether sccache's storage includes the local disk, as sccache reports it. Call with the server
# stopped: the stats then come from the configuration without opening the cache. Unsure means yes.
function _ext_sccache_disk_used() {
	local stats rc=0
	stats="$(sccache --show-stats --stats-format=json 2> /dev/null)" || return 0
	jq -e '(.cache_location | startswith("Local disk")) or any(.stats.multi_level[]?; .name | endswith("(disk)"))' \
		<<< "${stats}" > /dev/null 2>&1 || rc=$?
	((rc != 1))
}

# Whether the local disk is sccache's only storage. Asks sccache like _ext_sccache_disk_used, because a server
# can also come from SCCACHE_CONF or ~/.config/sccache/config. Unsure means no.
function _ext_sccache_disk_only() {
	sccache --show-stats --stats-format=json 2> /dev/null |
		jq -e '[.stats.multi_level[]?.name] as $levels | if $levels == [] then .cache_location | startswith("Local disk")
			else all($levels[]; endswith("(disk)")) end' > /dev/null 2>&1
}

# sccache supports one server per local cache dir (docs/Local.md); concurrent
# builds on one host would race on it, so the later one waits. Held until exit.
# The lock is on the directory itself: sccache evicts foreign files in it like cache entries.
function _ext_sccache_lock_local_cache() {
	[[ -n "${__ext_sccache_lock_fd:-}" ]] && return 0
	mkdir -p "${SCCACHE_DIR}"
	exec {__ext_sccache_lock_fd}< "${SCCACHE_DIR}" ||
		exit_with_error "${EXTENSION}: cannot open the cache directory" "${SCCACHE_DIR}"
	wait_for_flock "${__ext_sccache_lock_fd}" "${EXTENSION}: local cache ${SCCACHE_DIR}; a remote-only backend allows parallel builds" 60
}

# Compile a file no cache holds yet and read the stats; on an error or a level that never answers, use the local disk.
# sccache refuses to start when a single remote fails its startup check, and a chain turns a dead level's failures into misses.
function _ext_sccache_probe_backend() {
	# Skip the host-cc wrappers in front of PATH: they would call sccache again.
	local cc probe_path="${PATH//"${__ext_sccache_bin_dir}:"/}"
	cc="$(PATH="${probe_path}" command -v cc 2> /dev/null || PATH="${probe_path}" command -v gcc 2> /dev/null || true)"
	if [[ -z "${cc}" ]]; then
		display_alert "${EXTENSION}: backend probe skipped" "no host C compiler in PATH" "wrn"
		return 0
	fi

	local probe_dir
	probe_dir="$(mktemp -d -t sccache-probe-XXXXXX)" || return 0
	local probe_c="${probe_dir}/probe.c"
	# A miss makes sccache write the result to every level.
	printf 'int armbian_sccache_probe_%s_%s;\n' "${EPOCHREALTIME//[^0-9]/_}" "$$" > "${probe_c}"

	sccache --zero-stats > /dev/null 2>&1 || true

	# The limit is for a server that accepts the upload and never answers: sccache keeps waiting for minutes.
	local probe_rc=0 probe_err
	probe_err="$(timeout 30 sccache "${cc}" -c "${probe_c}" -o "${probe_dir}/probe.o" 2>&1)" || probe_rc=$?

	# A level set read-only never writes, so it is not waited for. SCCACHE_CONF can set that too, unseen here.
	local -a names=()
	local name rw_var rw read_only="[]"
	local -i idx=0
	IFS=',' read -r -a names <<< "${SCCACHE_MULTILEVEL_CHAIN:-}"
	for name in "${names[@]}"; do
		name="${name//[[:space:]]/}"
		name="${name,,}"
		rw=""
		if [[ "${name}" =~ ^[a-z0-9_]+$ ]]; then
			rw_var="SCCACHE_${name^^}_RW_MODE"
			[[ "${name}" == "disk" ]] && rw_var="SCCACHE_LOCAL_RW_MODE"
			rw="${!rw_var:-}"
			# sccache defaults GCS to read-only.
			[[ "${name}" == "gcs" && -z "${rw}" ]] && rw="READ_ONLY"
		fi
		if [[ "${rw^^}" == "READ_ONLY" ]]; then
			read_only="$(jq -c --argjson i "${idx}" '. + [$i]' <<< "${read_only}")"
		fi
		idx+=1
	done

	# A chain writes some levels in the background: wait up to 15 s in all for each level to write or fail.
	local errs=1 pending=0 result
	local -i waited=0
	while ((probe_rc == 0)); do
		result="$(sccache --show-stats --stats-format=json 2> /dev/null |
			jq -r --argjson ro "${read_only}" '"\(([.stats.cache_errors.counts[]?] | add // 0) + (.stats.cache_timeouts // 0) + (.stats.cache_write_errors // 0) + ([.stats.multi_level[]?.write_failures] | add // 0)) \([.stats.multi_level // [] | to_entries[] | select(.key as $k | $ro | index($k) | not) | .value | select(.writes + .write_failures == 0)] | length)"' \
				2> /dev/null || true)"
		# No statistics count as an error.
		[[ "${result}" =~ ^[0-9]+\ [0-9]+$ ]] || result="1 0"
		read -r errs pending <<< "${result}"
		((pending == 0 || waited >= 15)) && break
		sleep 1
		waited+=1
	done

	rm -rf "${probe_dir}"
	sccache --zero-stats > /dev/null 2>&1 || true

	if ((probe_rc != 0 || errs > 0 || pending > 0)); then
		display_alert "${EXTENSION}: remote backend probe failed" \
			"falling back to local FS (rc=${probe_rc} errs=${errs} no-answer=${pending})" "wrn"
		[[ -n "${probe_err}" ]] && display_alert "  probe stderr" "$(_ext_sccache_mask_credentials "${probe_err%%$'\n'Backtrace:*}")" "info"
		_ext_sccache_disable_remote
	else
		display_alert "${EXTENSION}: remote backend probe ok" "${EXTENSION}" "info"
	fi
}

# A chain of only the disk level makes sccache skip the configured remotes,
# whose variables stay as the user set them. The daemon restarts with it.
function _ext_sccache_disable_remote() {
	export SCCACHE_MULTILEVEL_CHAIN=disk
	_ext_sccache_write_env_file
	sccache --stop-server > /dev/null 2>&1 || true
	_ext_sccache_lock_local_cache
}

# Only the env file path crosses `env -i`; the values stay out of the logged make command.
function _ext_sccache_inject_envs() {
	local -n envs="$1"
	if [[ -n "${ARMBIAN_SCCACHE_ENV:-}" ]]; then
		envs+=("ARMBIAN_SCCACHE_ENV=${ARMBIAN_SCCACHE_ENV@Q}")
	fi
	return 0
}

function kernel_make_config__sccache() { _ext_sccache_inject_envs common_make_envs; }
function uboot_make_config__sccache() { _ext_sccache_inject_envs uboot_make_envs; }

# kbuild checks RUSTC with `command -v "$RUSTC"` (scripts/rust_is_available.sh): "sccache rustc" fails it and
# drops CONFIG_RUST, so RUSTC is a single-file wrapper. The hook name sorts after kernel-rust's
# __add_rust_compiler, whose RUSTC= this one overrides.
function custom_kernel_make_params__sccache_wrap_rustc() {
	if [[ -n "${RUST_TOOL_RUSTC:-}" && -n "${__ext_sccache_bin_dir:-}" ]]; then
		# One wrapper per rustc, so concurrent builds on different Rust versions keep theirs.
		local wrap
		wrap="${__ext_sccache_bin_dir}/sccache-rustc-$(echo "${RUST_TOOL_RUSTC}" | sha256sum | cut -c1-12)"
		_ext_sccache_install_script "${wrap}" <<- SCCACHE_RUSTC_WRAP
			#!/bin/sh
			# Auto-generated by extensions/sccache/sccache.sh — do not edit.
			exec "${__ext_sccache_bin_dir}/sccache" "${RUST_TOOL_RUSTC}" "\$@"
		SCCACHE_RUSTC_WRAP
		common_make_params_quoted+=("RUSTC=${wrap}")
	fi
}
# ATF / Crust run make in the host shell (no `env -i`), so the exports
# from compile_prepare_vars__sccache reach them via the normal env. No
# make_config hook needed.

# Give the container what the host has: the cache directories, the files the variables name,
# the announced server, a name for the host's loopback, and the variables themselves.
function host_pre_docker_launch__sccache() {
	# A user-chosen cache dir is a host path; the container sees only ${SRC}
	# mounts, so bind it at the same path.
	local var dir
	local -A mounted=()
	for var in SCCACHE_DIR COMPILE_CACHE_DIR; do
		dir="${!var%/}"
		if [[ -n "${dir}" && -z "${mounted[${dir}]:-}" ]]; then
			mounted[${dir}]=1
			mkdir -p "${dir}"
			DOCKER_EXTRA_ARGS+=("--mount" "type=bind,source=${dir},target=${dir}")
		fi
	done
	# Files named by the variables (SCCACHE_CONF, SCCACHE_GCS_KEY_PATH, …) are host paths as well, read-only,
	# except the error log: sccache opens it for writing before its server starts, and does not start without it.
	# Before discovery: an announcement must not choose which host files the container sees.
	if [[ "${SCCACHE_ERROR_LOG}" == /* ]]; then
		# Root in the container would write through a symlink, to whatever file it points at.
		if [[ -L "${SCCACHE_ERROR_LOG}" ]]; then
			exit_with_error "${EXTENSION}: SCCACHE_ERROR_LOG is a symlink, name the file itself" "${SCCACHE_ERROR_LOG}"
		fi
		mkdir -p "$(dirname "${SCCACHE_ERROR_LOG}")"
		touch "${SCCACHE_ERROR_LOG}"
		mounted[${SCCACHE_ERROR_LOG}]=1
		DOCKER_EXTRA_ARGS+=("--mount" "type=bind,source=${SCCACHE_ERROR_LOG},target=${SCCACHE_ERROR_LOG}")
	fi
	for var in $(_ext_sccache_env_vars); do
		if [[ "${!var}" == /* && -f "${!var}" && -z "${mounted[${!var}]:-}" ]]; then
			mounted[${!var}]=1
			DOCKER_EXTRA_ARGS+=("--mount" "type=bind,source=${!var},target=${!var},readonly")
		fi
	done

	_ext_sccache_discover_backend

	# A cache service on the build host's loopback is reached from the container
	# as host.docker.internal: map that name here, compile_prepare_vars rewrites
	# the endpoints inside. Mirrors ccache-remote's docker handling.
	local item
	for var in $(_ext_sccache_endpoint_vars); do
		for item in ${!var//,/ }; do
			if _ext_sccache_loopback_url "${item}" > /dev/null; then
				DOCKER_EXTRA_ARGS+=("--add-host=host.docker.internal:host-gateway")
				break 2
			fi
		done
	done

	# By name only, so that core's debug output of DOCKER_EXTRA_ARGS shows no secrets; docker takes the exported value.
	# The extension's own settings (SCCACHE_VERSION, SCCACHE_SKIP_PROBE) ride along under the same prefix.
	for var in $(_ext_sccache_env_vars); do
		export "${var?}"
		DOCKER_EXTRA_ARGS+=("--env" "${var}")
	done
}

# Point loopback hosts in an endpoint var (a comma-separated list for
# SCCACHE_REDIS_CLUSTER_ENDPOINTS) at host.docker.internal, so a cache on the
# build host's loopback is reachable from the container. Returns 0 if changed.
function _ext_sccache_rewrite_loopback() {
	local var="$1" value="${!1:-}"
	[[ -z "${value}" ]] && return 1

	local -a items
	local i new_item new changed=0
	IFS=',' read -r -a items <<< "${value}"
	for i in "${!items[@]}"; do
		if new_item="$(_ext_sccache_loopback_url "${items[i]}")"; then
			items[i]="${new_item}"
			changed=1
		fi
	done
	((changed)) || return 1

	new="$(
		IFS=','
		echo "${items[*]}"
	)"
	export "${var?}=${new}"
	display_alert "${EXTENSION}: rewrote loopback for docker" "${var} → host.docker.internal" "debug"
	return 0
}

# Print the URL with its loopback host replaced by host.docker.internal;
# return 1 if the host is not loopback.
function _ext_sccache_loopback_url() {
	local url="$1"

	# Decompose: [scheme://][userinfo@]host[:port][/path]; Redis also takes a bare host:port.
	local scheme="" rest="${url}"
	if [[ "${url}" == *://* ]]; then
		scheme="${url%%://*}"
		rest="${url#*://}"
	fi
	# A unix socket is not reachable from the container under any host name.
	[[ "${scheme}" == "unix" || "${scheme}" == "redis+unix" ]] && return 1

	local userinfo=""
	if [[ "${rest}" == *@* ]]; then
		local pre_path="${rest%%/*}"
		if [[ "${pre_path}" == *@* ]]; then
			userinfo="${pre_path%@*}@"
			rest="${rest:${#userinfo}}"
		fi
	fi

	local host port_path
	if [[ "${rest}" == \[* ]]; then
		host="${rest#\[}"
		host="${host%%\]*}"
		port_path="${rest#*\]}"
	else
		host="${rest%%[:/]*}"
		port_path="${rest:${#host}}"
	fi

	case "${host}" in
		localhost | 127.0.0.1 | ::1)
			# Splice host only; preserve userinfo/port/path verbatim so a
			# credential value containing "localhost" or "127.0.0.1" as a
			# substring isn't silently mutated.
			echo "${scheme:+${scheme}://}${userinfo}host.docker.internal${port_path}"
			return 0
			;;
		*) return 1 ;;
	esac
}

function compile_wrapper_pre__sccache() {
	display_alert "Clearing sccache statistics" "sccache" "sccache"
	run_host_command_logged sccache --zero-stats "||" true

	if [[ "${DEBUG}" == "yes" || "${SHOW_COMPILE_CACHE}" == "yes" ]]; then
		# sccache has no --show-config; the stats after the build show the cache location and limits.
		display_alert "sccache version" "$(sccache --version 2> /dev/null || echo unknown)" "sccache"
	fi

	local stats_json
	stats_json="$(sccache --show-stats --stats-format=json 2> /dev/null || true)"
	# --zero-stats leaves the counters of the chain levels, so the result of this build is counted from here.
	declare -g __ext_sccache_level_failures_before
	__ext_sccache_level_failures_before="$(_ext_sccache_level_failures "${stats_json}")"
	display_alert "Running sccache'd build..." "$(_ext_sccache_backend_location "${stats_json}")" "sccache"
}

# Failed writes of all chain levels since the server started, 0 without a chain.
function _ext_sccache_level_failures() {
	local failures
	failures="$(jq -r '[.stats.multi_level[]?.write_failures] | add // 0' <<< "$1" 2> /dev/null || true)"
	echo "${failures:-0}"
}

# The storage sccache actually picked (env may name several backends), from
# the cache_location of its JSON stats, with URL credentials masked.
function _ext_sccache_backend_location() {
	local location
	location="$(echo "$1" | jq -r '.cache_location // empty' 2> /dev/null)"
	_ext_sccache_mask_credentials "${location:-unknown backend}"
}

function _ext_sccache_mask_credentials() {
	echo "$1" | sed -E 's#(://)[^/[:space:]]*@#\1***@#g'
}

function compile_wrapper_post__sccache() {
	local stats_json stats_txt
	stats_json="$(sccache --show-stats --stats-format=json 2> /dev/null || true)"
	stats_txt="$(sccache --show-stats 2> /dev/null || true)"

	# err: failed reads, read timeouts and failed writes. A chain reports failed writes per level,
	# and those that also failed the request in cache_write_errors, so the larger count is taken.
	local hits misses errors pct result
	result="$(jq -r --argjson before "${__ext_sccache_level_failures_before:-0}" '.stats | ([.cache_hits.counts[]?] | add // 0) as $hit | ([.cache_misses.counts[]?] | add // 0) as $miss
		| ([(.cache_write_errors // 0), ([.multi_level[]?.write_failures] | add // 0) - $before] | max) as $write
		| "\($hit) \($miss) \((.cache_read_errors // 0) + (.cache_timeouts // 0) + $write)"' <<< "${stats_json}" 2> /dev/null || true)"
	if [[ ! "${result}" =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]]; then
		display_alert "Sccache result" "no statistics from the sccache server" "wrn"
		return 0
	fi
	read -r hits misses errors <<< "${result}"

	pct="$(_ext_sccache_hit_pct "${hits}" "${misses}")"
	display_alert "Sccache result" "hit=${hits} miss=${misses} err=${errors} (${pct}%) — $(_ext_sccache_backend_location "${stats_json}")" "info"

	_ext_sccache_alert_lang_breakdown "${stats_json}" "cache_hits" "hits"
	_ext_sccache_alert_lang_breakdown "${stats_json}" "cache_misses" "miss"
	# sccache counts here sources that do not preprocess, such as compiler checks, along with failed reads.
	_ext_sccache_alert_lang_breakdown "${stats_json}" "cache_errors" "failed reads and failed preprocessing"
	_ext_sccache_alert_reasons "${stats_json}"

	if [[ "${DEBUG}" == "yes" || "${SHOW_COMPILE_CACHE}" == "yes" ]]; then
		display_alert "sccache --show-stats" "${EXTENSION}" "sccache"
		local line
		while IFS= read -r line; do
			[[ -z "${line}" ]] && continue
			display_alert "  ${line}" "" "info"
		done <<< "$(_ext_sccache_mask_credentials "${stats_txt}")"
	fi
}

# Show the non-zero languages of one stats counter in a single line.
function _ext_sccache_alert_lang_breakdown() {
	local stats_json="$1" counter="$2" label="$3"
	local breakdown
	breakdown="$(echo "${stats_json}" |
		jq -r --arg c "${counter}" \
			'.stats[$c].counts | to_entries[] | select(.value > 0) | "\(.key)=\(.value)"' \
			2> /dev/null |
		tr '\n' ' ')"
	if [[ -n "${breakdown}" ]]; then
		display_alert "  sccache ${label}" "${breakdown% }" "info"
	fi
}

# Emit non-cacheable reason buckets per language so we can see why
# certain compilations bypass the cache (e.g. proc-macro crates emit
# `multiple inputs`, build scripts emit `Rust crate type "bin"`).
function _ext_sccache_alert_reasons() {
	local stats_json="$1"
	local reasons
	reasons="$(echo "${stats_json}" |
		jq -r '.stats.not_cached | to_entries[]
		         | select(.value > 0) | "\(.key)=\(.value)"' \
			2> /dev/null |
		tr '\n' ' ')"
	if [[ -n "${reasons}" ]]; then
		display_alert "  sccache non-cacheable reasons" "${reasons% }" "info"
	fi
}

function _ext_sccache_hit_pct() {
	local hit="$1" miss="$2"
	local total=$((hit + miss))
	if ((total > 0)); then
		echo $((hit * 100 / total))
	else
		echo 0
	fi
}
