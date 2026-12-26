# @description Image for NVIDIA GB10 machines (DGX Spark series) on uefi-arm64: the NVIDIA driver, also on minimal images, and the NVIDIA container toolkit. Adds the `-gb10` image suffix, so the download pages can show these images apart.

enable_extension "nvidia"

function extension_prepare_config__nvidia_gb10() {
	EXTRA_IMAGE_SUFFIXES+=("-gb10")
	# GB10 is often a headless GPU server: install the driver on minimal images too.
	declare -g NVIDIA_ON_MINIMAL="yes"
}

# Runs after the build enables the Armbian repository: the toolkit comes from it.
function post_repo_customize_image__nvidia_gb10_container_toolkit() {
	# The DGX Spark series images promise the toolkit: a missing package fails the build.
	if ! chroot_sdcard "apt-cache show nvidia-container-toolkit > /dev/null 2>&1"; then
		exit_with_error "Extension: ${EXTENSION}: nvidia-container-toolkit is not in the ${RELEASE} apt sources"
	fi
	display_alert "Extension: ${EXTENSION}" "installing nvidia-container-toolkit" "info"
	chroot_sdcard_apt_get_install nvidia-container-toolkit
}
