# @description Installs `armbian-agent-skills` from the Armbian APT repository: Armbian skills for AI agents (Claude Code, OpenCode). About 170 KB, 650 KB installed. An agent that the user installs later uses them at once.

# The Armbian repository is enabled in this hook only, not at the image stage before it.
function post_armbian_repo_customize_image__install_armbian_agent_skills() {
	[[ "${PACKAGE_LIST_RM}" == *armbian-agent-skills* ]] && return 0
	declare candidate
	candidate=$(LC_ALL=C chroot "${SDCARD}" apt-cache policy armbian-agent-skills 2> /dev/null | sed -n 's/^ *Candidate: //p')
	if [[ -z "${candidate}" || "${candidate}" == "(none)" ]]; then
		display_alert "armbian-agent-skills" "not in the repository for ${RELEASE}/${ARCH}" "info"
		return 0
	fi
	chroot_sdcard_apt_get_install armbian-agent-skills
}
