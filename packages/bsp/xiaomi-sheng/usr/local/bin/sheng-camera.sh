#!/bin/bash
# sheng-camera: mainline qcom-camss bring-up helper for Xiaomi Pad 6S Pro (sheng).
# Needs v4l-utils (media-ctl, v4l2-ctl).

usage() {
	cat <<'USAGE'
usage: sheng-camera <command> [WxH] [out.raw]

  topology              dump the media graph and camera dmesg lines
  links                 show camera related entities and links
  main   [WxH] [out]    rear main camera: s5kjn1, csiphy3, video0 (default 4080x3060)
  front  [WxH] [out]    front camera: ov32d40, csiphy4, video3 (default 3264x2448)
  ultra  [WxH] [out]    ultrawide: ov02b1b, csiphy1, video6 (default 1600x1200)
  capture <main|front|ultra> [WxH] [out]
USAGE
}

need_tools() {
	command -v media-ctl >/dev/null 2>&1 || { echo "media-ctl missing: apt install v4l-utils" >&2; exit 1; }
	command -v v4l2-ctl >/dev/null 2>&1 || { echo "v4l2-ctl missing: apt install v4l-utils" >&2; exit 1; }
}

dmesg_tail() {
	echo '--- camera dmesg ---'
	dmesg | grep -iE 'camss|csiphy|csid|vfe|s5kjn1|ov32d40|ov02b1b|cci' | tail -30
}

has_entity() {
	media-ctl -p 2>/dev/null | grep -qF "\"$1\""
}

set_link() {
	local src="$1" spad="$2" dst="$3" dpad="$4" on="$5"
	media-ctl -l "\"$src\":$spad -> \"$dst\":$dpad[$on]" >/dev/null 2>&1 \
		|| echo "warn: cannot set link $src:$spad -> $dst:$dpad" >&2
}

set_fmt() {
	local ent="$1" pad="$2" fmt="$3"
	media-ctl -V "\"$ent\":$pad [fmt:$fmt]" >/dev/null 2>&1 \
		|| echo "warn: cannot set format on $ent:$pad" >&2
}

capture() {
	local sensor="$1" csiphy="$2" csid="$3" vfe="$4" video="$5"
	local mbus="$6" w="$7" h="$8" pixfmt="$9" out="${10}"
	local fmt="$mbus/${w}x${h}"

	has_entity "$sensor" || { echo "error: entity '$sensor' not found; run: sheng-camera topology" >&2; return 1; }

	echo "$sensor: $csiphy -> $csid -> $vfe -> $video, ${w}x${h} $mbus -> $pixfmt"
	set_link "$csiphy" 1 "$csid" 0 1
	set_link "$csid" 1 "$vfe" 0 1
	set_fmt "$sensor" 0 "$fmt"
	set_fmt "$csiphy" 0 "$fmt"
	set_fmt "$csiphy" 1 "$fmt"
	set_fmt "$csid" 0 "$fmt"
	set_fmt "$csid" 1 "$fmt"
	set_fmt "$vfe" 0 "$fmt"

	rm -f "$out"
	v4l2-ctl -d "$video" --set-fmt-video="width=$w,height=$h,pixelformat=$pixfmt" \
		--stream-mmap --stream-count=1 --stream-to="$out" || { dmesg_tail; return 1; }
	ls -l "$out"
}

pick_sensor() {
	case "$1" in
		main)  echo "s5kjn1 7-0010|msm_csiphy3|msm_csid0|msm_vfe0_rdi0|/dev/video0|SGRBG10_1X10|4080x3060|pgAA" ;;
		front) echo "ov32d40 9-0010|msm_csiphy4|msm_csid1|msm_vfe1_rdi0|/dev/video3|SBGGR10_1X10|3264x2448|pBAA" ;;
		ultra) echo "ov02b1b 8-003c|msm_csiphy1|msm_csid2|msm_vfe2_rdi0|/dev/video6|Y10_1X10|1600x1200|Y10P" ;;
		*) return 1 ;;
	esac
}

run_camera() {
	local cam="$1" wh="${2:-}" out="${3:-}"
	local spec sensor csiphy csid vfe video mbus defwh pixfmt
	spec="$(pick_sensor "$cam")" || { echo "unknown camera: $cam" >&2; exit 1; }
	IFS='|' read -r sensor csiphy csid vfe video mbus defwh pixfmt <<< "$spec"
	[ -n "$wh" ] || wh="$defwh"
	[ -n "$out" ] || out="/tmp/cam-${cam}.raw"
	capture "$sensor" "$csiphy" "$csid" "$vfe" "$video" "$mbus" "${wh%x*}" "${wh#*x}" "$pixfmt" "$out"
}

need_tools
case "${1:-}" in
	topology) media-ctl -p; dmesg_tail ;;
	links) media-ctl -p | grep -E '^- entity|->|<-' | grep -iE 'cam|csiphy|csid|vfe|s5kjn1|ov32d40|ov02b1b' ;;
	main|front|ultra) cmd="$1"; shift; run_camera "$cmd" "${1:-}" "${2:-}" ;;
	capture) shift; run_camera "${1:-}" "${2:-}" "${3:-}" ;;
	*) usage; exit 1 ;;
esac
