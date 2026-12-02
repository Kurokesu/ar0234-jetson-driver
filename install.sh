#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Copyright (c) 2026, UAB Kurokesu. All rights reserved.
#
# Install Kurokesu camera driver (device tree overlay + kernel module via DKMS)

# Exit on errors
set -e

# Status line formatter (matches Makefile's PRINT)
print() { printf '  %-7s %s\n' "$1" "$2"; }

# Existing link in nvcam settings is user's tuning choice
user_link() {
	[ -L "$1" ] || return 1
	print KEEP "${1##*/} -> $(readlink "$1")"
}

# Argus skips subdirectories, so inactive per-port variants wait in store
port_nito() {
	FAMILY="${1%_*}"
	POS="${1##*_}"
	POS="${POS%.nito}"
	ACTIVE="$NVCAM_SETTINGS/${FAMILY%%_*}_${POS}_${FAMILY#*_}.nito"
	CHOICE="$1"
	[ -f "$ACTIVE" ] && CHOICE=""
	for OLD in "$NITO_STORE/$FAMILY"*"_$POS.nito"; do
		cmp -s "$OLD" "$ACTIVE" && CHOICE="${OLD##*/}" && break
	done

	mkdir -p "$NITO_STORE"
	rm -f "$NITO_STORE/$FAMILY"*"_$POS.nito"
	cp "$TUNING_DIR/$FAMILY"*"_$POS.nito" "$NITO_STORE/"

	if [ -z "$CHOICE" ]; then
		print KEEP "${ACTIVE##*/}"
		return
	fi
	[ -f "$NITO_STORE/$CHOICE" ] || CHOICE="$1"
	print COPY "${ACTIVE##*/} = $CHOICE"
	cp "$NITO_STORE/$CHOICE" "$ACTIVE"
}

# Package identity and install paths
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DKMS_CONF="$SCRIPT_DIR/dkms.conf"
VERSION=$(grep '^PACKAGE_VERSION=' "$DKMS_CONF" | cut -d'"' -f2)
PACKAGE_NAME=$(grep '^PACKAGE_NAME=' "$DKMS_CONF" | cut -d'"' -f2)
MODULE=$(grep '^BUILT_MODULE_NAME=' "$DKMS_CONF" | cut -d'"' -f2)
SENSOR="${MODULE#nv_}"
DKMS_SRC="/usr/src/${PACKAGE_NAME}-${VERSION}"
DEPMOD_CONF="/etc/depmod.d/${PACKAGE_NAME}.conf"
TUNING_DIR="$SCRIPT_DIR/tuning"
NVCAM_SETTINGS="/var/nvidia/nvcam/settings"
NITO_STORE="$NVCAM_SETTINGS/kurokesu"
GLOBAL_ISP="$NVCAM_SETTINGS/camera_overrides.isp"
L4T_MAJOR=$(sed -n 's/^# R\([0-9]*\) .*/\1/p' /etc/nv_tegra_release)

# Check required variables
if [ -z "$VERSION" ] || [ -z "$PACKAGE_NAME" ] || [ -z "$SENSOR" ]; then
	echo "Error: failed to parse $DKMS_CONF" >&2
	exit 1
fi

echo "Kurokesu Camera Driver Installer"
echo "${PACKAGE_NAME} v${VERSION}"
echo ""

# Check prerequisites
if ! command -v dkms >/dev/null 2>&1; then
	echo "Error: dkms not installed. Run:" >&2
	echo "sudo apt install -y --no-install-recommends dkms" >&2
	exit 1
fi

# Check for headers, dkms's own error would suggest non-existent linux-headers-*
if [ ! -e "/lib/modules/$(uname -r)/build/Makefile" ]; then
	echo "Error: kernel headers not found. Run:" >&2
	echo "sudo apt install -y --reinstall nvidia-l4t-kernel-headers" >&2
	exit 1
fi

# Check for NVIDIA OOT headers, module builds against nvidia-oot or nvidia-public
if [ ! -d /usr/src/nvidia/nvidia-oot ] && [ ! -d /usr/src/nvidia/nvidia-public ]; then
	echo "Error: NVIDIA OOT headers not found. Run:" >&2
	echo "sudo apt install -y nvidia-l4t-kernel-oot-headers" >&2
	exit 1
fi

# Remove DKMS registrations matching sensor name, sweep their source trees
dkms status 2>/dev/null | sed 's/[,:].*//' | sort -u | while read -r ENTRY; do
	case "${ENTRY%%/*}" in
	*"$SENSOR"*)
		print DKMS "remove $ENTRY"
		if OUT=$(dkms remove "$ENTRY" --all 2>&1); then
			# dkms remove only deregisters, source tree is installer's to clean
			OLD_SRC="/usr/src/${ENTRY%%/*}-${ENTRY#*/}"
			if [ -f "$OLD_SRC/dkms.conf" ]; then
				print CLEAN "$OLD_SRC"
				rm -rf "$OLD_SRC" || print WARN "could not remove $OLD_SRC" >&2
			fi
		else
			print WARN "could not fully remove $ENTRY" >&2
			printf '%s\n' "$OUT" >&2
		fi
		;;
	esac
done

# Copy source to DKMS tree
print COPY "driver source -> $DKMS_SRC"
rm -rf "$DKMS_SRC"
mkdir -p "$DKMS_SRC"
cp "$DKMS_CONF" "$DKMS_SRC/"
cp "$SCRIPT_DIR/dkms.postinst" "$DKMS_SRC/"
cp "$SCRIPT_DIR/Makefile" "$DKMS_SRC/"
cp "$SCRIPT_DIR"/*.c "$DKMS_SRC/"
cp "$SCRIPT_DIR"/*.h "$DKMS_SRC/"
cp "$SCRIPT_DIR"/*.dts "$DKMS_SRC/"
cp -r "$SCRIPT_DIR/scripts" "$DKMS_SRC/"

# Fetch NVIDIA device tree headers (requires internet)
"$DKMS_SRC/scripts/fetch-nvidia-headers.sh" "$DKMS_SRC/include"

# Rank DKMS build above stock module of same name
print PIN "$MODULE -> updates/dkms"
echo "override $MODULE * updates/dkms" > "$DEPMOD_CONF"

# DKMS add + build + install
print DKMS "add ${PACKAGE_NAME}/${VERSION}"
dkms add -m "$PACKAGE_NAME" -v "$VERSION"

print DKMS "build ${PACKAGE_NAME}/${VERSION}"
dkms build -m "$PACKAGE_NAME" -v "$VERSION"

print DKMS "install ${PACKAGE_NAME}/${VERSION}"
dkms install -m "$PACKAGE_NAME" -v "$VERSION"

# Argus defaults to NITO on L4T 39.2.0 and 39.2.1, to ISP files on other versions
if [ "${L4T_MAJOR:-0}" -ge 39 ]; then
	for NITO in "$TUNING_DIR"/*.nito; do
		NAME="${NITO##*/}"
		case "$NAME" in
		"*.nito" | *_*_*_front.nito | *_*_*_rear.nito) ;;
		*_front.nito | *_rear.nito) port_nito "$NAME" ;;
		*)
			print COPY "$NAME -> $NVCAM_SETTINGS"
			cp "$NITO" "$NVCAM_SETTINGS/"
			;;
		esac
	done
fi

# Install ISP tuning
if [ -d "$TUNING_DIR" ]; then
	print COPY "ISP tuning -> $NVCAM_SETTINGS"
	for ISP in "$TUNING_DIR"/*.isp; do
		NAME="${ISP##*/}"
		user_link "$NVCAM_SETTINGS/$NAME" || cp "$ISP" "$NVCAM_SETTINGS/"

		# Plain <vendor>_<part> tuning is default for both badges
		case "$NAME" in *_*_*) continue ;; esac
		for POS in front rear; do
			BADGE="${NAME%%_*}_${POS}_${NAME#*_}"
			user_link "$NVCAM_SETTINGS/$BADGE" && continue
			print LINK "$BADGE -> $NAME"
			ln -sf "$NAME" "$NVCAM_SETTINGS/$BADGE"
		done
	done

	if [ -e "$GLOBAL_ISP" ]; then
		print RETIRE "camera_overrides.isp -> camera_overrides.isp.bak"
		mv "$GLOBAL_ISP" "$GLOBAL_ISP.bak"
	fi
fi

# Keep camera RTCPU awake
RULE="$SCRIPT_DIR/udev/99-camera-rtcpu.rules"
print COPY "RTCPU keep-awake rule -> /etc/udev/rules.d"
cp "$RULE" /etc/udev/rules.d/
udevadm control --reload
udevadm trigger -c add -p OF_NAME=rtcpu

echo ""
echo "Done. To configure CSI connector, run:"
echo "sudo /opt/nvidia/jetson-io/jetson-io.py"
