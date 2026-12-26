# @description Installs the `armbian-config` management tool into the image from Armbian's own APT repository. Adds `http://github.armbian.com/configng` (stable/main, signed by `APT_SIGNING_KEY_FILE`) as an APT source and installs the package in the chroot, both unless `SKIP_ARMBIAN_CONFIG=yes`. Packages are built from `armbian/configng` and merged into the main repo periodically.

# Install armbian config from repo. Now it is producing externally https://github.com/armbian/configng
# and they are moved to main armbian repo periodically

function custom_apt_repo__add_armbian-github-repo() {
	# SKIP_ARMBIAN_CONFIG=yes: no armbian-config repo, at any stage (and no armbian-config, see below).
	if [[ "${SKIP_ARMBIAN_CONFIG:-no}" == "yes" ]]; then
		display_alert "Extension: ${EXTENSION}" "SKIP_ARMBIAN_CONFIG=yes: not adding the armbian-config repo (${CUSTOM_REPO_WHEN})" "info"
		return 0
	fi
	cat <<- EOF > "${SDCARD}"/etc/apt/sources.list.d/armbian-config.sources
		Types: deb
		URIs: http://github.armbian.com/configng
		Suites: stable
		Components: main
		Signed-By: ${APT_SIGNING_KEY_FILE}
	EOF
}

function post_armbian_repo_customize_image__install_armbian-config() {
	# The package ships /etc/apt/sources.list.d/armbian-config.sources itself: installing it would add the repo again.
	if [[ "${SKIP_ARMBIAN_CONFIG:-no}" == "yes" ]]; then
		display_alert "Extension: ${EXTENSION}" "SKIP_ARMBIAN_CONFIG=yes: not installing armbian-config (it ships the armbian-config repo)" "info"
		return 0
	fi
	chroot_sdcard_apt_get_install "armbian-config"
}
