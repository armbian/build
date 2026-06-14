#
# SPDX-License-Identifier: GPL-2.0
# Copyright (c) 2026 Ricardo Pardini <ricardo@pardini.net>
# This file is a part of the Armbian Build Framework https://github.com/armbian/build/
#

# @description Pre-installs Kodi GBM (kodi-rockchip-gbm from github.com/armsurvivors/kodi-rockchip-deb) on a CLI image, and starts it when the first login is complete. Mostly tested on Rockchip rk35xx; also reported to work on Allwinner, Amlogic, MediaTek and Qualcomm. Vendor kernels get the `rkmpp` FFmpeg flavor, all others `v4l2requests` (use a recent kernel). Mesa is always the newest the release has (trixie: from trixie-backports); no Mali blobs.
#
# Variables, all optional:
# - KODI_GBM_FLAVOR: FFmpeg flavor, `rkmpp` or `v4l2requests`. Default: `rkmpp` for BRANCH=vendor*, `v4l2requests` for all others.
#   Set it to force a flavor, eg. `rkmpp` on an edge kernel with MPP overlays.
# - KODI_GBM_RELEASE_TAG: kodi-rockchip-deb release tag. Default: the latest release.
# - KODI_GBM_PANTHOR_OVERLAY: `no` to not add the vendor panthor overlay on rk3588. Default `yes`.

function extension_prepare_config__kodi_gbm() {
	display_alert "Preparing extension" "${EXTENSION}" "info"

	# Kodi GBM takes the screen itself: CLI image, no desktop. Not minimal either.
	if [[ "${BUILD_DESKTOP}" == "yes" ]]; then
		exit_with_error "${EXTENSION} needs a CLI image: Kodi GBM takes the screen itself. Use BUILD_DESKTOP=no."
	fi
	declare -g BUILD_DESKTOP="no"
	declare -g BUILD_MINIMAL="no"

	if [[ ! "${RELEASE}" =~ ^(trixie|forky|resolute)$ ]]; then
		exit_with_error "${EXTENSION} needs RELEASE trixie, forky or resolute (kodi-rockchip-deb builds for those). RELEASE: ${RELEASE}"
	fi

	# Vendor kernels: MPP. All others: mainline V4L2 stateless decoders, which need a recent kernel.
	declare default_flavor
	case "${BRANCH}" in
		vendor*) default_flavor="rkmpp" ;;
		*) default_flavor="v4l2requests" ;;
	esac
	declare -g KODI_GBM_FLAVOR="${KODI_GBM_FLAVOR:-"${default_flavor}"}"
	case "${KODI_GBM_FLAVOR}" in
		rkmpp | v4l2requests) ;;
		*) exit_with_error "${EXTENSION}: KODI_GBM_FLAVOR must be rkmpp or v4l2requests. KODI_GBM_FLAVOR: ${KODI_GBM_FLAVOR}" ;;
	esac
	declare -g KODI_GBM_RELEASE_TAG="${KODI_GBM_RELEASE_TAG:-"latest"}"
	display_alert "${EXTENSION}" "${RELEASE} ${BRANCH}: flavor ${KODI_GBM_FLAVOR}, release ${KODI_GBM_RELEASE_TAG}" "info"

	# The rk3588 vendor kernel binds kbase to the GPU, which needs Mali blobs. Its overlay switches the GPU to panthor
	# (Mesa). Only rk3588/rk3588s have that overlay and a Mali-G610: the other rk35xx have a Bifrost GPU, which panthor
	# can't drive, and their DT has no gpu_panthor node, so the overlay would fail and the boot script would drop all
	# overlays. Boards with panthor in their own DT need nothing. Mainline uses panthor/panfrost by itself.
	# Use the full overlay name: the boot script takes it with any OVERLAY_PREFIX list. The short name (panthor-gpu) is
	# the same overlay where the list has rockchip-rk3588: don't add it twice.
	declare soc="${BOOT_SOC:-"$(basename "${BOOT_FDT_FILE:-none}" | cut -d- -f1)"}"
	declare panthor_overlay="rockchip-rk3588-panthor-gpu"
	if [[ "${KODI_GBM_PANTHOR_OVERLAY:-yes}" == "yes" && "${BRANCH}" == vendor* && "${soc}" == rk3588* ]]; then
		if [[ " ${DEFAULT_OVERLAYS//,/ } " == *" ${panthor_overlay} "* || " ${DEFAULT_OVERLAYS//,/ } " == *" panthor-gpu "* ]]; then
			display_alert "${EXTENSION}" "DEFAULT_OVERLAYS already has the panthor overlay: ${DEFAULT_OVERLAYS}" "info"
		else
			display_alert "${EXTENSION}" "${soc} vendor: adding ${panthor_overlay} to DEFAULT_OVERLAYS" "info"
			declare -g DEFAULT_OVERLAYS="${DEFAULT_OVERLAYS:+"${DEFAULT_OVERLAYS} "}${panthor_overlay}"
		fi
	fi

	EXTRA_IMAGE_SUFFIXES+=("-kodi") # global array
	return 0
}

# Trixie's Mesa is too old for some GPUs (Mali-G310 needs >= 25.2): take Mesa from trixie-backports, also on upgrades.
# libdrm too, for when a backported Mesa needs a newer one. The Kodi .deb's dependencies don't ask for these versions.
function pre_customize_image__890_kodi_gbm_mesa_backports() {
	[[ "${RELEASE}" == "trixie" ]] || return 0
	display_alert "${EXTENSION}" "Mesa and libdrm from trixie-backports" "info"
	cat <<- MESA_BACKPORTS_PIN > "${SDCARD}/etc/apt/preferences.d/mesa-backports"
		Package: src:mesa
		Pin: release n=trixie-backports
		Pin-Priority: 990

		Package: src:libdrm
		Pin: release n=trixie-backports
		Pin-Priority: 990
	MESA_BACKPORTS_PIN
	chroot_sdcard_apt_get_install libgbm1 libegl-mesa0 libgles2 mesa-libgallium libgl1-mesa-dri # no Vulkan: Kodi GBM is GLES-only
}

# Done here, and directly, instead of with add_packages_to_image(): after the Mesa pin.
function pre_customize_image__900_kodi_gbm_packages() {
	display_alert "${EXTENSION}" "Installing extra packages" "info"
	chroot_sdcard_apt_get_install alsa-utils ir-keytable evtest avahi-daemon udisks2 dbus
}

function pre_customize_image__905_kodi_gbm() {
	declare repo_url="https://github.com/armsurvivors/kodi-rockchip-deb"
	declare release_tag="${KODI_GBM_RELEASE_TAG}"

	# "latest": the tag that the releases/latest redirect points to (no API call, no rate limit).
	if [[ "${release_tag}" == "latest" ]]; then
		declare latest_url
		latest_url="$(curl --silent --show-error --fail --location --retry 3 --output /dev/null --write-out '%{url_effective}' "${repo_url}/releases/latest")"
		release_tag="${latest_url##*/releases/tag/}"
		[[ -n "${release_tag}" && "${release_tag}" != "${latest_url}" ]] || exit_with_error "${EXTENSION}: could not resolve the latest release of ${repo_url}: ${latest_url}"
	fi

	declare deb_file="kodi-rockchip-gbm_${ARCH}_${KODI_GBM_FLAVOR}_${RELEASE}.deb"
	declare down_url="${repo_url}/releases/download/${release_tag}/${deb_file}"
	declare down_dir="${SRC}/cache/kodi-rockchip-deb"
	declare full_deb_path="${down_dir}/${release_tag}_${deb_file}"
	display_alert "${EXTENSION}" "Adding ${deb_file} from release ${release_tag}" "info"

	mkdir -p "${down_dir}"
	if [[ ! -f "${full_deb_path}" ]]; then
		display_alert "${EXTENSION}" "Downloading ${down_url}" "info"
		do_with_retries 3 wget --progress=dot:mega --local-encoding=UTF-8 --output-document="${full_deb_path}.tmp" "${down_url}"
		mv -v "${full_deb_path}.tmp" "${full_deb_path}"
	fi

	cp -v "${full_deb_path}" "${SDCARD}/root/${deb_file}"
	chroot_sdcard_apt_get_install "/root/${deb_file}"
	rm -v "${SDCARD}/root/${deb_file}"

	return 0
}

# Kodi starts when the first login is complete (armbian-firstlogin), not before: it would take the screen from the
# first login setup on tty1. kodi.service: ALSA output.
function pre_customize_image__920_config_kodi_gbm() {
	display_alert "${EXTENSION}" "kodi.service starts after the first login" "info"
	mkdir -p "${SDCARD}/etc/armbian/firstlogin/on-completed-start-units.d"
	echo "kodi.service" > "${SDCARD}/etc/armbian/firstlogin/on-completed-start-units.d/kodi-rockchip-gbm"
}

# Plymouth: the Armbian wordmark over the progress line (armbian-line-logo), and the handover of display managers.
# Plymouth stops drawing before Kodi starts but keeps tty1 in graphics mode: no console messages in between. Kodi
# takes the screen, then Plymouth quits, keeping its last frame. plymouth-quit.service does not run, and getty@tty1
# would set tty1 back to text. Kodi as DRM master: debugfs, at most 20 s. Both Kodi units.
# The theme set here is not the package's own choice (/var/lib/armbian-plymouth-theme/theme): upgrades keep it.
function pre_customize_image__925_kodi_gbm_plymouth() {
	[[ "${PLYMOUTH}" == "yes" ]] || return 0
	display_alert "${EXTENSION}" "Plymouth: armbian-line-logo theme, handover to Kodi" "info"
	if [[ -x "${SDCARD}/usr/sbin/plymouth-set-default-theme" ]]; then # Debian
		chroot_sdcard plymouth-set-default-theme armbian-line-logo
	else # Ubuntu doesn't have it: use the alternative, registered by the armbian-plymouth-theme package
		chroot_sdcard update-alternatives --set default.plymouth /usr/share/plymouth/themes/armbian-line-logo/armbian-line-logo.plymouth
	fi

	declare unit
	for unit in kodi kodi-pulse; do
		mkdir -p "${SDCARD}/etc/systemd/system/${unit}.service.d"
		cat <<- 'PLYMOUTH_HANDOVER' > "${SDCARD}/etc/systemd/system/${unit}.service.d/plymouth-handover.conf"
			# kodi-gbm: Plymouth stops drawing but keeps tty1 in graphics mode, Kodi takes the screen, then
			# Plymouth quits and keeps its last frame. getty@tty1 would set tty1 back to text.
			[Unit]
			Conflicts=plymouth-quit.service getty@tty1.service
			After=plymouth-quit.service plymouth-start.service systemd-user-sessions.service getty@tty1.service
			OnFailure=plymouth-quit.service

			[Service]
			ExecStartPre=-/usr/bin/plymouth deactivate
			# Quit Plymouth once Kodi is DRM master (debugfs), at most after 20 s.
			ExecStartPost=-/bin/sh -c "for i in $$(seq 100); do awk '$$1 ~ /^kodi/ && $$4 == \"y\" {f=1} END {exit !f}' /sys/kernel/debug/dri/*/clients 2>/dev/null && break; sleep 0.2; done; exec /usr/bin/plymouth quit --retain-splash"
		PLYMOUTH_HANDOVER
	done
}
