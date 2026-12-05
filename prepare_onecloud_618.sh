#!/usr/bin/env bash
###############################################################################
# prepare_onecloud_618.sh  (v2)
# 为玩客云 (onecloud / meson8b / 32位 meson) 把 Armbian 构建抬升到 6.18
#
# v2 变化:
#   - 保留 v1 的版本号抬升 + 由 meson-6.12 生成 meson-6.18
#   - 新增补丁黑名单: 6.18 上打不上 / 不属于 headless 目标的补丁改名 .disabled
#     (Armbian 只应用 .patch 等已知后缀, .disabled 会被自动跳过)
#   - 用 PATCH_PROFILE 选择预设: headless(默认, 无HDMI先跑通) | keepall(仅抬版本不禁用)
#
# 可用环境变量覆盖:
#   ONECLOUD_VERSION=6.18.66   只给小版本(自动加 v 前缀)
#   KERNEL_MM=6.18             major.minor
#   KERNEL_TAG=v6.18.66        直接指定完整 tag (优先于 ONECLOUD_VERSION)
#   BUILD_DIR=build            armbian/build 检出目录(CI 中为 build)
#   PATCH_PROFILE=headless     headless | keepall
###############################################################################
set -euo pipefail

BUILD_DIR="${BUILD_DIR:-build}"
PROFILE="${PATCH_PROFILE:-headless}"
SRC_FAMILY="${BUILD_DIR}/config/sources/families/include/meson_common.inc"
SRC_PATCHDIR="${BUILD_DIR}/patch/kernel/archive/meson-6.12"
DST_PATCHDIR="${BUILD_DIR}/patch/kernel/archive/meson-6.18"

# ---- 版本号 ---------------------------------------------------------------
KERNEL_MM="${KERNEL_MM:-6.18}"
if [[ -n "${KERNEL_TAG:-}" ]]; then
  KERNEL_TAG_VAL="${KERNEL_TAG}"
else
  get_v=${{ env.ONECLOUD_VERSION }}
  V="${ONECLOUD_VERSION:-$get_v}"
  [[ "${V}" == v* ]] && KERNEL_TAG_VAL="${V}" || KERNEL_TAG_VAL="v${V}"
fi

[[ -f "${SRC_FAMILY}" ]] || { echo "[ERR] 找不到 ${SRC_FAMILY} (BUILD_DIR=${BUILD_DIR})"; exit 1; }
[[ -d "${SRC_PATCHDIR}" ]] || { echo "[ERR] 找不到 ${SRC_PATCHDIR}"; exit 1; }

echo "== 1) 抬升 KERNEL_MAJOR_MINOR / KERNELBRANCH (${KERNEL_MM} / ${KERNEL_TAG_VAL}) =="
# major.minor: 把 current 分支里的 6.12 抬到目标版本
sed -i -E "s|(declare -g KERNEL_MAJOR_MINOR=\")6\\.12(\")|\1${KERNEL_MM}\2|" "${SRC_FAMILY}"
# KERNELBRANCH: 兼容 tag:v6.12.xx(可能带行尾注释) 两种写法
sed -i -E "s|(declare -g KERNELBRANCH=\")tag:v6\\.12[^\"]*(\".*)|\1tag:${KERNEL_TAG_VAL}\2|" "${SRC_FAMILY}"

grep -n 'KERNEL_MAJOR_MINOR\|KERNELBRANCH' "${SRC_FAMILY}" | grep -E "${KERNEL_MM}|${KERNEL_TAG_VAL}" \
  || { echo "[ERR] 版本行替换失败, 请检查 ${SRC_FAMILY} 原文格式"; exit 1; }

# ---- 生成 6.18 补丁目录 ----------------------------------------------------
echo "== 2) 由 meson-6.12 生成 meson-6.18 =="
rm -rf "${DST_PATCHDIR}"
mkdir -p "${DST_PATCHDIR}"
cp -a "${SRC_PATCHDIR}/." "${DST_PATCHDIR}/"
# 上一轮可能留下的 .disabled 先复位, 保证可重复执行
find "${DST_PATCHDIR}" -name '*.patch.disabled' -exec sh -c 'mv "$1" "${1%.disabled}"' _ {} \; 2>/dev/null || true

# ---- 覆盖 0052 (沿用你原工作流的外部依赖) ---------------------------------
OVR="${DST_PATCHDIR}/0052-drm-meson-Describe-the-HDMI-PHY-frequency-limits-of-.patch"
if [[ -f "${OVR}" ]]; then
  echo "== 3) 覆盖 0052 HDMI PHY 补丁 (rmoyulong/Template) =="
  curl -L --retry 3 -o "${OVR}" \
    "https://raw.githubusercontent.com/rmoyulong/Template/master/patch/0052-drm-meson-Describe-the-HDMI-PHY-frequency-limits-of-.patch" \
    || echo "[WARN] 0052 下载失败(headless 下它会被禁用, 可忽略)"
fi

# ---- 补丁黑名单 ------------------------------------------------------------
# 子串匹配补丁文件名, 命中即改名 .disabled 跳过
DISABLE_KEYS=()
if [[ "${PROFILE}" == "headless" ]]; then
  echo "== 4) PATCH_PROFILE=headless: 禁用 HDMI/CVBS 显示链与 6.18 失效补丁 =="
  DISABLE_KEYS=(
    # --- CVBS / 复合视频 phy + drm (0013-0016), 0016 fatal ---
    "0013-" "0014-" "0015-" "0016-"
    # --- 以太网 RMII / rtc 时钟: 9-fatal 中的 clk 组 ---
    # --- 以太网 RMII / rtc 时钟: Meson6/Meson8(非8b) 网卡 glue, 玩客云走 dwmac-meson8b.c 不需要 ---
    # 0018/0026 是失效 .txt 文档; 0020/0023/0027 是代码; 0024 改 meson6_dwmac_init(), 6.18 上 4 hunk 全 FAILED
    "0018-" "0020-" "0023-" "0024-" "0026-" "0027-"
    # --- drm-meson Meson8/8b HDMI 整条 WiP 链 (0045-0064,0066,0067), 含 fatal 的 0047/0053 ---
    "0045-" "0046-" "0047-" "0048-" "0049-" "0050-" "0051-" "0052-"
    "0053-" "0054-" "0055-" "0056-" "0057-" "0058-" "0059-" "0060-"
    "0061-" "0062-" "0063-" "0064-" "0066-" "0067-"
    # --- PWM 回退 (主要为显示服务, fatal) ---
    "generic-Revert-pwm"
    # --- 玩客云 DTS 的 HDMI 部分: 驱动链移除后必须连同节点去掉, 否则 dtbs 报 undefined symbol ---
    "onecloud-0002"
  )
elif [[ "${PROFILE}" == "keepall" ]]; then
  echo "== 4) PATCH_PROFILE=keepall: 不禁用任何补丁(仅抬版本, 会复现 9 fatal)"
else
  echo "[ERR] 未知 PATCH_PROFILE=${PROFILE} (headless|keepall)"; exit 1
fi

disabled=0
if [[ ${#DISABLE_KEYS[@]} -gt 0 ]]; then
  for p in "${DST_PATCHDIR}"/*.patch; do
    [[ -e "$p" ]] || continue
    base="$(basename "$p")"
    for k in "${DISABLE_KEYS[@]}"; do
      if [[ "$base" == *"$k"* ]]; then
        mv "$p" "${p}.disabled"
        echo "    disable: ${base}"
        disabled=$((disabled+1))
        break
      fi
    done
  done
fi

active=$(find "${DST_PATCHDIR}" -maxdepth 1 -name '*.patch' | wc -l | tr -d ' ')
echo "------------------------------------------------------------------"
echo "VERSION : ${KERNEL_MM} / ${KERNEL_TAG_VAL}   PROFILE=${PROFILE}"
echo "PATCHDIR: ${DST_PATCHDIR}"
echo "禁用补丁: ${disabled}   生效补丁: ${active}"
echo "保留的关键补丁(应为下列功能): USB2-OTG(0007-0012) / TrustZone(0029-0034) / onecloud-0001 DTS"
echo "------------------------------------------------------------------"

#sed -i 's/^avahi-autoipd$/# avahi-autoipd/' build/config/cli/sid/main/packages.additional
