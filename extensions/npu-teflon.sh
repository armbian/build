# @description Builds Mesa's Teflon TFLite delegate for the Allwinner A733 NPU and installs TensorFlow (+ LiteRT) into the image, together with a `tflite_runtime` shim so Mesa's Teflon tests run on the plain TensorFlow wheel. Requires the NPU-enabled sun60iw2 kernel (etnaviv bound to 3600000.npu) and a board with an A733 NPU.
#
# Kernel side: "sun60iw2: edge 7.3: enable A733 NPU (etnaviv) on Radxa Cubie
# A7A" (https://github.com/armbian/build/pull/11778) is merged; this extension
# covers the userspace side (Mesa Teflon delegate + TensorFlow runtime).

# Mesa source: the A733 NPU support is a patch stack on top of Mesa 26.1.7
# (tcmichals/mesa-cubie, branch cubie-npu-26.1). Upstream Mesa 26.1.7 already
# knows the chip (hwdb "vip9000nano-di+", 0x9000/0x9202) but its Teflon delegate
# crashes at creation on this board: etnaviv_screen() only sets
# pscreen->get_ml_device when the NPU core was found, and the ML fixes needed to
# drive the 8 NN cores of HW_V83 are in the patch stack, not upstream yet.
# Upstream 26.1.7 was tried on hardware and segfaulted; do not point
# NPU_MESA_REPO at plain upstream and expect it to work.
#
# Required fix on top of the patch stack: align() asserts a power-of-two
# alignment, but the convolution weights are padded to a multiple of 9 by the
# kernel layout. Without it, the delegate aborts in coeff_bo_max_size() with
# "util_is_power_of_two_nonzero(alignment)" (committed locally as
# "etnaviv/ml: use ALIGN_NPOT for the 9-byte weight padding").
function pre_customize_image__500_npu_teflon() {
	# The Teflon delegate needs etnaviv bound to the A733 NPU (edge only).
	[[ "${BRANCH}" == "edge" ]] || return 0
	display_alert "NPU Teflon" "building the Mesa Teflon delegate for the A733 NPU" "info"

	# Defaults live inside the hook: the extension manager re-sources only the
	# hook functions, so top-level variables from this file are not available.
	local mesa_repo="${NPU_MESA_REPO:-https://github.com/tcmichals/mesa-cubie.git}"
	local mesa_branch="${NPU_MESA_BRANCH:-cubie-npu-26.1}"
	# Use the `-` form: an explicit NPU_MESA_COMMIT= (empty) selects the
	# branch head, as the pin error message says. Unset keeps the pin.
	local mesa_commit="${NPU_MESA_COMMIT-71c0f9dcb1bb683fbcd8f47ac2df9b7d5f9236e6}"
	local pip_packages="${NPU_TEFLON_PIP_PACKAGES:-tensorflow ai-edge-litert 'numpy<2.6'}"
	local ninja_jobs="${NPU_TEFLON_NINJA_JOBS:-2}"
	local mesa_cache="${NPU_MESA_CACHE:-${SRC}/cache/sources/npu-mesa}"

	# Build dependencies (native arm64 compile inside the chroot) plus the
	# runtime libraries libteflon.so links against: z, drm, expat.
	display_alert "NPU Teflon" "installing build and runtime dependencies" "info"
	# Only what this Mesa configuration needs. gbm, EGL, GLX and the X11/
	# Wayland platforms are disabled. PyYAML is a hard meson requirement and
	# pycparser generates the etnaviv hwdb.
	chroot_sdcard_apt_get_install \
		meson ninja-build pkg-config bison flex \
		python3-mako python3-pycparser python3-yaml \
		gcc g++ make git ca-certificates python3-pip
	chroot_sdcard_apt_get_install libdrm2 libexpat1 zlib1g

	# Mesa requires Meson >= 1.4.0. Ubuntu noble ships 1.3.2, so install a
	# newer Meson with pip when the distribution package is too old.
	local meson_version
	meson_version="$(chroot_sdcard_with_stdout meson --version | tail -n1 | tr -d '[:space:]')"
	if [[ -n "${meson_version}" ]] && [[ "$(printf '%s\n' "${meson_version}" 1.4.0 | sort -V | head -n1)" != "1.4.0" ]]; then
		display_alert "NPU Teflon" "Meson ${meson_version} is too old; installing >= 1.4.0 with pip" "info"
		chroot_sdcard "pip3 install --break-system-packages 'meson>=1.4.0'"
	fi

	# The image can ship newer runtime libraries than the ones the trixie
	# -dev packages depend on (the A733 GPU stack does), and apt refuses the
	# implied downgrade. Then extract headers, pkg-config files and linker
	# symlinks from the .deb; the runtime library stays untouched.
	local dev_pkg
	for dev_pkg in libdrm-dev libexpat1-dev zlib1g-dev; do
		if chroot_sdcard "apt-get install -y --no-install-recommends ${dev_pkg}"; then
			continue
		fi
		display_alert "NPU Teflon" "${dev_pkg}: newer runtime library in the image, extracting from the .deb" "wrn"
		chroot_sdcard "set -e; cd /tmp; rm -rf devpkg; mkdir devpkg; cd devpkg; \
			apt-get download ${dev_pkg}; dpkg-deb -x ${dev_pkg}_*.deb root; \
			cp -a root/usr/include/. /usr/include/; \
			if [ -d root/usr/lib/aarch64-linux-gnu/pkgconfig ]; then \
				cp -an root/usr/lib/aarch64-linux-gnu/pkgconfig/. /usr/lib/aarch64-linux-gnu/pkgconfig/; \
			fi; \
			cp -an root/usr/lib/aarch64-linux-gnu/*.so /usr/lib/aarch64-linux-gnu/ 2>/dev/null || true; \
			cd /tmp; rm -rf devpkg"
	done

	# --- Mesa source: cached on the host, pinned commit -------------------
	display_alert "NPU Teflon" "fetching Mesa ${mesa_branch} (${mesa_repo})" "info"
	if [[ -d "${mesa_cache}/.git" ]]; then
		run_host_command_logged git -C "${mesa_cache}" fetch --depth 1 origin "${mesa_branch}"
		run_host_command_logged git -C "${mesa_cache}" checkout -f FETCH_HEAD
	else
		run_host_command_logged git clone --depth 1 --branch "${mesa_branch}" "${mesa_repo}" "${mesa_cache}"
	fi
	if [[ -n "${mesa_commit}" ]]; then
		local current_commit
		current_commit="$(git -C "${mesa_cache}" rev-parse HEAD)"
		if [[ "${current_commit}" != "${mesa_commit}" ]]; then
			if run_host_command_logged git -C "${mesa_cache}" fetch --depth 1 origin "${mesa_commit}"; then
				run_host_command_logged git -C "${mesa_cache}" checkout -f FETCH_HEAD
			else
				exit_with_error "NPU Teflon: cannot fetch pinned Mesa commit ${mesa_commit} (branch head ${current_commit}). Set NPU_MESA_COMMIT= to build the branch head."
			fi
		fi
	fi
	display_alert "NPU Teflon" "Mesa at $(git -C "${mesa_cache}" rev-parse --short HEAD)" "info"

	# --- Required fix: 9-byte weight padding is not a power of two ---------
	# A zero-context patch, applied with --unidiff-zero, so the hunk does not
	# depend on surrounding lines.
	local nn_v8="${mesa_cache}/src/gallium/drivers/etnaviv/etnaviv_ml_nn_v8.c"
	if grep -q 'ALIGN_NPOT(input_channels' "${nn_v8}"; then
		display_alert "NPU Teflon" "ALIGN_NPOT weight padding fix already present" "debug"
	elif grep -q 'align(input_channels \* operation->weight_height \* operation->weight_width, 9)' "${nn_v8}"; then
		cat > "${mesa_cache}/align-npot.patch" <<-'EOPATCH'
			--- a/src/gallium/drivers/etnaviv/etnaviv_ml_nn_v8.c
			+++ b/src/gallium/drivers/etnaviv/etnaviv_ml_nn_v8.c
			@@ -761 +761 @@
			-   unsigned kernel_bytes = align(input_channels * operation->weight_height * operation->weight_width, 9);
			+   unsigned kernel_bytes = ALIGN_NPOT(input_channels * operation->weight_height * operation->weight_width, 9);
		EOPATCH
		run_host_command_logged git -C "${mesa_cache}" apply --unidiff-zero align-npot.patch
		run_host_command_logged rm -f "${mesa_cache}/align-npot.patch"
		display_alert "NPU Teflon" "applied ALIGN_NPOT weight padding fix" "info"
	else
		exit_with_error "NPU Teflon: cannot find the 9-byte weight padding line in ${nn_v8}"
	fi

	# --- Build libteflon.so inside the image rootfs ------------------------
	display_alert "NPU Teflon" "building libteflon.so in the chroot (${ninja_jobs} jobs)" "info"
	rm -rf "${SDCARD}/tmp/npu-mesa"
	run_host_command_logged cp -a "${mesa_cache}" "${SDCARD}/tmp/npu-mesa"
	run_host_command_logged rm -rf "${SDCARD}/tmp/npu-mesa/.git" "${SDCARD}/tmp/npu-mesa/build"

	chroot_sdcard "cd /tmp/npu-mesa && \
		meson setup build \
			-Dgallium-drivers=etnaviv -Dteflon=true \
			-Dvulkan-drivers= -Dplatforms= -Dglx=disabled \
			-Degl=disabled -Dgles1=disabled -Dgles2=disabled \
			-Dgbm=disabled -Dllvm=disabled -Dzstd=disabled \
			-Dvalgrind=disabled -Dlibunwind=disabled -Dlmsensors=disabled \
			-Dbuild-tests=false -Dtools= -Dopengl=false \
			-Dgallium-vc4-neon=disabled -Dgallium-va=disabled -Dperfetto=false && \
		ninja -C build -j ${ninja_jobs} src/gallium/targets/teflon/libteflon.so && \
		install -m 755 build/src/gallium/targets/teflon/libteflon.so /usr/lib/libteflon.so" ||
		exit_with_error "NPU Teflon: Mesa build failed"

	# --- TensorFlow + LiteRT ---------------------------------------------
	display_alert "NPU Teflon" "installing ${pip_packages}" "info"
	chroot_sdcard "pip3 install --break-system-packages ${pip_packages}" ||
		exit_with_error "NPU Teflon: pip install failed"

	# Mesa's Teflon tests import tflite_runtime.interpreter; map that onto the
	# TensorFlow Lite Python API shipped by the tensorflow wheel.
	local site_packages
	site_packages="$(chroot_sdcard_with_stdout python3 -c 'import tensorflow, os; print(os.path.dirname(os.path.dirname(tensorflow.__file__)))' | tail -n1 | tr -d '[:space:]')"
	[[ -n "${site_packages}" ]] || exit_with_error "NPU Teflon: cannot locate tensorflow's site-packages"
	display_alert "NPU Teflon" "installing tflite_runtime shim in ${site_packages}" "info"
	mkdir -p "${SDCARD}${site_packages}/tflite_runtime"
	cat > "${SDCARD}${site_packages}/tflite_runtime/interpreter.py" <<-'EOSHIM'
		"""tflite_runtime shim backed by the TensorFlow Lite Python API.

		Mesa's Teflon tests import ``tflite_runtime.interpreter``. This module
		maps those names onto the equivalent TensorFlow objects so the tests run
		with the regular ``tensorflow`` wheel.
		"""

		from tensorflow.lite.python.interpreter import Interpreter  # noqa: F401
		from tensorflow.lite.python.interpreter import load_delegate  # noqa: F401
		from tensorflow.lite.python.interpreter import OpResolverType  # noqa: F401
	EOSHIM
	: > "${SDCARD}${site_packages}/tflite_runtime/__init__.py"

	# --- Cleanup ----------------------------------------------------------
	rm -rf "${SDCARD}/tmp/npu-mesa"
	display_alert "NPU Teflon" "done: /usr/lib/libteflon.so + ${pip_packages}" "info"
}
