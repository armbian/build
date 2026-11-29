#!/usr/bin/env python3
#
# SPDX-License-Identifier: GPL-2.0
#
# This file is a part of the Armbian Build Framework
# https://github.com/armbian/build/
#
# Keeps make from rebuilding what did not change when a git worktree is reset and re-patched.
#
# snapshot <worktree> <snapshot.json>
#   Records size, mtime and sha256 of every modified or untracked (not ignored) file:
#   exactly the files a 'git checkout -f', 'git clean' or 'git reset --hard' rewrites or deletes.
# restore <worktree> <snapshot.json>
#   For every modified or untracked file whose bytes are identical to the snapshot, puts back the
#   snapshot mtime, lower or higher. Every other file keeps the mtime it was written with ("now").
#
# Correct by construction: an mtime only comes back to a file at the same path holding the same bytes,
# which make can't tell apart from a file nobody touched. Stdlib only; run with 'python3 -I'.

import hashlib
import json
import os
import stat
import subprocess
import sys
import time


def dirty_files(worktree: str) -> list[str]:
	# -z: no quoting of unusual paths; renames don't happen here (no index changes), but take the new name anyway.
	out = subprocess.run(
		["git", "-C", worktree, "status", "--porcelain=v1", "-z", "--untracked-files=all", "--no-renames"],
		check=True, stdout=subprocess.PIPE).stdout.decode("utf-8", "surrogateescape")
	files = []
	for entry in out.split("\0"):
		if len(entry) < 4:
			continue
		status, path = entry[:2], entry[3:]
		if "D" in status:  # deleted in the worktree or the index: nothing on disk to look at
			continue
		files.append(path)
	return files


def regular_file_stat(worktree: str, path: str):
	# Symlinks and anything else that isn't a regular file are left alone.
	try:
		st = os.lstat(os.path.join(worktree, path))
	except FileNotFoundError:
		return None
	return st if stat.S_ISREG(st.st_mode) else None


def sha256_of(worktree: str, path: str) -> str:
	# sha256 runs on the CPU's SHA extensions where present (several GB/s), so reading dominates.
	# Chunked by hand: hashlib.file_digest() needs Python 3.11.
	h = hashlib.sha256()
	with open(os.path.join(worktree, path), "rb") as f:
		while chunk := f.read(1 << 20):
			h.update(chunk)
	return h.hexdigest()


def snapshot(worktree: str, snapshot_file: str) -> None:
	t0 = time.monotonic()
	entries = {}
	for path in dirty_files(worktree):
		st = regular_file_stat(worktree, path)
		if st is None:
			continue
		entries[path] = [st.st_size, st.st_mtime_ns, sha256_of(worktree, path)]
	tmp = f"{snapshot_file}.tmp"
	with open(tmp, "w") as f:
		json.dump({"worktree": os.path.realpath(worktree), "files": entries}, f)
	os.replace(tmp, snapshot_file)
	total_bytes = sum(e[0] for e in entries.values())
	print(f"snapshot: {len(entries)} files, {total_bytes / 1e6:.1f} MB, {time.monotonic() - t0:.2f}s")


def restore(worktree: str, snapshot_file: str) -> None:
	t0 = time.monotonic()
	with open(snapshot_file) as f:
		snap = json.load(f)
	if snap.get("worktree") != os.path.realpath(worktree):
		raise SystemExit(f"snapshot is for '{snap.get('worktree')}', not '{os.path.realpath(worktree)}'")
	files = snap["files"]
	restored, changed, new = 0, [], []
	for path in dirty_files(worktree):
		st = regular_file_stat(worktree, path)
		if st is None:
			continue
		old = files.get(path)
		if old is None:
			new.append(path)
			continue
		old_size, old_mtime_ns, old_sha256 = old
		if st.st_size == old_size and sha256_of(worktree, path) == old_sha256:
			if st.st_mtime_ns != old_mtime_ns:
				os.utime(os.path.join(worktree, path), ns=(old_mtime_ns, old_mtime_ns), follow_symlinks=False)
			restored += 1
		else:
			changed.append(path)
	print(f"restore: {restored} unchanged files got their mtime back; {len(changed)} changed, {len(new)} new; {time.monotonic() - t0:.2f}s")
	# Files back to their git content (eg, a patch dropped) aren't dirty anymore; they keep "now", rightly.
	for path in changed:
		print(f"changed: {path}")
	for path in new:
		print(f"new: {path}")


def main() -> None:
	if len(sys.argv) != 4 or sys.argv[1] not in ("snapshot", "restore"):
		raise SystemExit(f"usage: {sys.argv[0]} snapshot|restore <worktree> <snapshot.json>")
	action, worktree, snapshot_file = sys.argv[1:]
	if action == "snapshot":
		snapshot(worktree, snapshot_file)
	else:
		restore(worktree, snapshot_file)


if __name__ == "__main__":
	main()
