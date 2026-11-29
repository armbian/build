# fastfetch with the Armbian penguin.
# Image: terminals with the kitty graphics protocol, local sessions only (the
# terminal reads the file). Block characters: other terminals, also over SSH.
# Own logo: a user config, a system config (desktop packages), text consoles.
fastfetch() {
	if [ -e "${XDG_CONFIG_HOME:-$HOME/.config}/fastfetch/config.jsonc" ]; then
		command fastfetch "$@"
	elif [ -z "${SSH_CONNECTION:-}" ] && { [ "${TERM:-}" = xterm-ghostty ] || [ "${TERM:-}" = xterm-kitty ] || [ "${TERM_PROGRAM:-}" = WezTerm ]; }; then
		command fastfetch --logo-type kitty-direct --logo /usr/share/armbian/fastfetch/penguin.png \
			--logo-width 32 --logo-height 18 "$@"
	elif [ -e /etc/fastfetch/config.jsonc ]; then
		command fastfetch "$@"
	else
		case "${TERM:-dumb}" in
			linux | vt* | dumb) command fastfetch "$@" ;;
			*) command fastfetch --logo-type file-raw --logo /usr/share/armbian/fastfetch/penguin.ansi \
				--logo-width 32 --logo-height 18 "$@" ;;
		esac
	fi
}
