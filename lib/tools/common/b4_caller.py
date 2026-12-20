# ‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹
#  SPDX-License-Identifier: GPL-2.0
#  Copyright (c) 2023 Ricardo Pardini <ricardo@pardini.net>
#  This file is a part of the Armbian Build Framework https://github.com/armbian/build/
# ‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹
import argparse
import logging

import b4

log: logging.Logger = logging.getLogger("b4_caller")


# Get a patch series from a mailing list archive, as 'b4 am' does.
# Returns one {"name", "body"} dict per patch, in series order. "body" is an mbox with one patch.
# Config, in 0000.patching_config.yaml:
#   b4-am:
#     - { prefix: "0666", lore: "https://lore.kernel.org/r/20230706-topic-amlogic-upstream-dt-fixes-take3-v1-0-63ed070eeab2@linaro.org" }
def get_patches_via_b4(lore_link: str) -> list[dict]:
	# b4 takes its parameters as argparse arguments.
	cmdargs = argparse.Namespace(msgid=lore_link, no_stdin=True, config={})
	b4.setup_config(cmdargs)
	config = b4.get_main_config()
	config['attestation-policy'] = "off"
	config['linkmask'] = "https://lore.kernel.org/r/%s"  # for the Link: trailer

	msgs = b4.get_pi_thread_by_msgid(b4.get_msgid(cmdargs))
	if not msgs:
		raise Exception(f"Could not get the thread of '{lore_link}'.")

	lmbx = b4.LoreMailbox()
	for msg in msgs:
		lmbx.add_message(msg)

	lser = lmbx.get_series()
	if lser is None:
		raise Exception(f"Found no patch series in '{lore_link}'.")
	if not lser.complete:
		raise Exception(f"The patch series in '{lore_link}' is not complete.")

	patches: list[dict] = []
	for msg in lser.get_am_ready(addlink=True):
		name = b4.LoreSubject(msg['Subject']).get_slug(sep='-')  # "0001-subject-of-the-patch"
		body = b'From git@z Thu Jan  1 00:00:00 1970\n'  # the mbox marker of b4
		body += b4.LoreMessage.get_msg_as_bytes(msg, headers='decode')
		patches.append({"name": name, "body": body})

	if len(patches) == 0:
		raise Exception(f"Found no patches in '{lore_link}'.")
	return patches
