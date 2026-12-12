#!/usr/bin/env bash
#
# SPDX-License-Identifier: GPL-2.0
#
# Copyright (c) 2013-2026 Igor Pecovnik, igor@armbian.com
#
# This file is a part of the Armbian Build Framework
# https://github.com/armbian/build/

compile_armbian-plymouth-theme() {
	: "${artifact_version:?artifact_version is not set}"

	declare cleanup_id="" tmp_dir=""
	prepare_temp_dir_in_workdir_and_schedule_cleanup "deb-armbian-plymouth-theme" cleanup_id tmp_dir # namerefs

	declare plymouth_theme_armbian_dir="armbian-plymouth-theme"
	mkdir -p "${tmp_dir}/${plymouth_theme_armbian_dir}"

	run_host_command_logged mkdir -p "${tmp_dir}/${plymouth_theme_armbian_dir}"/{DEBIAN,usr/share/plymouth/themes/armbian,usr/share/plymouth/themes/armbian-line,usr/share/plymouth/themes/armbian-line-logo}

	cd "${tmp_dir}/${plymouth_theme_armbian_dir}" || exit_with_error "can't change directory"

	# set up control file. fontconfig: the plymouth initramfs hook runs fc-cache; on Ubuntu
	# nothing else pulls it into a minimal image.
	cat <<- END > DEBIAN/control
		Package: armbian-plymouth-theme
		Version: ${artifact_version}
		Architecture: all
		Maintainer: $MAINTAINER <$MAINTAINERMAIL>
		Depends: plymouth, plymouth-themes, fontconfig
		Section: universe/x11
		Priority: optional
		Description: boot animation, logger and I/O multiplexer - Armbian theme
	END

	run_host_command_logged cp "${SRC}"/packages/plymouth-theme-armbian/debian/{postinst,prerm,postrm,triggers} \
		"${tmp_dir}/${plymouth_theme_armbian_dir}"/DEBIAN/
	chmod 755 "${tmp_dir}/${plymouth_theme_armbian_dir}"/DEBIAN/{postinst,prerm,postrm}

	# this requires `imagemagick`

	run_host_command_logged convert -resize 256x256 \
		"${SRC}"/packages/plymouth-theme-armbian/armbian-logo.png \
		"${tmp_dir}/${plymouth_theme_armbian_dir}"/usr/share/plymouth/themes/armbian/bgrt-fallback.png

	run_host_command_logged convert -resize 52x52 \
		"${SRC}"/packages/plymouth-theme-armbian/spinner.gif \
		"${tmp_dir}/${plymouth_theme_armbian_dir}"/usr/share/plymouth/themes/armbian/throbber-%04d.png

	run_host_command_logged cp "${SRC}"/packages/plymouth-theme-armbian/watermark.png \
		"${tmp_dir}/${plymouth_theme_armbian_dir}"/usr/share/plymouth/themes/armbian/

	run_host_command_logged cp "${SRC}"/packages/plymouth-theme-armbian/{bullet,capslock,entry,keyboard,keymap-render,lock}.png \
		"${tmp_dir}/${plymouth_theme_armbian_dir}"/usr/share/plymouth/themes/armbian/

	run_host_command_logged cp "${SRC}"/packages/plymouth-theme-armbian/armbian.plymouth \
		"${tmp_dir}/${plymouth_theme_armbian_dir}"/usr/share/plymouth/themes/armbian/

	# CLI images: one progress line (armbian-line). The colors are 1x1 images.
	run_host_command_logged cp "${SRC}"/packages/plymouth-theme-armbian/armbian-line/armbian-line.{plymouth,script} \
		"${tmp_dir}/${plymouth_theme_armbian_dir}"/usr/share/plymouth/themes/armbian-line/
	run_host_command_logged convert -size 1x1 "xc:#f26522" \
		"${tmp_dir}/${plymouth_theme_armbian_dir}"/usr/share/plymouth/themes/armbian-line/fill.png
	run_host_command_logged convert -size 1x1 "xc:#2a2a2a" \
		"${tmp_dir}/${plymouth_theme_armbian_dir}"/usr/share/plymouth/themes/armbian-line/track.png

	# armbian-line-logo: the same script and colors, plus the Armbian wordmark over the line.
	# logo.png: rsvg-convert -w 1200 logo.svg; logo.svg is the BSP armbian-logo-text-dark.svg with the reds as the line's orange (#f26522).
	declare line_logo_dir="${tmp_dir}/${plymouth_theme_armbian_dir}/usr/share/plymouth/themes/armbian-line-logo"
	run_host_command_logged cp "${SRC}"/packages/plymouth-theme-armbian/armbian-line-logo/{armbian-line-logo.plymouth,logo.png} "${line_logo_dir}"/
	run_host_command_logged cp "${SRC}"/packages/plymouth-theme-armbian/armbian-line/armbian-line.script "${line_logo_dir}"/armbian-line-logo.script
	run_host_command_logged cp "${tmp_dir}/${plymouth_theme_armbian_dir}"/usr/share/plymouth/themes/armbian-line/{fill,track}.png "${line_logo_dir}"/

	# Only failures from systemd on the console: no status lines around the splash.
	run_host_command_logged install -Dm644 "${SRC}"/packages/plymouth-theme-armbian/systemd/armbian-plymouth.conf \
		"${tmp_dir}/${plymouth_theme_armbian_dir}"/usr/lib/systemd/system.conf.d/armbian-plymouth.conf

	run_host_command_logged install -Dm755 "${SRC}"/packages/plymouth-theme-armbian/initramfs-hook \
		"${tmp_dir}/${plymouth_theme_armbian_dir}"/usr/share/initramfs-tools/hooks/armbian-plymouth-theme
	run_host_command_logged install -Dm755 "${SRC}"/packages/plymouth-theme-armbian/initramfs-hook-cryptroot \
		"${tmp_dir}/${plymouth_theme_armbian_dir}"/usr/share/initramfs-tools/hooks/armbian-plymouth-cryptroot

	dpkg_deb_build "${tmp_dir}/${plymouth_theme_armbian_dir}" "armbian-plymouth-theme"

	done_with_temp_dir "${cleanup_id}" # changes cwd to "${SRC}" and fires the cleanup function early
}
