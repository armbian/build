# @description FastRPC userspace for the Hexagon DSPs on Radxa Qualcomm boards. Installs `fastrpc` and `fastrpc-dev` from the Armbian repo once it is enabled in the image, puts the DSP side libraries for `BOARDFAMILY` and the board from a pinned `radxa-pkg/radxa-firmware` release (`linux-msm/hexagon-dsp-binaries` for `sa8775p`) into the BSP under /usr/share/qcom, and gives the `render` group and the seat user access to the FastRPC and system DMA heap nodes.

# The packages live in the Armbian repo, which image builds only enable from this hook on
function post_armbian_repo_customize_image__qcom_fastrpc_install() {
	chroot_sdcard_apt_get_install fastrpc fastrpc-dev
}

# Only the bodies of hooks count for the BSP version: keep the pinned versions inside them.
function post_family_tweaks_bsp__qcom_fastrpc_access() {
	# FastRPC and system DMA heap nodes for the render group and the seat user
	add_file_from_stdin_to_bsp_destination "/usr/lib/udev/rules.d/61-armbian-fastrpc.rules" <<- 'UDEV_RULES'
		ACTION=="add", SUBSYSTEM=="misc", KERNEL=="fastrpc-*", KERNEL!="*-secure", GROUP="render", MODE="0660", TAG+="uaccess"
		ACTION=="add", SUBSYSTEM=="dma_heap", KERNEL=="system", GROUP="render", MODE="0660", TAG+="uaccess"
	UDEV_RULES

	# Group used by the fastrpc udev rules, udev drops those lines while it is missing
	add_file_from_stdin_to_bsp_destination "/usr/lib/sysusers.d/armbian-fastrpc.conf" <<- 'SYSUSERS'
		g fastrpc -
	SYSUSERS
	postinst_functions+=(qcom_fastrpc_bsp_cli_postinst_group)
}

# Radxa has no libraries of its own for QCS9075, only links to these.
# Their version must match the DSP firmware (qcom/sa8775p/*dsp*.mbn in linux-firmware): update both together.
function post_family_tweaks_bsp__qcom_fastrpc_hexagon_dsp_libs() {
	[[ "${BOARDFAMILY}" == "sa8775p" ]] || return 0
	declare commit="f37e22362bf0068bad84ad614e5598a43b979542" # tag 20261224
	declare source="sa8775p/Qualcomm/SA8775P-RIDE"
	declare dsp_dir="usr/share/qcom/qcs9075/radxa/${BOARD#radxa-}/dsp" # known to setup-dsp.sh of the fastrpc package
	declare -a libs=(
		adsp-DSP.AT.1.0.1-00205-LEMANS-1
		cdsp-DSP.AT.1.0.1-00204-LEMANS-1
		cdsp1-DSP.AT.1.0.1-00204-LEMANS-1
		gdsp0-DSP.AT.1.0.1-00204-LEMANS-1
		gdsp1-DSP.AT.1.0.1-00204-LEMANS-1
	)
	declare repo="${SRC}/cache/qcom-fastrpc/hexagon-dsp-binaries-${commit}" lib

	display_alert "Adding DSP libraries" "${EXTENSION}: hexagon-dsp-binaries ${commit:0:12}" "info"
	if [[ ! -f "${repo}/.complete" ]]; then
		run_host_command_logged rm -rf "${repo}"
		run_host_command_logged git init -q "${repo}"
		run_host_command_logged git -C "${repo}" remote add origin "https://github.com/linux-msm/hexagon-dsp-binaries"
		run_host_command_logged git -C "${repo}" config core.sparseCheckout true
		printf '/%s/\n' "${libs[@]/#/${source}/}" > "${repo}/.git/info/sparse-checkout"
		echo "/LICENSE.qcom-2" >> "${repo}/.git/info/sparse-checkout"
		do_with_retries 3 run_host_command_logged git -C "${repo}" fetch -q --depth 1 --filter=blob:none origin "${commit}"
		do_with_retries 3 run_host_command_logged git -C "${repo}" checkout -q FETCH_HEAD
		run_host_command_logged touch "${repo}/.complete"
	fi

	for lib in "${libs[@]}"; do
		[[ -n "$(compgen -G "${repo}/${source}/${lib}/fastrpc_shell_*")" ]] || exit_with_error "${EXTENSION}: DSP libraries missing" "${lib}"
		run_host_command_logged mkdir -p "${destination}/${dsp_dir}/${lib%%-*}"
		run_host_command_logged install -m 0644 "${repo}/${source}/${lib}"/* "${repo}/LICENSE.qcom-2" "${destination}/${dsp_dir}/${lib%%-*}/"
	done
}

function post_family_tweaks_bsp__qcom_fastrpc_radxa_dsp_libs() {
	[[ "${BOARDFAMILY}" != "sa8775p" ]] || return 0
	# Pinned radxa-firmware release and per-SoC checksum
	declare fw_version="0.2.44" sha256
	case "${BOARDFAMILY}" in
		qcs6490) sha256="af10e7ff9b786bf3168bbcc46c0eb2d695387bec7b0ac202f6a42237f2b3e778" ;;
		sc8280xp) sha256="c39537e9647641258ad8509a58983ecafe93af03e820343f295188c073dc6f72" ;;
		*) exit_with_error "${EXTENSION}: no radxa-firmware checksum for '${BOARDFAMILY}'" ;;
	esac
	declare deb_name="radxa-firmware-${BOARDFAMILY}_${fw_version}_all.deb"
	declare deb_url="https://github.com/radxa-pkg/radxa-firmware/releases/download/${fw_version}/${deb_name}"
	declare cache_dir="${SRC}/cache/qcom-fastrpc"
	declare deb_path="${cache_dir}/${deb_name}"
	declare dsp_dir="usr/share/qcom/${BOARDFAMILY}/radxa/${BOARD#radxa-}/dsp"

	display_alert "Adding DSP libraries" "${EXTENSION}: radxa-firmware ${fw_version} ${BOARD#radxa-}" "info"
	run_host_command_logged mkdir -p "${cache_dir}"
	if ! printf '%s  %s\n' "${sha256}" "${deb_path}" | sha256sum --check --quiet - > /dev/null 2>&1; then
		declare deb_tmp
		deb_tmp="$(mktemp "${deb_path}.XXXXXX")"
		run_host_command_logged curl --fail --silent --show-error --location --retry 3 -o "${deb_tmp}" "${deb_url}"
		printf '%s  %s\n' "${sha256}" "${deb_tmp}" | sha256sum --check --quiet - ||
			exit_with_error "${EXTENSION}: checksum mismatch for ${deb_name}"
		run_host_command_logged mv -f "${deb_tmp}" "${deb_path}"
	fi

	declare extract_dir
	extract_dir="$(mktemp -d "${WORKDIR}/qcom-fastrpc.XXXXXX")"
	run_host_command_logged dpkg-deb -x "${deb_path}" "${extract_dir}"
	[[ -d "${extract_dir}/${dsp_dir}/cdsp" ]] || exit_with_error "${EXTENSION}: ${dsp_dir}/cdsp missing in ${deb_name}"
	run_host_command_logged mkdir -p "${destination}/${dsp_dir}"
	run_host_command_logged cp -a "${extract_dir}/${dsp_dir}/." "${destination}/${dsp_dir}/"
	run_host_command_logged rm -rf "${extract_dir}"
}

# Copied inline into the bsp-cli postinst, so no return or local
function qcom_fastrpc_bsp_cli_postinst_group() {
	if [[ "$1" == "configure" ]]; then
		systemd-sysusers armbian-fastrpc.conf || true
	fi
}
