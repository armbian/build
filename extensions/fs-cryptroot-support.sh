# @description Encrypts the root partition with LUKS via `cryptsetup luksFormat`, adds `cryptsetup-initramfs` to the image and requires a separate boot partition. Supports a passphrase, an auto-generated autounlock keyfile, or `dropbear-initramfs` remote SSH unlock (`CRYPTROOT_SSH_UNLOCK`). Auto-enabled when `CRYPTROOT_ENABLE=yes`.

# `cryptroot` / LUKS support is no longer included by default in prepare-host.sh.
# Enable this extension to include the required dependencies for building.
# This is automatically enabled if CRYPTROOT_ENABLE is set to yes in main-config.sh.

function add_host_dependencies__add_cryptroot_tooling() {
	display_alert "Extension: ${EXTENSION}: Adding packages to host dependencies" "cryptsetup dmsetup openssh-client" "info"
	EXTRA_BUILD_DEPS+=("fs-tools::cryptsetup" "fs-tools::dmsetup" "openssh-client")
}

function extension_prepare_config__prepare_cryptroot() {
	display_alert "Extension: ${EXTENSION}: Adding extra packages to image" "cryptsetup cryptsetup-initramfs" "info"
	add_packages_to_image cryptsetup cryptsetup-initramfs

	# Unlocks other /etc/crypttab entries at boot. Older releases have it in systemd.
	case "${RELEASE}" in
		bookworm | noble) ;;
		*) add_packages_to_image systemd-cryptsetup ;;
	esac

	# Config for cryptroot, a boot partition is required.
	declare -g BOOTPART_REQUIRED=yes
	EXTRA_IMAGE_SUFFIXES+=("-crypt")

	if [[ $CRYPTROOT_SSH_UNLOCK == yes ]]; then
		display_alert "Extension: ${EXTENSION}: Adding extra packages to image" "dropbear-initramfs" "info"
		add_packages_to_image dropbear-initramfs
	fi
}

function prepare_root_device__250_encrypt_root_device() {
	# We encrypt the rootdevice (currently a loop device) and return the new mapped rootdevice
	check_loop_device "$rootdevice"
	# A family can set a default cipher, for example Adiantum for CPUs without AES
	# instructions. A --cipher in CRYPTROOT_PARAMETERS comes later and wins.
	declare -a cryptroot_cipher_args=()
	[[ -n "${CRYPTROOT_CIPHER}" ]] && cryptroot_cipher_args+=(--cipher "${CRYPTROOT_CIPHER}")
	[[ -n "${CRYPTROOT_KEY_SIZE}" ]] && cryptroot_cipher_args+=(--key-size "${CRYPTROOT_KEY_SIZE}")
	display_alert "Extension: ${EXTENSION}: Encrypting root partition with LUKS..." "cryptsetup luksFormat ${cryptroot_cipher_args[*]} $CRYPTROOT_PARAMETERS $rootdevice" ""
	if [[ $CRYPTROOT_AUTOUNLOCK == "yes" ]]; then
		display_alert "Extension: ${EXTENSION}: configuring LUKS autounlock" ""
		declare -g cryptroot_autounlock_key_file=$(mktemp)
		openssl rand -base64 32 > "$cryptroot_autounlock_key_file"
		# The key file is random: a slow key derivation adds no strength. luksFormat
		# times the derivation on the build host, so a slow board would spend seconds
		# unlocking at every boot. Use the PBKDF2 minimum.
		cryptsetup luksFormat "${cryptroot_cipher_args[@]}" $CRYPTROOT_PARAMETERS --pbkdf pbkdf2 --pbkdf-force-iterations 1000 \
			"$rootdevice" "$cryptroot_autounlock_key_file"
		cryptroot_open_mapper
	else # CRYPTROOT_PASSPHRASE case
		display_alert "Extension: ${EXTENSION}: configuring LUKS password" ""
		echo -n "$CRYPTROOT_PASSPHRASE" | cryptsetup luksFormat "${cryptroot_cipher_args[@]}" $CRYPTROOT_PARAMETERS "$rootdevice" -
		cryptroot_open_mapper
	fi
	add_cleanup_handler cleanup_cryptroot
	display_alert "Extension: ${EXTENSION}: Root partition encryption complete." "" "ext"
	# TODO: pass /dev/mapper to Docker
	rootdevice=/dev/mapper/$CRYPTROOT_MAPPER # used by `mkfs` and `mount` commands
}

# The image needs the fixed CRYPTROOT_MAPPER name: cryptsetup-initramfs finds the root in crypttab by its live name.
# Mapper names are global to the host kernel. Wait while another build on this host uses the name.
# The owner holds the mapping open until cleanup. A mapping unused for 2 minutes is stale: its build is gone.
function cryptroot_open_mapper() {
	declare -i waited=0 idle=0 timeout="${CRYPTROOT_MAPPER_TIMEOUT:-3600}"
	declare seen="" uuid="" open=""
	declare -i rc
	while true; do
		if [[ $CRYPTROOT_AUTOUNLOCK == "yes" ]]; then
			cryptsetup luksOpen --key-file "$cryptroot_autounlock_key_file" "$rootdevice" "$CRYPTROOT_MAPPER" && break || rc=$?
		else
			echo -n "$CRYPTROOT_PASSPHRASE" | cryptsetup luksOpen "$rootdevice" "$CRYPTROOT_MAPPER" - && break || rc=$?
		fi
		# Exit code 5: the device exists or is busy. Any other failure is fatal.
		((rc == 5)) || exit_with_error "cryptsetup luksOpen failed with code ${rc}" "$rootdevice"
		if ((waited >= timeout)); then
			exit_with_error "Mapper name in use after ${timeout}s" "close a stale mapping: cryptsetup luksClose $CRYPTROOT_MAPPER"
		fi
		((waited == 0)) && display_alert "Mapper name in use, another build runs" "waiting for /dev/mapper/$CRYPTROOT_MAPPER" "wrn"
		# The UUID changes with each luksFormat. Count idle time for one mapping only.
		read -r uuid open < <(dmsetup info -c --noheadings --separator ' ' -o uuid,open "$CRYPTROOT_MAPPER" 2> /dev/null) || true
		if [[ -z $uuid || $uuid != "$seen" || $open != 0 ]]; then
			seen="$uuid"
			idle=0
		elif ((idle >= 120)); then
			display_alert "Closing stale mapping, unused for ${idle}s" "$CRYPTROOT_MAPPER $uuid" "wrn"
			# Remove by UUID, not by name: another build can create a new mapping with the same name.
			dmsetup remove -u "$uuid" || true # Another waiting build can remove it first.
			idle=0
			continue
		else
			idle+=15
		fi
		sleep 15
		waited+=15
	done
	# Keep the open count above 0, also between mkfs and mount. A helper process holds the mapping:
	# a fd in this shell leaks into each child process, and the close at cleanup then fails.
	# The helper exits when the build ends, also when the build is killed.
	(
		declare fd
		for fd in /proc/self/fd/*; do # Inherited fds such as the log pipe: the log must not wait for the helper.
			fd="${fd##*/}"
			((fd > 2)) && exec {fd}>&-
		done
		exec tail --pid=$$ -f /dev/null < "/dev/mapper/$CRYPTROOT_MAPPER" > /dev/null 2>&1
	) &
	cryptroot_hold_pid=$!
}

# local-bottom/cryptroot (cryptsetup 2.8) calls realpath. The busybox of
# busybox-initramfs (Ubuntu) has no realpath applet: "realpath: not found" at
# each boot. Add the realpath of coreutils to the initramfs.
# Before the kernel installation, else it is not in the first initrd.
function pre_install_kernel_debs__add_realpath_to_initramfs() {
	mkdir -p "${SDCARD}/etc/initramfs-tools/hooks"
	cat <<- 'EOF' > "${SDCARD}/etc/initramfs-tools/hooks/armbian-cryptroot-realpath"
		#!/bin/sh
		# Installed by build/extensions/fs-cryptroot-support.sh.
		# local-bottom/cryptroot (cryptsetup 2.8) calls realpath. The busybox of
		# busybox-initramfs (Ubuntu) has no realpath applet.
		PREREQ=""
		prereqs() { echo "$PREREQ"; }
		case "$1" in
		prereqs)
			prereqs
			exit 0
			;;
		esac
		. /usr/share/initramfs-tools/hook-functions
		# copy_exec returns 0 when the file is there already.
		if [ -x /usr/bin/realpath ]; then
			copy_exec /usr/bin/realpath /usr/bin || exit $?
		fi
		exit 0
	EOF
	chmod 0755 "${SDCARD}/etc/initramfs-tools/hooks/armbian-cryptroot-realpath"
}

# The boot splash shows "Unlocking encrypted disk..." when the initrd unlocks the
# root. A normal boot shows no such line. The text console keeps the cryptsetup text.
# Before the kernel installation, else it is not in the first initrd.
function pre_install_kernel_debs__add_cryptroot_splash_message() {
	mkdir -p "${SDCARD}/etc/initramfs-tools/hooks"
	cat <<- 'EOF' > "${SDCARD}/etc/initramfs-tools/hooks/armbian-cryptroot-message"
		#!/bin/sh
		# Installed by build/extensions/fs-cryptroot-support.sh.
		# The splash shows "Unlocking encrypted disk..." in place of the
		# cryptsetup text with the disk UUID. Edits the initrd copy only.
		PREREQ=""
		prereqs() { echo "$PREREQ"; }
		case "$1" in
		prereqs)
			prereqs
			exit 0
			;;
		esac
		f="${DESTDIR}/scripts/local-top/cryptroot"
		[ -f "$f" ] || exit 0
		grep -q armbian_unlock_message "$f" && exit 0
		sed -i \
			-e '/^\. \/lib\/cryptsetup\/functions$/a\
		armbian_unlock_message() {\
		    [ -x /bin/plymouth ] && plymouth --ping || return 1\
		    plymouth message --text="Unlocking encrypted disk..."\
		}' \
			-e 's/^\([[:space:]]*\)\(cryptsetup_message "Waiting for encrypted source device \)/\1armbian_unlock_message || \2/' \
			-e 's/^\([[:space:]]*\)crypttab_foreach_entry setup_mapping$/\1armbian_unlock_message || :\n&/' \
			"$f"
		exit 0
	EOF
	chmod 0755 "${SDCARD}/etc/initramfs-tools/hooks/armbian-cryptroot-message"
}

function pre_install_kernel_debs__adjust_dropbear_configuration() {
	# Adjust initramfs dropbear configuration
	# Needs to be done before kernel installation, else it won't be in the initrd image
	if [[ $CRYPTROOT_SSH_UNLOCK == yes ]]; then
		declare dropbear_dir="${SDCARD}/etc/dropbear-initramfs"
		declare dropbear_config="config"

		if [[ -d "${SDCARD}/etc/dropbear/initramfs" ]]; then
			dropbear_dir="${SDCARD}/etc/dropbear/initramfs"
			dropbear_config="dropbear.conf"
		fi

		# make it publicly available to export the private.key with proper naming
		declare -g DROPBEAR_DIR=$dropbear_dir

		# Set the port of the dropbear ssh daemon in the initramfs to a different one if configured
		# this avoids the typical 'host key changed warning' - `WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!`
		[[ -f "${DROPBEAR_DIR}/${dropbear_config}" ]] &&
			sed -i "s/^#DROPBEAR_OPTIONS=.*/DROPBEAR_OPTIONS=\"-I 100 -j -k -p "${CRYPTROOT_SSH_UNLOCK_PORT}" -s -c cryptroot-unlock\"/" \
				"${DROPBEAR_DIR}/${dropbear_config}"

		# setup dropbear authorized_keys, either provided by userpatches or generated
		if [[ -f $USERPATCHES_PATH/dropbear_authorized_keys ]]; then
			cp "$USERPATCHES_PATH"/dropbear_authorized_keys "${DROPBEAR_DIR}"/authorized_keys
		else
			# generate a default ssh key for login on dropbear in initramfs
			# this key should be changed by the user on first login
			display_alert "Extension: ${EXTENSION}: Generating a new SSH key pair for dropbear (initramfs)" "" ""

			# Generate the SSH keys
			ssh-keygen -t ecdsa -f "${DROPBEAR_DIR}"/id_ecdsa \
				-N '' -O force-command=cryptroot-unlock -C 'AUTOGENERATED_BY_ARMBIAN_BUILD' 2>&1

			# /usr/share/initramfs-tools/hooks/dropbear will automatically add 'id_ecdsa.pub' to authorized_keys file
			# during mkinitramfs of update-initramfs
			# cat "${DROPBEAR_DIR}"/id_ecdsa.pub > "${SDCARD}"/etc/dropbear-initramfs/authorized_keys
		fi
	fi
}

# The cryptsetup-initramfs hook adds the "adiantum" module, but not the XChaCha12
# module: the kernel loads it on request. List both; the alias fits every kernel.
function pre_update_initramfs__cryptroot_adiantum_modules() {
	[[ "${CRYPTROOT_CIPHER} ${CRYPTROOT_PARAMETERS}" == *adiantum* ]] || return 0
	local mod modules="${MOUNT}/etc/initramfs-tools/modules"
	for mod in adiantum xchacha12; do
		grep -qx "$mod" "$modules" 2> /dev/null || echo "$mod" >> "$modules"
	done
	display_alert "Extension: ${EXTENSION}: Adiantum modules for the initramfs" "adiantum xchacha12" "info"
}

function post_umount_final_image__export_private_key() {
	if [[ $CRYPTROOT_SSH_UNLOCK == yes && -f "${DROPBEAR_DIR}"/id_ecdsa ]]; then
		CRYPTROOT_SSH_UNLOCK_KEY_PATH="${DESTIMG}/${version}.key"
		# copy dropbear ssh key to image output dir for convenience
		cp "${DROPBEAR_DIR}"/id_ecdsa "${CRYPTROOT_SSH_UNLOCK_KEY_PATH}"
		display_alert "Extension: ${EXTENSION}: SSH private key for dropbear (initramfs) has been copied to:" \
			"$CRYPTROOT_SSH_UNLOCK_KEY_PATH" "info"
	fi
}

function post_umount_final_image__750_cryptroot_cleanup() {
	execute_and_remove_cleanup_handler cleanup_cryptroot
}

function cleanup_cryptroot() {
	if [[ -n $cryptroot_hold_pid ]]; then
		kill "$cryptroot_hold_pid" 2> /dev/null || true
		wait "$cryptroot_hold_pid" 2> /dev/null || true
		unset cryptroot_hold_pid
	fi
	if cryptsetup close "${CRYPTROOT_MAPPER}" 2>&1; then
		display_alert "Cryptroot closed ${CRYPTROOT_MAPPER}" "${EXTENSION}" "info"
		return 0
	fi
	# The kernel removes the mapping when the last holder exits.
	declare dm_node holders="" fd pid
	dm_node="$(readlink -f "/dev/mapper/${CRYPTROOT_MAPPER}")"
	for fd in /proc/[0-9]*/fd/*; do
		[[ "$(readlink "$fd" 2> /dev/null)" == "$dm_node" ]] || continue
		pid="${fd#/proc/}" && pid="${pid%%/*}"
		holders+="${pid}:$(cat "/proc/${pid}/comm" 2> /dev/null) "
	done
	display_alert "Cryptroot busy, trying deferred close of ${CRYPTROOT_MAPPER}" "holders: ${holders:-unknown}" "wrn"
	cryptsetup close --deferred "${CRYPTROOT_MAPPER}" 2>&1 || return $?
	display_alert "Cryptroot deferred removal scheduled" "${CRYPTROOT_MAPPER}" "info"
}
