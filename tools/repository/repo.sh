#!/usr/bin/env bash

# Global variables
DRY_RUN=false              # Full dry-run: don't make any repository changes
KEEP_SOURCES=true          # Keep source packages when adding to repo (don't delete)
FORCE_ADD=false            # Force re-adding packages even if they already exist in repo
FORCE_PUBLISH=true         # Force publishing even when no packages to add
GPG_PARAMS=()              # Global GPG parameters array (set by get_gpg_signing_params)
KEEP_MULTIPLE_VERSIONS=true # Keep several versions of kernel, dtb and headers packages
KERNEL_VERSIONS_TO_KEEP="${KERNEL_VERSIONS_TO_KEEP:-10}" # How many: the newest ones (-K or environment)

# Log message to syslog (view with: journalctl -t repo-management -f)
log() {
    logger -t repo-management "$*"
}

# Execute aptly command, exit on failure (unless dry-run)
run_aptly() {
    if [[ "$DRY_RUN" == true ]]; then
        log "[DRY-RUN] Would execute: aptly $*"
        return 0
    fi

    # Run aptly and send its output to syslog, but preserve the real exit code.
    # Do NOT let callers pipe this into `logger`: on the left of a pipe run_aptly
    # runs in a subshell, so `exit 1` only leaves that subshell and the pipeline
    # status is logger's (0) -- aptly failures would be silently ignored and the
    # repo could publish stale/missing snapshots. Capturing here keeps them fatal.
    local aptly_output aptly_rc
    aptly_output="$(aptly "$@" 2>&1)"
    aptly_rc=$?
    [[ -n "$aptly_output" ]] && printf '%s\n' "$aptly_output" | logger -t repo-management
    if [[ $aptly_rc -ne 0 ]]; then
        log "ERROR: aptly $* failed with exit code $aptly_rc"
        exit 1
    fi
}

# Drop published repositories for unsupported releases
# Arguments:
#   $1 - "all" to drop all, otherwise only drops unsupported ones
drop_unsupported_releases() {
	local supported_releases=()
	local published_repos=()
	local repos_to_drop=()

	# Determine which releases should be kept
	if [[ "$1" == "all" ]]; then
		log "Cleanup: dropping all published repositories"
		supported_releases=()
	else
		log "Cleanup: dropping unsupported releases"
		# Same release list publishing() uses: eos releases stay published. The old
		# `grep -rw <files>` had no pattern, so grep took the first file as the
		# pattern, matched nothing, and unpublished every release on each update.
		supported_releases=($(grep -l . config/distributions/*/support | cut -d"/" -f3))
	fi

	# Get currently published repositories
	published_repos=($(aptly publish list -config="${CONFIG}" --raw | sed "s/. //g"))

	# Find repos to drop (published but not supported)
	for repo in "${published_repos[@]}"; do
		local should_keep=false
		for supported in "${supported_releases[@]}"; do
			[[ "$repo" == "$supported" ]] && { should_keep=true; break; }
		done
		[[ "$should_keep" == false ]] && repos_to_drop+=("$repo")
	done

	# Drop the identified repositories
	for repo in "${repos_to_drop[@]}"; do
		run_aptly publish drop -config="${CONFIG}" "${repo}"
	done
}
# Display contents of all repositories
showall() {
	echo "Displaying common repository contents"
	aptly repo show -with-packages -config="${CONFIG}" common 2>/dev/null | tail -n +7

	local releases_to_show=("${DISTROS[@]}")
	if [[ ${#DISTROS[@]} -eq 0 ]]; then
		releases_to_show=($(aptly repo list -config="${CONFIG}" -raw 2>/dev/null | awk '{print $NF}' | grep -E '^.+-(utils|desktop)$' | sed -E 's/-(utils|desktop)$//' | sort -u))
	fi

	for release in "${releases_to_show[@]}"; do
		if aptly repo show -config="${CONFIG}" "${release}-utils" &>/dev/null; then
			echo "Displaying repository contents for $release-utils"
			aptly repo show -with-packages -config="${CONFIG}" "${release}-utils" | tail -n +7
		fi

		if aptly repo show -config="${CONFIG}" "${release}-desktop" &>/dev/null; then
			echo "Displaying repository contents for $release-desktop"
			aptly repo show -with-packages -config="${CONFIG}" "${release}-desktop" | tail -n +7
		fi
	done
}


# Add .deb packages to repository component
# Packages that keep several versions in one component: kernel, dtb and
# headers, so a user can boot an earlier kernel.
# Arguments:
#   $1 - Package name
keeps_multiple_versions() {
	[[ "$KEEP_MULTIPLE_VERSIONS" == true ]] || return 1
	[[ "$1" =~ ^linux-image- || "$1" =~ ^linux-dtb- || "$1" =~ ^linux-headers- ]]
}

# Remove older versions of each name and architecture in a component, in
# Debian version order. Keep the newest one, or the newest
# KERNEL_VERSIONS_TO_KEEP for kernel, dtb and headers packages.
# Arguments:
#   $1 - Component name (e.g., "common", "jammy-utils")
remove_older_versions() {
	local component="$1"
	local -A versions=()
	local line name version arch key
	while IFS= read -r line; do
		line="${line#"${line%%[![:space:]]*}"}"
		line="${line%"${line##*[![:space:]]}"}"
		[[ -z "$line" ]] && continue
		# name_version_arch: Debian names and versions have no underscore
		arch="${line##*_}"
		name="${line%%_*}"
		version="${line#*_}"
		version="${version%_*}"
		[[ -z "$name" || -z "$version" || -z "$arch" ]] && continue
		key="${name}|${arch}"
		versions[$key]+="${version}"$'\n'
	done < <(aptly repo show -with-packages -config="${CONFIG}" "$component" 2>/dev/null | tail -n +7)

	local keep old
	local -a to_remove=()
	for key in "${!versions[@]}"; do
		# One version: nothing to remove (most packages; saves a sort per package)
		[[ "${versions[$key]}" == *$'\n'*$'\n'* ]] || continue
		IFS='|' read -r name arch <<< "$key"
		keep=1
		keeps_multiple_versions "$name" && keep="$KERNEL_VERSIONS_TO_KEEP"
		# Newest first, in Debian order; everything after the first $keep goes
		while IFS= read -r old; do
			[[ -z "$old" ]] && continue
			echo "[-] REMOVE older: ${name}_${old}_${arch}"
			log "Removing older ${name}_${old}_${arch} from $component (keep $keep)"
			to_remove+=("${name}_${old}_${arch}")
		done < <(printf '%s' "${versions[$key]}" | sort -u | sort_debian_versions | tail -n "+$((keep + 1))")
	done

	# Batches of 500 keep the command line short
	local i
	for ((i = 0; i < ${#to_remove[@]}; i += 500)); do
		run_aptly repo remove -config="${CONFIG}" "${component}" "${to_remove[@]:i:500}"
	done
}

# Sort versions from stdin, newest first, in Debian version order
sort_debian_versions() {
	local -a list=()
	local v i j
	mapfile -t list
	# Insertion sort with dpkg: a component holds few versions of one package
	for ((i = 1; i < ${#list[@]}; i++)); do
		v="${list[i]}"
		j=$((i - 1))
		while ((j >= 0)) && dpkg --compare-versions "$v" gt "${list[j]}"; do
			list[j + 1]="${list[j]}"
			j=$((j - 1))
		done
		list[j + 1]="$v"
	done
	((${#list[@]})) && printf '%s\n' "${list[@]}"
	return 0
}

# Arguments:
#   $1 - Component name (e.g., "common", "jammy-utils")
#   $2 - Subdirectory path (e.g., "", "/extra/jammy-utils")
#   $3 - Description (unused)
#   $4 - Base input folder containing packages
adding_packages() {
	local component="$1"
	local subdir="$2"
	local input_folder="$4"
	local package_dir="${input_folder}${subdir}"

	# Check if any .deb files exist in the directory
	if ! find "$package_dir" -maxdepth 1 -type f -name "*.deb" 2> /dev/null | grep -q .; then
		return 0
	fi

	# Get list of packages already in repo for deduplication check
	# Use associative array for O(1) lookup performance
	# repo_versions: name|arch -> its versions, one per line
	local -A repo_packages_map repo_versions
	if [[ "$FORCE_ADD" != true ]]; then
		log "Building package list from $component for deduplication check..."
		# Read aptly output line by line and parse properly
		# aptly output format: "  name_version_arch" (has leading spaces)
		while IFS= read -r line; do
			[[ -z "$line" ]] && continue
			# Trim leading/trailing whitespace from line
			line="${line#"${line%%[![:space:]]*}"}"
			line="${line%"${line##*[![:space:]]}"}"
			[[ -z "$line" ]] && continue
			# aptly repo show -with-packages outputs packages as: name_version_arch
			# Split by underscore to get name, version, arch
			# But version can contain underscores (e.g., 25.11.0-trunk.502), so we need to be careful
			# Format: name_version_arch where arch is last field, version is everything before arch after name
			local name version arch
			# Get architecture (last field after last underscore)
			arch="${line##*_}"
			# Remove architecture from line to get name_version
			local temp="${line%_*}"
			# Get package name (first field before first underscore)
			name="${temp%%_*}"
			# Get version (everything between first and last underscore)
			version="${temp#*_}"
			[[ -z "$name" || -z "$version" || -z "$arch" ]] && continue
			repo_packages_map["${name}|${version}|${arch}"]=1
			repo_versions["${name}|${arch}"]+="${version}"$'\n'
		done < <(aptly repo show -with-packages -config="${CONFIG}" "$component" 2>/dev/null | tail -n +7)
		log "Built lookup map with ${#repo_packages_map[@]} unique packages in $component"
	fi

	# Process each .deb file. Collect the removals and additions: one aptly
	# call per batch, not per file (each call opens the database).
	local -a to_remove=() to_add=()
	local -A pending_add=() # name|version|arch -> index in to_add
	local add_n=0
	for deb_file in "${package_dir}"/*.deb; do
		local deb_name="" deb_version="" deb_arch="" field value
		while IFS=': ' read -r field value; do
			case "$field" in
				Package) deb_name="$value" ;;
				Version) deb_version="$value" ;;
				Architecture) deb_arch="$value" ;;
			esac
		done < <(dpkg-deb -f "$deb_file" Package Version Architecture 2>/dev/null)

		# Create full identifier using pipe as separator (won't appear in package names)
		local deb_key="${deb_name}|${deb_version}|${deb_arch}"
		local deb_display="${deb_name}_${deb_version}_${deb_arch}"

		# Skip if exact package (name+version+arch) already exists in repo (unless FORCE_ADD is true)
		if [[ "$FORCE_ADD" != true && -n "${repo_packages_map[$deb_key]}" ]]; then
			echo "[-] SKIP: $deb_display"
			continue
		fi

		# If package with same name+arch but different version exists in repo, remove it first
		# This prevents "file already exists and is different" errors during publish
		# Kernel, dtb and headers keep several versions (remove_older_versions trims them)
		local skip_downgrade=false existing_version
		if [[ "$FORCE_ADD" != true ]] && ! keeps_multiple_versions "$deb_name"; then
			local kept=""
			while IFS= read -r existing_version; do
				[[ -z "$existing_version" ]] && continue
				# Only replace when the incoming .deb is strictly newer. Removing an
				# existing NEWER version to add an older one would silently downgrade
				# the published repo (apt clients would see a downgrade); guard against it.
				if dpkg --compare-versions "$deb_version" gt "$existing_version"; then
					log "Removing old version ${deb_name}_${existing_version}_${deb_arch} before adding newer ${deb_version}"
					local old_key="${deb_name}|${existing_version}|${deb_arch}"
					if [[ -n "${pending_add[$old_key]}" ]]; then
						# Not in aptly yet: an earlier file of this batch
						unset "to_add[${pending_add[$old_key]}]"
						unset "pending_add[$old_key]"
					else
						to_remove+=("${deb_name}_${existing_version}_${deb_arch}")
					fi
					unset "repo_packages_map[$old_key]"
				else
					log "Skipping downgrade: repo already has newer ${deb_name}_${existing_version}_${deb_arch} (incoming ${deb_version})"
					skip_downgrade=true
					kept+="${existing_version}"$'\n'
				fi
			done <<< "${repo_versions["${deb_name}|${deb_arch}"]}"
			repo_versions["${deb_name}|${deb_arch}"]="$kept"
		fi

		# Do not publish a downgrade: repo holds a newer version of this package
		if [[ "$skip_downgrade" == true ]]; then
			echo "[-] SKIP (downgrade): $deb_display"
			continue
		fi

		# Repack BSP packages if last-known-good kernel map exists
		# This prevents upgrading to kernels that may break the board
		if [[ -f userpatches/last-known-good-kernel-pkg.map ]]; then
			# Read kernel pinning mappings from file
			while IFS='|' read -r board branch linux_family last_kernel; do
				if [[ "${deb_name}" == "armbian-bsp-cli-${board}-${branch}" ]]; then
					echo "Setting last kernel upgrade for $board to linux-image-$branch-$board=${last_kernel}"

					# Extract, modify control file, and repackage
					local tempdir
					tempdir=$(mktemp -d)
					dpkg-deb -R "$deb_file" "$tempdir"
					sed -i '/^Replaces:/ s/$/, linux-image-'$branch'-'$linux_family' (>> '$last_kernel'), linux-dtb-'$branch'-'$linux_family' (>> '$last_kernel')/' "$tempdir/DEBIAN/control"
					dpkg-deb -b "$tempdir" "${deb_file}" >/dev/null
					rm -rf "$tempdir"
				fi
			done < userpatches/last-known-good-kernel-pkg.map
		fi

		echo "[+] ADD: $deb_display"
		pending_add["$deb_key"]=$add_n
		to_add[add_n++]="$deb_file"
		# Record it: a newer version later in this batch must replace it, and
		# an older one must be skipped as a downgrade.
		repo_packages_map["$deb_key"]=1
		repo_versions["${deb_name}|${deb_arch}"]+="${deb_version}"$'\n'
	done

	# Determine whether to remove source files after adding to repo
	# KEEP_SOURCES mode preserves source packages
	# DRY_RUN mode also preserves sources (and skips all repo modifications)
	local remove_flag="-remove-files"
	if [[ "$KEEP_SOURCES" == true ]] || [[ "$DRY_RUN" == true ]]; then
		remove_flag=""
	fi

	# Batches of 500 keep the command line short
	local i
	to_add=("${to_add[@]}")
	for ((i = 0; i < ${#to_remove[@]}; i += 500)); do
		run_aptly repo remove -config="${CONFIG}" "${component}" "${to_remove[@]:i:500}"
	done
	log "Adding ${#to_add[@]} packages to $component"
	for ((i = 0; i < ${#to_add[@]}; i += 500)); do
		run_aptly repo add $remove_flag -force-replace -config="${CONFIG}" "${component}" "${to_add[@]:i:500}"
	done

	# Keep only the newest version of each package (also removes older
	# versions that earlier runs left in the repository).
	remove_older_versions "$component"
}


# Process a single release: create repos, publish, and sign
# Arguments:
#   $1 - Release name (e.g., "jammy", "noble")
#   $2 - Input folder containing packages
#   $3 - Output folder for published repository
#   $4 - GPG password for signing
#   $5 - Support status from config/distributions/<release>/support
process_release() {
	local release="$1"
	local input_folder="$2"
	local output_folder="$3"
	local gpg_password="$4"
	local support="${5:-}"

	log "Processing release: $release"

	# An end-of-support (eos) release is published again, but gets no new packages:
	# main comes from its own snapshot, utils and desktop keep their snapshots.
	local main_snapshot="${COMMON_SNAPSHOT:?}"
	# Not "snapshot show": it fails when the source snapshot is dropped.
	local main_frozen="" snapshot_list
	if ! snapshot_list=$(aptly snapshot list -config="${CONFIG}" -raw); then
		log "ERROR: cannot list snapshots"
		return 1
	fi
	awk '{print $(NF)}' <<< "$snapshot_list" | grep -qx "${release}-main" && main_frozen=1
	if [[ "$support" == eos ]]; then
		main_snapshot="${release}-main"
		if [[ -z "$main_frozen" ]]; then
			# First run as eos: keep the main that the release publishes now.
			local published published_main
			if ! published=$(aptly publish list -config="${CONFIG}" -raw); then
				log "ERROR: cannot list published releases"
				return 1
			fi
			if ! awk '{print $NF}' <<< "$published" | grep -qx "${release}"; then
				log "Release $release is eos and not published: skipping"
				return 0
			fi
			if ! published_main=$(aptly publish show -config="${CONFIG}" "${release}"); then
				log "ERROR: cannot show the publish of $release"
				return 1
			fi
			published_main=$(awk '$1 == "main:" {print $2}' <<< "$published_main")
			if [[ -z "$published_main" ]]; then
				log "ERROR: published $release has no main component"
				return 1
			fi
			log "Freezing main of $release from ${published_main}"
			run_aptly -config="${CONFIG}" snapshot merge "$main_snapshot" "$published_main"
		fi
	fi

	# Create release-specific repositories if they don't exist
	if [[ -z $(aptly repo list -config="${CONFIG}" -raw | awk '{print $(NF)}' | grep "${release}-utils") ]]; then
		run_aptly repo create -config="${CONFIG}" -component="${release}-utils" -distribution="${release}" -comment="Armbian ${release}-utils repository" "${release}-utils"
	fi
	if [[ -z $(aptly repo list -config="${CONFIG}" -raw | awk '{print $(NF)}' | grep "${release}-desktop") ]]; then
		run_aptly repo create -config="${CONFIG}" -component="${release}-desktop" -distribution="${release}" -comment="Armbian ${release}-desktop repository" "${release}-desktop"
	fi

	# Run db cleanup before adding packages to avoid "file already exists and is different" errors
	# This removes unreferenced packages from previous runs that may have the same filename
	log "Running database cleanup before adding release packages"
	run_aptly db cleanup -config="${CONFIG}"

	# Add packages ONLY from release-specific extra folders
	if [[ "$support" != eos ]]; then
		adding_packages "${release}-utils" "/extra/${release}-utils" "release utils" "$input_folder"
		adding_packages "${release}-desktop" "/extra/${release}-desktop" "release desktop" "$input_folder"
	fi

	# Run db cleanup again after adding packages to remove any old package files
	# This is critical after removing old versions of packages to prevent
	# "file already exists and is different" errors during publish
	log "Running database cleanup after adding packages"
	run_aptly db cleanup -config="${CONFIG}"

	# Check if we have any packages to publish
	# Get package counts in each repo
	local utils_count desktop_count
	# The command substitution is a pipeline ending in awk, which exits 0 even when
	# grep matches nothing, so a `|| ..="0"` fallback would be dead code; default at
	# expansion so an empty result becomes 0 for the numeric comparisons below.
	utils_count=$(aptly repo show -config="${CONFIG}" "${release}-utils" 2>/dev/null | grep "Number of packages" | awk '{print $4}')
	desktop_count=$(aptly repo show -config="${CONFIG}" "${release}-desktop" 2>/dev/null | grep "Number of packages" | awk '{print $4}')
	utils_count="${utils_count:-0}"
	desktop_count="${desktop_count:-0}"

	log "Package counts for $release: utils=$utils_count, desktop=$desktop_count"

	# Always publish - even if no release-specific packages, we still need to publish common/main
	# Check if this release was previously published for logging
	if [[ "$utils_count" -eq 0 && "$desktop_count" -eq 0 && "$FORCE_PUBLISH" != true ]]; then
		if ! aptly publish list -config="${CONFIG}" --raw 2>/dev/null | awk '{print $NF}' | grep -qx "${release}"; then
			log "No release-specific packages for $release. Publishing common/main component only."
		else
			log "No new packages but $release was previously published. Will publish with common only."
		fi
	fi

	if [[ "$FORCE_PUBLISH" == true ]]; then
		log "Force publish enabled: will publish even with no packages"
	fi

	# Drop the existing publish first: aptly refuses to drop a snapshot that is still
	# referenced by a publish, so unpublish before recreating the snapshots below.
	if aptly publish list -config="${CONFIG}" --raw 2>/dev/null | awk '{print $NF}' | grep -qx "${release}"; then
		log "Dropping existing publish for $release"
		run_aptly publish drop -config="${CONFIG}" "${release}"
	fi

	# Supported again: drop the frozen main, so a later eos run freezes the main of that time.
	if [[ "$support" != eos && -n "$main_frozen" ]]; then
		log "Dropping frozen main of $release"
		run_aptly -config="${CONFIG}" snapshot drop "${release}-main"
	fi

	# Always drop and recreate snapshots for fresh publish
	# This ensures that even empty repos are properly published
	# An eos release keeps its snapshots: they are created below only when missing.
	local utils_snapshot_exists="" desktop_snapshot_exists=""
	local snapshots
	snapshots=$(aptly snapshot list -config="${CONFIG}" -raw | awk '{print $(NF)}')
	grep -qx "${release}-utils" <<< "$snapshots" && utils_snapshot_exists=1
	grep -qx "${release}-desktop" <<< "$snapshots" && desktop_snapshot_exists=1
	if [[ "$support" != eos && -n "$utils_snapshot_exists" ]]; then
		log "Dropping existing ${release}-utils snapshot"
		run_aptly -config="${CONFIG}" snapshot drop "${release}-utils"
		utils_snapshot_exists=""
	fi
	if [[ "$support" != eos && -n "$desktop_snapshot_exists" ]]; then
		log "Dropping existing ${release}-desktop snapshot"
		run_aptly -config="${CONFIG}" snapshot drop "${release}-desktop"
		desktop_snapshot_exists=""
	fi

	# Create snapshots for all repos (even empty ones) to ensure they're included in publish
	local components_to_publish=()
	local snapshots_to_publish=()

	# Add common/main component
	components_to_publish=("main")
	snapshots_to_publish=("${main_snapshot}")

	# Always create utils snapshot and include in publish (even if empty)
	if [[ -z "$utils_snapshot_exists" ]]; then
		log "Creating ${release}-utils snapshot (packages: $utils_count)"
		run_aptly -config="${CONFIG}" snapshot create "${release}-utils" from repo "${release}-utils"
	fi
	components_to_publish+=("${release}-utils")
	snapshots_to_publish+=("${release}-utils")

	# Always create desktop snapshot and include in publish (even if empty)
	if [[ -z "$desktop_snapshot_exists" ]]; then
		log "Creating ${release}-desktop snapshot (packages: $desktop_count)"
		run_aptly -config="${CONFIG}" snapshot create "${release}-desktop" from repo "${release}-desktop"
	fi
	components_to_publish+=("${release}-desktop")
	snapshots_to_publish+=("${release}-desktop")

	log "Publishing $release with components: ${components_to_publish[*]}"

	# Publish - include common snapshot for main component
	log "Publishing $release"

	# Build publish command with only components that have packages
	local component_list=$(IFS=,; echo "${components_to_publish[*]}")
	local snapshot_list="${snapshots_to_publish[*]}"

	log "Publishing with components: $component_list"
	log "Publishing with snapshots: $snapshot_list"

	# Skip publishing if no components to publish (shouldn't happen, but safety check)
	if [[ ${#components_to_publish[@]} -eq 0 ]]; then
		log "WARNING: No components to publish for $release"
		return 0
	fi

	# Acquire-By-Hash: clients fetch indexes by hash, so caches cannot serve stale ones
	run_aptly publish \
		-skip-signing \
		-skip-contents \
		-acquire-by-hash \
		-architectures="armhf,arm64,amd64,riscv64,i386,loong64,all" \
		-passphrase="${gpg_password}" \
		-origin="Armbian" \
		-label="Armbian" \
		-config="${CONFIG}" \
		-component="$component_list" \
		-distribution="${release}" snapshot $snapshot_list

	# Sign Release files for this release
	# This includes:
	# 1. Top-level Release file (dists/{release}/Release)
	# 2. Component-level Release files (dists/{release}/{component}/Release)
	log "Starting signing process for $release"
	local release_pub_dir="${output_folder}/public/dists/${release}"

	if ! get_gpg_signing_params "$gpg_password"; then
		return 1
	fi

	# First, create component-level Release files by copying from binary-amd64 Release
	# This is needed because aptly only creates Release files in binary-* subdirs
	for component in main ${release}-utils ${release}-desktop; do
		local component_dir="${release_pub_dir}/${component}"
		if [[ -d "$component_dir" ]]; then
			local source_release="${component_dir}/binary-amd64/Release"
			local target_release="${component_dir}/Release"

			if [[ -f "$source_release" && ! -f "$target_release" ]]; then
				log "Creating component Release file: ${target_release}"
				cp "$source_release" "$target_release"
			fi
		fi
	done

	# Sign all Release files (both top-level and component-level). Skip binary-*
	# subdirectories. Read from a process substitution (not a `find | while` pipe)
	# so the loop runs in this shell and its failure count survives, and fail the
	# release if any signature could not be produced -- otherwise a keyring/gpg
	# problem would publish an unsigned repository while reporting success.
	local sign_failures=0
	while IFS= read -r release_file; do
		if [[ "$release_file" =~ /binary-[^/]+/Release$ ]]; then
			continue
		fi

		log "Signing: ${release_file}"
		local sign_dir="$(dirname "$release_file")"

		# Sign with InRelease (clear-sign) - capture output for logging
		if gpg "${GPG_PARAMS[@]}" --clear-sign -o "${sign_dir}/InRelease" "$release_file" 2>&1; then
			log "Created InRelease for: ${release_file}"
			# Sign with Release.gpg (detach-sign)
			if gpg "${GPG_PARAMS[@]}" --detach-sign -o "${sign_dir}/Release.gpg" "$release_file" 2>&1; then
				log "Successfully signed: ${release_file}"
			else
				log "ERROR: Failed to create Release.gpg for: ${release_file}"
				sign_failures=$((sign_failures + 1))
			fi
		else
			log "ERROR: Failed to create InRelease for: ${release_file}"
			sign_failures=$((sign_failures + 1))
		fi
	done < <(find "${release_pub_dir}" -type f -name "Release")

	if [[ "$sign_failures" -gt 0 ]]; then
		log "ERROR: ${sign_failures} Release file(s) failed to sign for $release"
		return 1
	fi

	log "Completed processing release: $release"
}

# Build common component, process all releases, and finalize repository
# Arguments:
#   $1 - Input folder containing packages
#   $2 - Output folder for published repository
#   $3 - Command name (unused)
#   $4 - GPG password for signing
#   $5 - Comma-separated list of releases (unused, determined from config)
publishing() {
	# Build common repo - this repository contains packages that are the same in all releases
	if [[ -z $(aptly repo list -config="${CONFIG}" -raw | awk '{print $(NF)}' | grep common) ]]; then
		run_aptly repo create -config="${CONFIG}" -distribution="common" -component="main" -comment="Armbian common packages" "common"
	fi

	# Run db cleanup before adding packages to avoid "file already exists and is different" errors
	# This removes unreferenced packages from previous runs that may have the same filename
	log "Running database cleanup before adding common packages"
	run_aptly db cleanup -config="${CONFIG}"

	# Add packages from main folder
	adding_packages "common" "" "main" "$1"

	# Run db cleanup after adding packages to remove any old package files
	# This is critical after removing old versions of packages to prevent
	# "file already exists and is different" errors during publish
	log "Running database cleanup after adding common packages"
	run_aptly db cleanup -config="${CONFIG}"

	# Snapshot common under a name unique to this run. The previous common snapshot
	# is still referenced by every supported release that is published, and aptly
	# refuses to drop a published snapshot, so it cannot be dropped and recreated
	# here. Each release is switched to the new snapshot by process_release, and
	# the old ones are dropped once no publish references them any more.
	declare -g COMMON_SNAPSHOT
	COMMON_SNAPSHOT="common-$(date -u +%Y%m%d%H%M%S)-$$"
	log "Creating common snapshot ${COMMON_SNAPSHOT}"
	run_aptly -config="${CONFIG}" snapshot create "${COMMON_SNAPSHOT}" from repo "common"

	# All releases with a support status. An eos release is published with its frozen packages.
	local distributions=($(grep -l . config/distributions/*/support | cut -d"/" -f3))

	# Process releases sequentially
	log "Processing ${#distributions[@]} releases sequentially"
	for release in "${distributions[@]}"; do
		# Stop before finalization: a failed release (e.g. signing) must not end in a
		# written public/control and a successful exit.
		if ! process_release "$release" "$1" "$2" "$4" "$(< "config/distributions/${release}/support")"; then
			log "ERROR: processing release $release failed, aborting"
			exit 1
		fi
	done

	# Drop common snapshots from earlier runs (including the old fixed-name "common")
	# now that every supported release publishes ${COMMON_SNAPSHOT}. -force: a frozen
	# eos main is made from one of them; aptly still refuses a published snapshot.
	# Not fatal: a snapshot still referenced by some publish is kept and retried next run.
	local old_snapshot
	for old_snapshot in $(aptly snapshot list -config="${CONFIG}" -raw | awk '{print $(NF)}' | grep -E '^common(-[0-9]+-[0-9]+)?$'); do
		[[ "$old_snapshot" == "$COMMON_SNAPSHOT" ]] && continue
		if [[ "$DRY_RUN" == true ]]; then
			log "[DRY-RUN] Would drop old common snapshot ${old_snapshot}"
		elif aptly -config="${CONFIG}" snapshot drop -force "$old_snapshot" > /dev/null 2>&1; then
			log "Dropped old common snapshot ${old_snapshot}"
		else
			log "WARNING: could not drop old common snapshot ${old_snapshot} (still published?)"
		fi
	done

	# Cleanup database
	run_aptly db cleanup -config="${CONFIG}"

	# Copy GPG key to repository
	mkdir -p "${2}"/public/
	# Remove existing key file if it exists to avoid permission issues
	rm -f "${2}"/public/armbian.key
	cp config/armbian.key "${2}"/public/

	# Write repository sync control file
	date +%s > ${2}/public/control

	# Display repository contents
	showall
}


# Resolve GPG keys and build signing parameters
# Sets global GPG_PARAMS array
# Arguments:
#   $1 - GPG password (optional; used for passphrase-protected keys, fed to gpg
#        via a mode-0600 --passphrase-file so it never appears in the process table)
# Returns:
#   0 on success, 1 if no keys found
get_gpg_signing_params() {
	local gpg_password="${1:-}"
	local gpg_keys=()

	# Get GPG keys from environment or use defaults
	if [[ -n "$GPG_KEY" ]]; then
		gpg_keys=("$GPG_KEY")
	else
		gpg_keys=("DF00FAF1C577104B50BF1D0093D6889F9F0E78D5" "8CFA83D13EB2181EEF5843E41EB30FAF236099FE")
	fi

	GPG_PARAMS=("--yes" "--armor")
	# If a passphrase was supplied, feed it to gpg non-interactively (keys may be
	# protected). Without this the -p/--password option was silently ignored.
	if [[ -n "$gpg_password" ]]; then
		# Pass the passphrase via a mode-0600 file, not on the command line:
		# --passphrase "$gpg_password" would be world-readable in `ps`/proc.
		local passfile="${TempDir}/gpg-passphrase"
		( umask 077; printf '%s' "$gpg_password" > "$passfile" )
		GPG_PARAMS+=("--pinentry-mode" "loopback" "--passphrase-file" "$passfile")
	fi
	local keys_found=0

	# Add all available keys to GPG parameters
	for gpg_key in "${gpg_keys[@]}"; do
		local actual_key=""
		if gpg --list-secret-keys "$gpg_key" >/dev/null 2>&1; then
			actual_key="$gpg_key"
		else
			# Try to find by email or partial match
			actual_key=$(gpg --list-secret-keys --keyid-format LONG 2>/dev/null | grep -B1 "$gpg_key" | grep "sec" | awk '{print $2}' | cut -d'/' -f2 || echo "")
		fi

		if [[ -n "$actual_key" ]]; then
			GPG_PARAMS+=("-u" "$actual_key")
			log "Adding GPG key for signing: $actual_key (requested: $gpg_key)"
			((keys_found++))
		else
			log "WARNING: GPG key $gpg_key not found in keyring"
		fi
	done

	if [[ $keys_found -eq 0 ]]; then
		log "ERROR: No GPG keys found in keyring"
		log "Available keys:"
		gpg --list-secret-keys --keyid-format LONG 2>&1 | logger -t repo-management
		return 1
	fi

	log "Using $keys_found GPG key(s) for signing"
	return 0
}

# Sign Release files with GPG (creates InRelease and Release.gpg)
# Arguments:
#   $1 - Output folder path containing published repository
signing() {
	local output_folder="$1"

	if ! get_gpg_signing_params; then
		return 1
	fi

	# Sign top-level Release files for each distribution
	find "$output_folder/public/dists" -maxdepth 2 -type f -name Release | while read -r release_file; do
		local rel_path="${release_file#"$output_folder"/public/dists/}"
		local slash_count=$(echo "$rel_path" | tr -cd '/' | wc -c)

		if [[ $slash_count -eq 1 ]]; then
			local distro_path
			distro_path="$(dirname "$release_file")"
			log "Signing release at: $distro_path"
			gpg "${GPG_PARAMS[@]}" --clear-sign -o "$distro_path/InRelease" "$release_file"
			gpg "${GPG_PARAMS[@]}" --detach-sign -o "$distro_path/Release.gpg" "$release_file"
		fi
	done
}


# Main command dispatcher
# Arguments:
#   $1 - Input folder containing packages
#   $2 - Output folder for published repository
#   $3 - Command to execute (serve, html, delete, show, unique, update)
#   $4 - GPG password for signing
#   $5 - Comma-separated list of releases
#   $6 - List of packages to delete (used by delete command)
repo-manipulate() {
	# Read comma-delimited distros into array
	IFS=', ' read -r -a DISTROS <<< "$5"

	case "$3" in

		serve)
		# Serve the published repository
		# Since aptly serve requires published repos in its database, and we use
		# direct file publishing, we'll use Python's HTTP server instead
		local serve_ip=$(ip -f inet addr | grep -Po 'inet \K[\d.]+' | grep -v 127.0.0.1 | head -1)
		if [[ -z "$serve_ip" ]]; then
			log "WARNING: No external IP found, using 0.0.0.0"
			serve_ip="0.0.0.0"
		fi
		local serve_port="${SERVE_PORT:-8080}"

		if [[ ! -d "$output/public" ]]; then
			log "ERROR: No published repository found at $output/public"
			log "Please run 'update' command first to create the repository"
			return 1
		fi

		log "Starting HTTP server on ${serve_ip}:${serve_port}"
		log "Serving from: $output/public"
		log "Press Ctrl+C to stop"
		log ""
		log "Repository URL: http://${serve_ip}:${serve_port}"
		log ""

		# Change to public directory and start HTTP server
		cd "$output/public" || return 1
		if ! command -v python3 &> /dev/null; then
			log "ERROR: python3 not found. Install python3 to use serve command."
			return 1
		fi
		python3 -m http.server "${serve_port}" --bind "${serve_ip}"
		return 0
	;;

	html)
		cat tools/repository/header.html
		for release in "${DISTROS[@]}"; do
		echo "<thead><tr><td colspan=3><h2>$release</h2></tr><tr><th>Main</th><th>Utils</th><th>Desktop</th></tr></thead>"
		echo "<tbody><tr><td width=33% valign=top>"
		aptly repo show -with-packages -config="${CONFIG}" "${release}-utils" | tail -n +7 | sed 's/.*/&<br>/'
		echo "</td><td width=33% valign=top>"
		aptly repo show -with-packages -config="${CONFIG}" "${release}-desktop" | tail -n +7 | sed 's/.*/&<br>/'
		echo "</td></tr></tbody>"
		done
		cat tools/repository/footer.html
		return 0
	;;

	delete)
			echo "Deleting $6 from common"
			aptly -config="${CONFIG}" repo remove common "$6"
			for release in "${DISTROS[@]}"; do
				echo "Deleting $6 from $release-utils"
				aptly -config="${CONFIG}" repo remove "${release}-utils" "$6"
				echo "Deleting $6 from $release-desktop"
				aptly -config="${CONFIG}" repo remove "${release}-desktop" "$6"
			done
			return 0
		;;

	show)

		showall
		return 0

	;;

	unique)
		# which package should be removed from all repositories
		IFS=$'\n'
		while true; do
			LIST=()
			LIST+=($(aptly repo show -with-packages -config="${CONFIG}" common | tail -n +7))
			for release in "${DISTROS[@]}"; do
				LIST+=($(aptly repo show -with-packages -config="${CONFIG}" "${release}-utils" | tail -n +7))
				LIST+=($(aptly repo show -with-packages -config="${CONFIG}" "${release}-desktop" | tail -n +7))
			done
			LIST=($(echo "${LIST[@]}" | tr ' ' '\n' | sort -u))
			new_list=()
			# create a human readable menu
			for ((n = 0; n < $((${#LIST[@]})); n++)); do
				new_list+=("${LIST[$n]}")
				new_list+=("")
			done
			LIST=("${new_list[@]}")
			LIST_LENGTH=$((${#LIST[@]} / 2))
			exec 3>&1
			TARGET_VERSION=$(dialog --cancel-label "Cancel" --backtitle "BACKTITLE" --no-collapse --title \
			"Remove packages from repositories" --clear --menu "Delete" $((9 + LIST_LENGTH)) 82 65 "${LIST[@]}" 2>&1 1>&3)
			exitstatus=$?
			exec 3>&-
			if [[ $exitstatus -eq 0 ]]; then
				aptly repo remove -config="${CONFIG}" "common" "$TARGET_VERSION"
				for release in "${DISTROS[@]}"; do
					aptly repo remove -config="${CONFIG}" "${release}-utils" "$TARGET_VERSION"
					aptly repo remove -config="${CONFIG}" "${release}-desktop" "$TARGET_VERSION"
				done
			else
				return 1
			fi
			aptly db cleanup -config="${CONFIG}" > /dev/null 2>&1
			# remove empty folders
			find "$2/public" -type d -empty -delete
		done
		;;

	update)
		# remove old releases from publishing (only drops unsupported releases, not all)
		drop_unsupported_releases ""
		publishing "$1" "$2" "$3" "$4" "$5"
		;;

	*)
		echo -e "Unknown command"
		return 1
		;;
esac
}


# defaults
input="output/debs-beta"
output="output/repository"
command="show"
if [[ -d "config/distributions" ]]; then
	releases=$(grep -l . config/distributions/*/support 2>/dev/null | cut -d"/" -f3 | xargs | sed -e 's/ /,/g')
	if [[ -z "$releases" ]]; then
		log "WARNING: No releases found in config/distributions"
	fi
else
	log "WARNING: config/distributions directory not found"
	releases=""
fi

help()
{
echo "Armbian wrapper for Aptly v1.0

(c) Igor Pecovnik, igor@armbian.com

License: (MIT) <https://mit-license.org/>

Usage: $0 [ -short | --long ]

-h --help                    displays this help
-i --input [input folder]     input folder with packages
-o --output [output folder]   output folder for repository
-p --password [GPG password]  GPG password for signing
-r --repository [noble,sid,trixie,...]  comma-separated list of releases
-l --list [\"Name (% linux*)|armbian-config\"]  list of packages
-c --command                  command to execute

          [show] displays packages in each repository
          [html] displays packages in each repository in html form
          [serve] serve repository - useful for local diagnostics
          [unique] manually select which package should be removed from all repositories
          [update] search for packages in input folder and create/update repository
          [delete] delete package from -l LIST of packages

-d --dry-run                 perform a full trial run without making any repository changes
                             (implies --keep-sources, shows what would be done)
-k --keep-sources            keep source packages when adding to repository
                             (generates real repo but doesn't delete input packages)
-F --force-add               force re-adding all packages even if they already exist
                             (by default, skips packages that are already in the repo)
-P --force-publish           force publishing even when there are no packages to add
                             (by default, skips publishing empty releases)
-m --multiple-versions       keep multiple versions of kernel, dtb and headers packages
                             (enabled by default)
-K --kernels N               how many kernel, dtb and headers versions to keep (default 10)
	"
    exit 2
}

SHORT=i:,l:,o:,c:,p:,r:,h,d,k,F,P,m,K:
LONG=input:,list:,output:,command:,password:,releases:,help,dry-run,keep-sources,force-add,force-publish,multiple-versions,kernels:
if ! OPTS=$(getopt -a -n repo --options $SHORT --longoptions $LONG -- "$@"); then
	help
	exit 1
fi

# Note: Logging now uses syslog/journalctl - view with: journalctl -t repo-management -f

VALID_ARGUMENTS=$# # Returns the count of arguments that are in short or long options

eval set -- "$OPTS"

while :
do
  case "$1" in
    -i | --input )
      input="$2"
      shift 2
      ;;
    -o | --output )
      output="$2"
      shift 2
      ;;
    -c | --command )
      command="$2"
      shift 2
      ;;
    -p | --password )
      password="$2"
      shift 2
      ;;
    -r | --releases )
      releases="$2"
      shift 2
      ;;
    -l | --list )
      list="$2"
      shift 2
      ;;
    -k | --keep-sources )
      KEEP_SOURCES=true
      shift
      ;;
    -F | --force-add )
      FORCE_ADD=true
      shift
      ;;
    -P | --force-publish )
      FORCE_PUBLISH=true
      shift
      ;;
    -m | --multiple-versions )
      KEEP_MULTIPLE_VERSIONS=true
      shift
      ;;
    -K | --kernels )
      KERNEL_VERSIONS_TO_KEEP="$2"
      shift 2
      ;;
    -d | --dry-run )
      DRY_RUN=true
      # Dry-run implies keep-sources
      KEEP_SOURCES=true
      shift
      ;;
    -h | --help)
      help
      ;;
    --)
      shift;
      break
      ;;
    *)
      echo "Unexpected option: $1"
      help
      ;;
  esac
done

# 0 or a non-number would remove every kernel version
if [[ ! "$KERNEL_VERSIONS_TO_KEEP" =~ ^[1-9][0-9]{0,3}$ ]]; then
	echo "Error: --kernels or KERNEL_VERSIONS_TO_KEEP needs a number from 1 to 9999 (got '${KERNEL_VERSIONS_TO_KEEP}')" >&2
	exit 1
fi

# redefine output folder in Aptly
TempDir="$(mktemp -d || exit 1)"
sed 's|"rootDir": ".*"|"rootDir": "'"$output"'"|g' tools/repository/aptly.conf > "${TempDir}"/aptly.conf
CONFIG="${TempDir}/aptly.conf"

# Display configuration status
echo "=========================================="
echo "Configuration Status:"
echo "  DRY-RUN:            $([ "$DRY_RUN" == true ] && echo 'ENABLED' || echo 'disabled')"
echo "  KEEP-SOURCES:       $([ "$KEEP_SOURCES" == true ] && echo 'ENABLED' || echo 'disabled')"
echo "  FORCE-ADD:          $([ "$FORCE_ADD" == true ] && echo 'ENABLED' || echo 'disabled')"
echo "  FORCE-PUBLISH:      $([ "$FORCE_PUBLISH" == true ] && echo 'ENABLED' || echo 'disabled')"
echo "  KEEP-MULTI-VERSION: $([ "$KEEP_MULTIPLE_VERSIONS" == true ] && echo 'ENABLED' || echo 'disabled')"
echo "  KERNELS-TO-KEEP:    ${KERNEL_VERSIONS_TO_KEEP}"
echo "=========================================="

log "Configuration: DRY_RUN=$DRY_RUN, KEEP_SOURCES=$KEEP_SOURCES, FORCE_ADD=$FORCE_ADD, FORCE_PUBLISH=$FORCE_PUBLISH, KEEP_MULTIPLE_VERSIONS=$KEEP_MULTIPLE_VERSIONS"

if [[ "$DRY_RUN" == true ]]; then
    echo "=========================================="
    echo "DRY-RUN MODE ENABLED"
    echo "No changes will be made to repository"
    echo "Packages will NOT be deleted on add"
    echo "=========================================="
elif [[ "$KEEP_SOURCES" == true ]]; then
    echo "=========================================="
    echo "KEEP-SOURCES MODE ENABLED"
    echo "Repository will be generated normally"
    echo "Source packages will NOT be deleted"
    echo "=========================================="
fi

if [[ "$FORCE_ADD" == true ]]; then
    echo "=========================================="
    echo "FORCE-ADD MODE ENABLED"
    echo "All packages will be re-added even if already in repo"
    echo "=========================================="
fi

if [[ "$KEEP_MULTIPLE_VERSIONS" == true ]]; then
    echo "=========================================="
    echo "KEEP-MULTIPLE-VERSIONS MODE ENABLED"
    echo "Kernel, dtb and headers packages keep the newest ${KERNEL_VERSIONS_TO_KEEP} versions"
    echo "Note: armbian-bsp packages will still use single version (old versions removed)"
    echo "=========================================="
fi


# main
repo-manipulate "$input" "$output" "$command" "$password" "$releases" "$list"
RETURN=$?
exit $RETURN
