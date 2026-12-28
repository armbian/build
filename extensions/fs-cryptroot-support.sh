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
	# armbian-security-key enroll-disk: the FIDO2 token plugin of cryptsetup opens libfido2.
	add_packages_to_image libfido2-1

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
	rootdevice=/dev/mapper/$CRYPTROOT_BUILD_MAPPER # used by `mkfs` and `mount` commands
}

# Mapper names are global to the host kernel, also across Docker containers.
# The build opens the root with its own name: parallel builds do not collide.
# The image keeps CRYPTROOT_MAPPER: crypttab has the "initramfs" option, so
# cryptsetup-initramfs takes the root entry under any live name.
function cryptroot_open_mapper() {
	# The complete build ID: without uuidgen, IDs share the "no-uuidgen-yet-" prefix.
	declare -g CRYPTROOT_BUILD_MAPPER="${CRYPTROOT_MAPPER}-${ARMBIAN_BUILD_UUID}"
	if [[ $CRYPTROOT_AUTOUNLOCK == "yes" ]]; then
		cryptsetup luksOpen --key-file "$cryptroot_autounlock_key_file" "$rootdevice" "$CRYPTROOT_BUILD_MAPPER" ||
			exit_with_error "cryptsetup luksOpen failed" "$rootdevice"
	else
		echo -n "$CRYPTROOT_PASSPHRASE" | cryptsetup luksOpen "$rootdevice" "$CRYPTROOT_BUILD_MAPPER" - ||
			exit_with_error "cryptsetup luksOpen failed" "$rootdevice"
	fi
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

# The live name differs from crypttab: the cryptsetup-initramfs hook cannot read
# the cipher of the root, and with MODULES=dep the initramfs misses its modules.
# List them. Adiantum also needs XChaCha12: the kernel loads it on request.
function pre_update_initramfs__cryptroot_cipher_modules() {
	local mod modules="${MOUNT}/etc/initramfs-tools/modules" list
	case "${CRYPTROOT_CIPHER} ${CRYPTROOT_PARAMETERS}" in
		*adiantum*) list="dm_crypt adiantum xchacha12" ;;
		*--cipher*) list="dm_crypt" ;; # Another cipher in CRYPTROOT_PARAMETERS: add its modules there.
		*) [[ -z ${CRYPTROOT_CIPHER} || ${CRYPTROOT_CIPHER} == aes-xts* ]] && list="dm_crypt aes xts" || list="dm_crypt" ;;
	esac
	for mod in $list; do
		grep -qx "$mod" "$modules" 2> /dev/null || echo "$mod" >> "$modules"
	done
	display_alert "Extension: ${EXTENSION}: cipher modules for the initramfs" "$list" "info"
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
	if cryptsetup close "${CRYPTROOT_BUILD_MAPPER}" 2>&1; then
		display_alert "Cryptroot closed ${CRYPTROOT_BUILD_MAPPER}" "${EXTENSION}" "info"
		return 0
	fi
	# The kernel removes the mapping when the last holder exits.
	declare dm_node holders="" fd pid
	dm_node="$(readlink -f "/dev/mapper/${CRYPTROOT_BUILD_MAPPER}")"
	for fd in /proc/[0-9]*/fd/*; do
		[[ "$(readlink "$fd" 2> /dev/null)" == "$dm_node" ]] || continue
		pid="${fd#/proc/}" && pid="${pid%%/*}"
		holders+="${pid}:$(cat "/proc/${pid}/comm" 2> /dev/null) "
	done
	display_alert "Cryptroot busy, trying deferred close of ${CRYPTROOT_BUILD_MAPPER}" "holders: ${holders:-unknown}" "wrn"
	cryptsetup close --deferred "${CRYPTROOT_BUILD_MAPPER}" 2>&1 || return $?
	display_alert "Cryptroot deferred removal scheduled" "${CRYPTROOT_BUILD_MAPPER}" "info"
}
