#!/usr/bin/env bash
# @description Standard GRUB bootloader setup for UEFI-capable boards (amd64, arm64, loong64), with optional amd64 BIOS support and a `DISTRO_GENERIC_KERNEL` mode that boots the distro kernel instead of Armbian's. Installs `grub-efi`, generates `grub.cfg`, and sets `GRUB_GFXPAYLOAD_LINUX=text` with `splash plymouth.ignore-serial-consoles loglevel=3` to keep the framebuffer console on `fbcon` with critical kernel messages only.

# This runs *after* user_config. Don't change anything not coming from other variables or meant to be configured by the u ser.
function extension_prepare_config__prepare_grub_standard() {
	# Extension configuration defaults.
	declare -g DISTRO_GENERIC_KERNEL=${DISTRO_GENERIC_KERNEL:-no}             # if yes, does not build our own kernel, instead, uses generic one from distro
	declare -g UEFI_GRUB_TERMINAL="${UEFI_GRUB_TERMINAL:-"serial console"}"   # 'serial' forces grub menu on serial console. empty to not include
	declare -g UEFI_GRUB_DISABLE_OS_PROBER="${UEFI_GRUB_DISABLE_OS_PROBER:-}" # 'true' will disable os-probing, useful for SD cards.
	declare -g UEFI_GRUB_DISTRO_NAME="${UEFI_GRUB_DISTRO_NAME:-Armbian}"      # Will be used on grub menu display
	declare -g UEFI_GRUB_TIMEOUT=${UEFI_GRUB_TIMEOUT:-0}                      # Small timeout by default
	declare -g GRUB_CMDLINE_LINUX_DEFAULT="${GRUB_CMDLINE_LINUX_DEFAULT:-}"   # Cmdline by default
	declare -g UEFI_ENABLE_BIOS_AMD64="${UEFI_ENABLE_BIOS_AMD64:-yes}"        # Enable BIOS too if target is amd64
	declare -g UEFI_EXPORT_KERNEL_INITRD="${UEFI_EXPORT_KERNEL_INITRD:-no}"   # export kernel and initrd for direct kernel boot "kexec"

	# local
	declare -a packages=()

	if [[ "${UEFI_GRUB}" != "skip" ]]; then
		# User config overrides for GRUB.
		declare -g BOOTCONFIG="none"               # To try and convince lib/ to not build or install u-boot.
		unset BOOTSOURCE                           # To try and convince lib/ to not build or install u-boot.
		declare -g IMAGE_PARTITION_TABLE="gpt"     # GPT partition table is essential for many UEFI-like implementations, eg Apple+Intel stuff.
		# in MiB. GRUB's own EFI payload is tiny, but with BOOTPART_REQUIRED=yes
		# this partition is also /boot. FAT32 has no symlinks, so the kernel
		# package copies the image in rather than linking it, and /boot holds a
		# full copy per installed branch. 260 MiB does not fit two on arm64; the
		# upgrade then dies with "No space left on device" and leaves the kernel
		# package in iF. Same number and reasoning as DEFAULT_BOOTSIZE_FAT in
		# partitioning.sh.
		local default_uefisize=512 # user config wins
		if [[ "${BOOTFS_TYPE:-}" == ext[24] ]]; then
			# A separate /boot partition (BOOTFS_TYPE, BOOTSIZE). GRUB reads it,
			# and the EFI partition stays at /boot/efi. Also with cryptroot or LVM.
			# The initrd holds firmware, about 100 MiB on x86. A kernel upgrade
			# keeps two kernels in /boot: the 256 MiB default does not fit them.
			# BOOTSIZE 1-8 means the default size, as in prepare_partitions.
			if [[ -z "${BOOTSIZE:-}" ]] || { [[ "${BOOTSIZE}" =~ ^[0-9]+$ ]] && ((BOOTSIZE >= 1 && BOOTSIZE <= 8)); }; then
				declare -g BOOTSIZE=1024
			fi
			display_alert "GRUB with a separate /boot" "${BOOTFS_TYPE}, BOOTSIZE=${BOOTSIZE} MiB; EFI at ${UEFI_MOUNT_POINT:-/boot/efi}" "info"
		else
			if [[ $BOOTPART_REQUIRED == "yes" ]]; then # It is important to place this into /boot to have unified boot partition, especially when CRYPTROOT is used
				declare -g UEFI_MOUNT_POINT=/boot
			fi
			# No separate /boot partition: /boot is either on the root
			# filesystem, or on the EFI partition when BOOTPART_REQUIRED=yes.
			if [[ -n "${BOOTSIZE:-}" && "${BOOTSIZE:-0}" != "0" ]]; then
				if [[ "${UEFI_MOUNT_POINT:-}" == "/boot" ]]; then
					# /boot is the EFI partition: BOOTSIZE sizes it, unless UEFISIZE is set.
					# BOOTSIZE 1-8 means the default size, as in prepare_partitions.
					default_uefisize="${BOOTSIZE}"
					[[ "${BOOTSIZE}" =~ ^[0-9]+$ ]] && ((BOOTSIZE <= 8)) && default_uefisize=512
					display_alert "GRUB: /boot is the EFI partition" "size ${UEFISIZE:-${default_uefisize}} MiB" "info"
				else
					display_alert "BOOTSIZE is ignored with GRUB" "/boot is on the root filesystem; use BOOTFS_TYPE=ext4 for a separate /boot" "wrn"
				fi
			fi
			declare -g BOOTSIZE=0
		fi
		declare -g UEFISIZE="${UEFISIZE:-${default_uefisize}}"
		# A zero or non-numeric size gives no EFI partition, but GRUB is still
		# installed: the image would not boot. Fail here, not at first boot.
		# The pattern carries the whole check, so no arithmetic runs on the value:
		# bash reads a leading zero as octal, where "010" is 8 and "08" is an error.
		if [[ ! "${UEFISIZE}" =~ ^[1-9][0-9]*$ ]]; then
			exit_with_error "UEFISIZE must be a positive size in MiB when GRUB is used" "got '${UEFISIZE}'"
		fi
		declare -g EXTRA_BSP_NAME="${EXTRA_BSP_NAME}-grub" # Unique bsp name.
		declare -g UEFI_GRUB_TARGET_BIOS=""                # Target for BIOS GRUB install, set to i386-pc when UEFI_ENABLE_BIOS_AMD64=yes and target is amd64

		packages+=(efibootmgr efivar cloud-initramfs-growroot busybox) # Use growroot(+busybox for it to work on Bookworm), add some efi-related packages
		packages+=(os-prober "grub-efi-${ARCH}-bin")                   # This works for Ubuntu and Debian, by sheer luck; common for EFI and BIOS

		# BIOS-compatibility for amd64
		if [[ "${ARCH}" == "amd64" ]]; then
			declare -g UEFI_GRUB_TARGET="x86_64-efi" # Default for x86_64
			if [[ "${UEFI_ENABLE_BIOS_AMD64}" == "yes" ]]; then
				packages+=(grub-pc-bin grub-pc)
				declare -g UEFI_GRUB_TARGET_BIOS="i386-pc"
				declare -g BIOSSIZE=4 # 4 MiB BIOS partition
			else
				packages+=("grub-efi-${ARCH}")
			fi
		else
			packages+=("grub-efi-${ARCH}")
		fi

		if [[ "${ARCH}" == "arm64" ]]; then
			declare -g UEFI_GRUB_TARGET="arm64-efi" # Default for arm64-efi
		elif [[ "${ARCH}" == "loong64" ]]; then
			declare -g UEFI_GRUB_TARGET="loongarch64-efi"
		fi
	fi

	if [[ "${DISTRIBUTION}" == "Ubuntu" ]]; then
		DISTRO_KERNEL_VER="generic"
		DISTRO_KERNEL_PACKAGES="linux-image-generic"
		DISTRO_FIRMWARE_PACKAGES="linux-firmware"
	elif [[ "${DISTRIBUTION}" == "Debian" ]]; then
		DISTRO_KERNEL_VER="${ARCH}" # Debian's generic kernel is named like "5.19.0-2-amd64", we can't predict, use the arch
		DISTRO_KERNEL_PACKAGES="linux-image-${ARCH}"
		DISTRO_FIRMWARE_PACKAGES="firmware-linux-free"
	fi

	if [[ "${DISTRO_GENERIC_KERNEL}" == "yes" ]]; then
		declare -g IMAGE_INSTALLED_KERNEL_VERSION="${DISTRO_KERNEL_VER}"
		declare -g KERNELSOURCE='none'         # We need to be explicit we don't want a kernel built.
		declare -g INSTALL_ARMBIAN_FIRMWARE=no # Should skip build and install of Armbian-firmware.
	else
		declare -g KERNELDIR="linux-uefi-${LINUXFAMILY}" # Avoid sharing a source tree with others, until we know it's safe.
		# Don't install anything. Armbian handles everything.
		DISTRO_KERNEL_PACKAGES=""
		DISTRO_FIRMWARE_PACKAGES=""
	fi

	# @TODO: use actual arrays. Yeah...
	# shellcheck disable=SC2086
	add_packages_to_image ${DISTRO_FIRMWARE_PACKAGES} ${DISTRO_KERNEL_PACKAGES} "${packages[@]}"

	display_alert "Extension: ${EXTENSION}: ${UEFI_GRUB} activating" "GRUB with SERIALCON=${SERIALCON}; timeout ${UEFI_GRUB_TIMEOUT}; BIOS=${UEFI_GRUB_TARGET_BIOS}" ""
}

function post_family_tweaks_bsp__remove_uboot_grub() {
	if [[ "${UEFI_GRUB}" == "skip" ]]; then
		display_alert "Extension: ${EXTENSION}: Skipping remove uboot from BSP" "due to UEFI_GRUB:${UEFI_GRUB}" "debug"
		return 0
	fi

	display_alert "Removing uboot from BSP" "${EXTENSION}" "info"
	# Simply remove everything with 'uboot' or 'u-boot' in their filenames from the BSP package.
	# shellcheck disable=SC2154 # $destination is the target dir of the bsp building function
	pushd "${destination}" || exit_with_error "cray-cray about destination: ${destination}"
	run_host_command_logged find "." -type f "|" grep -e "uboot" -e "u-boot" "|" xargs rm -v
	popd
}

function pre_umount_final_image__remove_uboot_initramfs_hook_grub() {
	if [[ "${UEFI_GRUB}" == "skip" ]]; then
		display_alert "Extension: ${EXTENSION}: Skipping GRUB install" "due to UEFI_GRUB:${UEFI_GRUB}" "debug"
		return 0
	fi

	# even if BSP still contained this (cached .deb), make sure by removing from ${MOUNT}
	[[ -f "$MOUNT"/etc/initramfs/post-update.d/99-uboot ]] && rm -v "$MOUNT"/etc/initramfs/post-update.d/99-uboot
	return 0 # shortcircuit above
}

pre_umount_final_image__install_grub() {
	if [[ "${UEFI_GRUB}" == "skip" ]]; then
		display_alert "Extension: ${EXTENSION}: Skipping GRUB install" "due to UEFI_GRUB:${UEFI_GRUB}" "debug"
		if [[ "${DISTRO_GENERIC_KERNEL}" == "yes" ]]; then
			display_alert "Extension: ${EXTENSION}: Skipping GRUB install" "due to UEFI_GRUB:${UEFI_GRUB} - calling update_initramfs directly with IMAGE_INSTALLED_KERNEL_VERSION=${DISTRO_KERNEL_VER}" "debug"
			IMAGE_INSTALLED_KERNEL_VERSION="${DISTRO_KERNEL_VER}" update_initramfs "${MOUNT}"
		fi
		return 0
	fi

	configure_grub
	local chroot_target="${MOUNT}"
	display_alert "Extension: ${EXTENSION}: Installing bootloader" "GRUB" "info"

	# Ubuntu's grub (10_linux) will look for /boot/dtb, /boot/dtb-<version> ...
	# ... unfortunately it does not account for the fact those might be a directories (as in Armbian's linux-dtb case).
	# Zap everything out of there, the hook below will have a chance to put them back, as symlinks.
	# Kernel hooks should maintain the link for apt upgrades (same as done for initrd).
	rm -rf "${MOUNT}"/boot/dtb* || true

	# Call a hook, allowing for early configuration of GRUB.
	call_extension_method "grub_early_config" <<- 'GRUB_EARLY_CONFIG'
		Allow for early GRUB configuration.
		This is called after `configure_grub`, and zapping /boot/dtb*.
		chroot ($MOUNT) is *not* mounted yet.
	GRUB_EARLY_CONFIG

	# add config to disable os-prober, otherwise image will have the host's other OSes boot entries.
	cat <<- grubCfgFragHostSide >> "${MOUNT}"/etc/default/grub.d/99-armbian-host-side.cfg
		GRUB_DISABLE_OS_PROBER=true
	grubCfgFragHostSide

	# copy Armbian GRUB wallpaper
	mkdir -p "${MOUNT}"/usr/share/images/grub/
	cp "${SRC}"/packages/blobs/splash/grub.png "${MOUNT}"/usr/share/images/grub/wallpaper.png

	# 32 px menu font for HiDPI panels; 98-armbian.cfg picks it per machine
	# Made with: grub-mkfont -s 32 --range=0x20-0x7E,0xA0-0x17F,0x2190-0x21FF,0x2500-0x259F DejaVuSansMono.ttf
	# In /boot: GRUB cannot read an encrypted root. grub-install adds unicode.pf2 there.
	mkdir -p "${MOUNT}"/boot/grub/fonts/
	cp "${SRC}"/packages/blobs/grub/armbian-hidpi.pf2 "${MOUNT}"/boot/grub/fonts/armbian-hidpi.pf2

	if [[ "${DISTRO_GENERIC_KERNEL}" == "yes" ]]; then
		display_alert "Extension: ${EXTENSION}: Using Distro Generic Kernel" "${EXTENSION}: update_initramfs with IMAGE_INSTALLED_KERNEL_VERSION: ${DISTRO_KERNEL_VER}" "debug"
		IMAGE_INSTALLED_KERNEL_VERSION="${DISTRO_KERNEL_VER}" update_initramfs "${MOUNT}"
	fi

	# Mount the chroot...
	mount_chroot "$chroot_target/" # this already handles /boot/efi which is required for it to work.

	call_extension_method "grub_pre_install" <<- 'GRUB_PRE_INSTALL'
		Last-minute hook for GRUB tweaks before actually installing GRUB and running update-grub.
		The chroot ($MOUNT) is mounted.
	GRUB_PRE_INSTALL

	deploy_qemu_binary_to_chroot "$chroot_target" "grub" # undeployed near the end of this function

	if [[ "${UEFI_GRUB_TARGET_BIOS}" != "" ]]; then
		display_alert "Extension: ${EXTENSION}: Installing GRUB BIOS..." "${UEFI_GRUB_TARGET_BIOS} device ${LOOP}" ""
		chroot_custom "$chroot_target" grub-install --target=${UEFI_GRUB_TARGET_BIOS} "${LOOP}" || {
			exit_with_error "${install_grub_cmdline} failed!"
		}
	fi

	local install_grub_cmdline="grub-install --target=${UEFI_GRUB_TARGET} --efi-directory=${UEFI_MOUNT_POINT} --no-nvram --removable" # nvram is global to the host, even across chroot. take care.
	display_alert "Extension: ${EXTENSION}: Installing GRUB EFI..." "${UEFI_GRUB_TARGET}" ""
	chroot_custom "$chroot_target" "$install_grub_cmdline" || {
		exit_with_error "${install_grub_cmdline} failed!"
	}

	# update-grub is secretly `grub-mkconfig` under wraps, but the actual work is done by /etc/grub.d/10-linux
	# that decides based on 'test -e "/dev/disk/by-uuid/${GRUB_DEVICE_UUID}"' so that _must_ exist.
	# If it does NOT exist, then a reference to a /dev/devYpX is used, and will fail to boot.
	# Irony: let's use grub-probe to find out the UUID of the root partition, and then create a symlink to it.
	# Another: on some systems (eg, not Docker) the thing might already exist due to udev actually working.
	# shellcheck disable=SC2016 # some wierd escaping going on there.
	# Root is needed so that UUID of the unlocked /dev/mapper/armbian-root is discovered by grub-update,
	# UUID is then put into grub.cfg instead of raw /dev/mapper/armbian-root which will fail further sanity check
	chroot_custom "$chroot_target" mkdir -pv '/dev/disk/by-uuid/"$(grub-probe --target=fs_uuid /)"' "||" true
	# Include /boot that might point to a separate boot partition in case one exists (lvm, cryptroot)
	# Even if boot partition doesn't exist - the command will be the same as mkdir for / above
	chroot_custom "$chroot_target" mkdir -pv '/dev/disk/by-uuid/"$(grub-probe --target=fs_uuid /boot)"' "||" true

	display_alert "Extension: ${EXTENSION}: Creating GRUB config..." "grub-mkconfig" ""
	chroot_custom "$chroot_target" update-grub || {
		display_alert "GRUB grub-mkconfig failed" "update-grub failed; dumping full config" "err"

		declare -a mkconfig_input_files=()
		mkconfig_input_files+=("${MOUNT}/etc/default/grub")
		mkconfig_input_files+=("${MOUNT}/etc/default/grub.d/"*) # expands!
		mkconfig_input_files+=("${MOUNT}/etc/grub.d/"*)         # same for /etc/grub.d; expands!
		run_tool_batcat "${mkconfig_input_files[@]}"

		exit_with_error "update-grub failed!"
	}

	call_extension_method "grub_late_config" <<- 'GRUB_LATE_CONFIG'
		Allow for late GRUB configuration.
		This is called after grub-install and update-grub.
		chroot ($MOUNT) is mounted. sanity checks are going to be performed.
	GRUB_LATE_CONFIG

	### Sanity check. The produced "/boot/grub/grub.cfg" should:
	declare -i has_failed_sanity_check=0

	# - NOT have any mention of `/dev` inside; otherwise something is going to fail
	if grep -q '/dev' "${chroot_target}/boot/grub/grub.cfg"; then
		display_alert "GRUB sanity check failed" "grub.cfg contains /dev" "err"
		SHOW_LOG=yes run_host_command_logged grep '/dev' "${chroot_target}/boot/grub/grub.cfg" "||" true
		has_failed_sanity_check=1
	else
		display_alert "Extension: ${EXTENSION}: GRUB config sanity check passed" "no '/dev' found in grub.cfg" "info"
	fi

	# - HAVE references to initrd, otherwise going to fail.
	if ! grep -q 'initrd.img' "${chroot_target}/boot/grub/grub.cfg"; then
		display_alert "GRUB config sanity check failed" "no initrd.img references found in /boot/grub/grub.cfg" "err"
		has_failed_sanity_check=1
	else
		display_alert "Extension: ${EXTENSION}: GRUB config sanity check passed" "initrd.img references found OK in /boot/grub/grub.cfg" "debug"
	fi

	if [[ ${has_failed_sanity_check} -gt 0 ]]; then
		exit_with_error "Extension: ${EXTENSION}: GRUB config sanity check failed, image will be unbootable; see above errors"
	fi

	# Check and warn if the wallpaper was not picked up by grub-mkconfig, if UEFI_GRUB_TERMINAL==gfxterm
	if [[ "${UEFI_GRUB_TERMINAL}" =~ "gfxterm" ]]; then
		if ! grep -q "background_image" "${chroot_target}/boot/grub/grub.cfg"; then
			display_alert "Extension: ${EXTENSION}: GRUB mkconfig problem" "no wallpaper detected in generated grub.cfg" "warn"
		else
			display_alert "Extension: ${EXTENSION}: GRUB config sanity check passed" "wallpaper setup" "debug"
		fi
	else
		display_alert "Extension: ${EXTENSION}: GRUB config sanity check passed" "UEFI_GRUB_TERMINAL!=gfxterm, skipping wallpaper check" "debug"
	fi

	# Remove host-side config.
	rm -f "${MOUNT}"/etc/default/grub.d/99-armbian-host-side.cfg

	undeploy_qemu_binary_from_chroot "$chroot_target" "grub"
	umount_chroot "$chroot_target/"

}

pre_umount_final_image__900_export_kernel_and_initramfs() {
	if [[ "${UEFI_EXPORT_KERNEL_INITRD}" == "yes" ]]; then
		display_alert "Extension: ${EXTENSION}: Exporting Kernel and Initrd for" "kexec" "info"
		# this writes to ${DESTIMG} directly, since debootstrap.sh will move them later.
		# capture the $MOUNT/boot/vmlinuz and initrd and send it out ${DESTIMG}
		run_host_command_logged ls -la "${MOUNT}"/boot/vmlinuz-* "${MOUNT}"/boot/initrd.img-* || true
		run_host_command_logged cp -pv "${MOUNT}"/boot/vmlinuz-* "${DESTIMG}/${version}.kernel"
		run_host_command_logged cp -pv "${MOUNT}"/boot/initrd.img-* "${DESTIMG}/${version}.initrd"
	fi
}

configure_grub() {
	display_alert "Extension: ${EXTENSION}: Configuring GRUB" "UEFI GRUB; SERIALCON=${SERIALCON}" "info"

	# If SERIALCON is _not_ tty1 or tty0, include a console=tty0 first.
	if [[ "${SERIALCON}" != "tty1" && "${SERIALCON}" != "tty0" ]]; then
		GRUB_CMDLINE_LINUX_DEFAULT+=" console=tty0"
	fi

	[[ -n "$SERIALCON" ]] &&
		GRUB_CMDLINE_LINUX_DEFAULT+=" console=${SERIALCON}"

	# Kernel cmdline. We always pass the graphical-Plymouth flags
	# (splash plymouth.ignore-serial-consoles) on UEFI systems,
	# regardless of whether this image is being built as CLI or
	# desktop. Two reasons:
	#   1. Users routinely add a desktop later via armbian-config
	#      and we don't want that to require regenerating grub.cfg.
	#      The .cfg is baked once at image-build time and stays
	#      put across desktop installs.
	#   2. Plymouth handles the "no theme installed" / "no DRM"
	#      cases gracefully — the flags are harmless on a CLI
	#      install. They are NOT harmless when wrong: the previous
	#      'splash=verbose' value was rejected by the kernel
	#      ("Unknown kernel command line parameters splash=verbose"
	#      in dmesg) AND interpreted by Plymouth as "render the
	#      verbose/text theme", so a desktop installed later still
	#      booted to a black/text screen.
	#
	# All images: 'loglevel=3'. The console shows critical kernel messages only, during
	# boot and after it. Kernel info and warning messages must not mix into the
	# login prompt or the first-run setup. 'dmesg' and the journal keep them.
	# With Plymouth: 'quiet'. A clean screen from GRUB to the splash (the logo on
	# desktops, the progress line on CLI images), then to the desktop or the
	# first-run wizard. The initramfs and the systemd boot status print nothing;
	# systemd still shows failures, and Esc shows the boot log.
	# Desktop images also hide the cursor. CLI images keep it for the console.
	# Without Plymouth (PLYMOUTH=no) the messages stay: else the screen is blank.
	GRUB_CMDLINE_LINUX_DEFAULT+=" splash plymouth.ignore-serial-consoles"
	if [[ "${PLYMOUTH}" == "yes" ]]; then
		GRUB_CMDLINE_LINUX_DEFAULT+=" quiet"
		[[ "${BUILD_DESKTOP}" == "yes" ]] && GRUB_CMDLINE_LINUX_DEFAULT+=" vt.global_cursor_default=0"
	fi
	# After 'quiet': the kernel applies both in order, and 'quiet' sets
	# CONFIG_CONSOLE_LOGLEVEL_QUIET. The console prints levels below 3:
	# critical (2) and worse. Errors (3), often harmless firmware noise
	# such as ACPI BIOS errors, go to 'dmesg' and the journal only.
	GRUB_CMDLINE_LINUX_DEFAULT+=" loglevel=3"
	if [[ "${ARCH}" == "amd64" ]]; then
		GRUB_CMDLINE_LINUX_DEFAULT+=" i915.force_probe=*"
	fi

	# Enable Armbian Wallpaper on GRUB
	if [[ "${VENDOR}" == Armbian ]]; then
		display_alert "Extension: ${EXTENSION}: Enabling" "Armbian Wallpaper on GRUB" "info"
		mkdir -p "${MOUNT}"/usr/share/desktop-base/
		cat <<- grubWallpaper >> "${MOUNT}"/usr/share/desktop-base/grub_background.sh
			WALLPAPER=/usr/share/images/grub/wallpaper.png
			COLOR_NORMAL=white/black
			COLOR_HIGHLIGHT=black/white
		grubWallpaper
		run_host_command_logged chmod -v +x "${MOUNT}"/usr/share/desktop-base/grub_background.sh
	fi

	display_alert "Extension: ${EXTENSION}: GRUB EFI kernel cmdline" "cmdline '${GRUB_CMDLINE_LINUX_DEFAULT}' distro=${UEFI_GRUB_DISTRO_NAME} timeout=${UEFI_GRUB_TIMEOUT}" ""
	# Menu font of the image, before update-grub sees the screen of the machine.
	# Desktop images mostly boot on laptops, often HiDPI: start with the 32 px font.
	declare grub_font="/boot/grub/fonts/unicode.pf2"
	[[ "${BUILD_DESKTOP}" == "yes" ]] && grub_font="/boot/grub/fonts/armbian-hidpi.pf2"

	# Hidden menu: Ubuntu GRUB shows it while Esc or Shift is held.
	# Debian GRUB has no such key check: wait 1 s for Esc.
	declare grub_timeout_style=menu grub_timeout="${UEFI_GRUB_TIMEOUT}"
	if [[ "${UEFI_GRUB_HIDDEN_MENU:-no}" == "yes" ]]; then
		grub_timeout_style=hidden
		grub_timeout=0
		[[ "${DISTRIBUTION}" == "Ubuntu" ]] || grub_timeout=1
	fi

	cat <<- grubCfgFrag >> "${MOUNT}"/etc/default/grub.d/98-armbian.cfg
		GRUB_CMDLINE_LINUX_DEFAULT="${GRUB_CMDLINE_LINUX_DEFAULT}"
		GRUB_TIMEOUT_STYLE=${grub_timeout_style}                 # Menu with Kernel options (Armbian or -generic), or hidden...
		GRUB_TIMEOUT=${grub_timeout}                             # ... for ${grub_timeout} seconds, then boot the Armbian default.
		GRUB_DISTRIBUTOR="${UEFI_GRUB_DISTRO_NAME}"              # On GRUB menu will show up as "Armbian GNU/Linux" (will show up in some UEFI BIOS boot menu (F8?) as "armbian", not on others)
		GRUB_BACKGROUND="/usr/share/images/grub/wallpaper.png"   # Armbian GRUB wallpaper. 05_debian_theme gives GRUB_BACKGROUND precedence over the WALLPAPER sourced from /usr/share/desktop-base/grub_background.sh, so the Armbian image wins even on Debian desktop images where desktop-base ships (and overwrites) that file to point at its own theme wallpaper (Trixie: ceratopsian). Ubuntu already showed the Armbian image; this makes it deterministic on both.
		GRUB_DISABLE_SUBMENU=y                                   # Do not put all kernel options into a submenu, instead, list them all on the main menu.
		GRUB_DISABLE_OS_PROBER=false                             # Have to be explicit about enabling os-prober
		GRUB_FONT="${grub_font}"                  # Be explicit about the font to use so Ubuntu does not freak out and mess gfxterm
		GRUB_GFXPAYLOAD_LINUX=text                               # Note the correct var name is GRUB_GFXPAYLOAD_LINUX, not GRUB_GFXPAYLOAD (the latter is silently ignored). The 'text' value disables Ubuntu's vt.handoff=7 injection: Ubuntu's grub2 10_linux only expands 'vt.handoff=7' inside grub.cfg's gfxmode function when the gfxpayload arg is exactly 'keep'. Setting it to 'text' makes the runtime check fail and the framebuffer console stays bound to fbcon for the entire userspace lifetime — which is what we want, otherwise after Plymouth quits on a CLI install (or after the user uninstalls the desktop), the kernel hands the framebuffer to VT7 waiting for an X server, nothing ever claims it, and the local console goes black even though getty@tty1 is running.
		GRUB_DISABLE_UUID=false                 # Be explicit about wanting UUID
		GRUB_DISABLE_LINUX_UUID=false          # Be explicit about wanting UUID
	grubCfgFrag

	# Hidden menu: show it when os-prober finds another system. Ubuntu
	# 30_os-prober does this already. Debian does not.
	cat <<- 'grubOtherOs' > "${MOUNT}"/etc/grub.d/31_armbian-other-os
		#!/bin/sh
		# Armbian: show the hidden GRUB menu for 10 s when another system is found.
		set -e
		[ "${GRUB_TIMEOUT_STYLE}" = hidden ] || exit 0
		# grub-mkconfig -o writes the output of each script to <cfg>.new.
		cfg="$(readlink /proc/$$/fd/1 || true)"
		case "$cfg" in
			*.new) [ -f "$cfg" ] || exit 0 ;;
			*) exit 0 ;; # output to a terminal or a pipe
		esac
		grep -q "osprober-" "$cfg" || exit 0
		cat <<- EOF
			set timeout_style=menu
			# timeout=-1 (recordfail): wait for the user. Keep it.
			if [ "\${timeout}" -ge 0 ]; then
			  if [ "\${timeout}" -lt 10 ]; then
			    set timeout=10
			  fi
			fi
		EOF
	grubOtherOs
	run_host_command_logged chmod -v +x "${MOUNT}"/etc/grub.d/31_armbian-other-os

	# Silent boot: 10_linux prints "Loading Linux ..." and "Loading initial ramdisk ..."
	# before each linux/initrd line. Debian always does; Ubuntu does with GRUB_DISABLE_SUBMENU=y.
	# This last grub.d script turns them into comments in grub.cfg.new when the cmdline has "quiet".
	# update-grub runs it on every kernel and GRUB upgrade.
	cat <<- 'grubQuietLoading' > "${MOUNT}"/etc/grub.d/99_armbian-quiet-loading
		#!/bin/sh
		# Armbian: with "quiet" on the kernel cmdline, hide the GRUB loading messages.
		set -e
		case " ${GRUB_CMDLINE_LINUX_DEFAULT} ${GRUB_CMDLINE_LINUX} " in
			*" quiet "*) ;;
			*) exit 0 ;;
		esac
		# grub-mkconfig -o writes the output of each script to <cfg>.new.
		cfg="$(readlink /proc/$$/fd/1 || true)"
		case "$cfg" in
			*.new) [ -f "$cfg" ] || exit 0 ;;
			*) exit 0 ;; # output to a terminal or a pipe
		esac
		# grub.cfg can hold password hashes: keep the copy private.
		umask 077
		tmp="$(mktemp "$cfg.quiet.XXXXXX")" || exit 0
		trap 'rm -f "$tmp"' EXIT
		# grub-mkconfig writes more to <cfg>.new after this script, at its own offset.
		# Keep the length: change "echo" to "#   " before an initrd or devicetree line.
		# The echo before the linux line becomes "clear", padded with spaces: it also
		# removes "Booting `...'", which GRUB prints itself when it starts the entry.
		# LC_ALL=C: length() and substr() count bytes, as the length check below.
		LC_ALL=C awk 'NR > 1 {
				if (prev ~ /^[ \t]*echo[ \t]/ && $0 ~ /^[ \t]*linux/) {
					n = length(prev); match(prev, /^[ \t]*/)
					line = substr(prev, 1, RLENGTH) "clear #"
					while (length(line) < n) line = line " "
					prev = substr(line, 1, n)
				} else if (prev ~ /^[ \t]*echo[ \t]/ && $0 ~ /^[ \t]*(initrd|devicetree)/) sub(/echo/, "#   ", prev)
				print prev
			}
			{ prev = $0 }
			END { if (NR) print prev }' "$cfg" > "$tmp"
		[ "$(wc -c < "$tmp")" -eq "$(wc -c < "$cfg")" ] || exit 0
		cat "$tmp" > "$cfg"
	grubQuietLoading
	chmod 0755 "${MOUNT}"/etc/grub.d/99_armbian-quiet-loading

	if [[ "a${UEFI_GRUB_DISABLE_OS_PROBER}" != "a" ]]; then
		cat <<- grubCfgFragHostSide >> "${MOUNT}"/etc/default/grub.d/98-armbian.cfg
			GRUB_DISABLE_OS_PROBER=${UEFI_GRUB_DISABLE_OS_PROBER}
		grubCfgFragHostSide
	fi

	if [[ "a${UEFI_GRUB_TERMINAL}" != "a" ]]; then
		# GRUB_TERMINAL also sets the input terminal. gfxterm and vga_text are output only:
		# as input, GRUB shows "terminal `gfxterm' isn't found" at each boot.
		declare grub_terminal_input="" grub_terminal
		for grub_terminal in ${UEFI_GRUB_TERMINAL}; do
			[[ "${grub_terminal}" == "gfxterm" || "${grub_terminal}" == "vga_text" ]] || grub_terminal_input+="${grub_terminal_input:+ }${grub_terminal}"
		done
		cat <<- grubCfgFragTerminal >> "${MOUNT}"/etc/default/grub.d/98-armbian.cfg
			GRUB_TERMINAL_OUTPUT="${UEFI_GRUB_TERMINAL}"
			GRUB_TERMINAL_INPUT="${grub_terminal_input:-console}"
		grubCfgFragTerminal
	fi

	# Menu font by panel: 32 px on a HiDPI panel (2560 px wide or more), else 16 px.
	# update-grub decides on each run. Without a connected display, the image font stays.
	# The image build skips it: the chroot sees the host's displays.
	cat <<- 'grubCfgFragHiDPI' >> "${MOUNT}"/etc/default/grub.d/98-armbian.cfg
		if [ ! -f /etc/default/grub.d/99-armbian-host-side.cfg ] && [ -f /boot/grub/fonts/armbian-hidpi.pf2 ]; then
		  _font=
		  for _status in /sys/class/drm/card*-*/status; do
		    [ "$(cat "$_status" 2> /dev/null)" = connected ] || continue
		    read -r _mode < "${_status%/status}/modes" 2> /dev/null || continue
		    if [ "${_mode%%x*}" -ge 2560 ] 2> /dev/null; then
		      _font=/boot/grub/fonts/armbian-hidpi.pf2
		      break
		    fi
		    _font=/boot/grub/fonts/unicode.pf2
		  done
		  [ -n "$_font" ] && GRUB_FONT="$_font"
		  unset _status _mode _font
		fi
		# update-grub fails on a missing font file. GRUB cannot read an encrypted root.
		[ -f "$GRUB_FONT" ] || GRUB_FONT=/boot/grub/fonts/unicode.pf2
		[ -f "$GRUB_FONT" ] || GRUB_FONT=/usr/share/grub/unicode.pf2
	grubCfgFragHiDPI
}
