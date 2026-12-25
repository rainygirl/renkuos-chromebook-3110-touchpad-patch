#!/bin/bash
# SPDX-License-Identifier: MIT
#
# Builds a RenkuOS x86_64 USB image with the Dell Chromebook 3110 touchpad
# and speaker patches, and optionally writes it to a USB stick. Runs on macOS and Linux;
# all it needs is Docker (and about 10 GB of free disk space).
#
#   ./build-iso.sh                    build the ISO next to this script
#   ./build-iso.sh --usb /dev/disk4   build it, then write it to that stick
#   ./build-iso.sh --usb /dev/disk4 --iso FILE    only write an existing ISO
#   ./build-iso.sh -o FILE            choose the name of the ISO
#
# Environment:
#   RENKU_REF  RenkuOS/Source branch, tag or commit (default: the commit these
#              patches were tested on; "main" builds the newest source)
#   JOBS       parallel jobs (default: the CPUs Docker has, at most 6)
#   VOLUME     Docker volume with the source and objects, kept for the next
#              build (default: renkuos-chromebook-3110)

set -euo pipefail

TESTED_REF=b2f4bd032456e9ac3c39d7364fb432286a1e774c
IMAGE=ghcr.io/renkuos/cross-compiler:x86_64-33d46bf5c300bd34cd07c596431e4545c754ac03

HERE="$(cd "$(dirname "$0")" && pwd)"
REF="${RENKU_REF:-$TESTED_REF}"
VOLUME="${VOLUME:-renkuos-chromebook-3110}"
OUT="$HERE/RenkuOS-x86_64-chromebook-3110.iso"
USB=
ISO=

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
usage() { sed -n '4,20s/^# \{0,1\}//p' "$0"; }

while [ $# -gt 0 ]; do
	case "$1" in
		-h|--help) usage; exit 0 ;;
		-o|--usb|--iso)
			[ $# -ge 2 ] || die "$1 needs an argument"
			case "$1" in
				-o) OUT="$2" ;;
				--usb) USB="$2" ;;
				--iso) ISO="$2" ;;
			esac
			shift 2 ;;
		*) usage >&2; die "unknown argument: $1" ;;
	esac
done

# Prints why the device must not be written to; prints nothing if it is a
# whole, external disk.
usb_problem() {
	if [ "$(uname -s)" = Darwin ]; then
		local info
		info="$(diskutil info "$1" 2>/dev/null)" \
			|| { echo "there is no disk $1"; return; }
		field() { sed -n "s/^ *$1: *//p" <<<"$info" | head -1; }
		[ "$(field Whole)" = Yes ] || { echo "$1 is not a whole disk"; return; }
		[ "$(field 'Device Location')" = External ] \
			|| { echo "$1 is not an external disk"; return; }
		[ "$(field Virtual)" = No ] || { echo "$1 is a virtual disk"; return; }
	else
		[ -b "$1" ] || { echo "there is no disk $1"; return; }
		[ "$(lsblk -dno TYPE "$1")" = disk ] \
			|| { echo "$1 is not a whole disk"; return; }
		[ "$(lsblk -dno TRAN "$1")" = usb ] \
			|| { echo "$1 is not a USB disk"; return; }
	fi
}

write_usb() {
	local problem answer raw
	problem="$(usb_problem "$USB")"
	[ -z "$problem" ] || die "$problem"
	log "Everything on this disk will be erased:"
	if [ "$(uname -s)" = Darwin ]; then
		diskutil list "$USB"
	else
		lsblk -o NAME,SIZE,MODEL,LABEL,MOUNTPOINT "$USB"
	fi
	printf '\nType %s to erase it and write the image: ' "$USB"
	read -r answer || answer=
	[ "$answer" = "$USB" ] || die "not confirmed, nothing was written"

	if [ "$(uname -s)" = Darwin ]; then
		diskutil unmountDisk "$USB"
		raw="${USB/\/dev\/disk//dev/rdisk}"
		sudo dd if="$1" of="$raw" bs=4m
		sync
		diskutil eject "$USB"
	else
		lsblk -lnpo NAME,MOUNTPOINT "$USB" | while read -r part mount; do
			[ -z "$mount" ] || sudo umount "$part"
		done
		sudo dd if="$1" of="$USB" bs=4M conv=fsync status=progress
	fi
	log "Done. On the Chromebook, boot from the stick."
}

if [ -n "$USB" ]; then
	case "$USB" in /dev/*) ;; *) USB="/dev/$USB" ;; esac
	# Before the long build, not after it.
	problem="$(usb_problem "$USB")"
	[ -z "$problem" ] || die "$problem"
fi

if [ -n "$ISO" ]; then
	[ -n "$USB" ] || die "--iso only makes sense together with --usb"
	[ -f "$ISO" ] || die "there is no file $ISO"
	write_usb "$ISO"
	exit 0
fi

command -v docker >/dev/null || die "Docker is not installed"
docker info >/dev/null 2>&1 || die "Docker is not running"
mkdir -p "$(dirname "$OUT")"

log "Building RenkuOS $REF with the Chromebook 3110 patches"
# The source and the objects are in a volume, not in a directory of the host:
# the build needs extended attributes and a case-sensitive file system.
docker run --rm -i --platform linux/amd64 \
	-v "$VOLUME:/work" -v "$HERE/patches:/patches:ro" \
	-e REF="$REF" -e JOBS="${JOBS:-}" -e HOME=/tmp -e TERM=dumb \
	--entrypoint bash "$IMAGE" -euo pipefail -s <<'BUILD'
# A function, so that no command can read the rest of the script from stdin.
build() {
printf 'tries = 10\nwaitretry = 5\ntimeout = 60\nretry_connrefused = on\n' \
	> /tmp/.wgetrc
git config --global --add safe.directory /work/src
git config --global user.name builder
git config --global user.email builder@localhost
git config --global advice.detachedHead false

if [ ! -e /work/src/.git/cloned ]; then
	rm -rf /work/src
	echo "Cloning RenkuOS/Source..."
	git clone -q --filter=blob:none --no-checkout \
		https://github.com/RenkuOS/Source.git /work/src
	touch /work/src/.git/cloned
fi
cd /work/src
git am --abort 2>/dev/null || true
git fetch -q --tags origin "$REF"
git checkout -q -f --detach FETCH_HEAD

# Package versions are made from this, so it has to be hrev-shaped. Taken
# before the patches, as they are commits of their own.
HAIKU_REVISION="$(git describe --tags --match='hrev*' --abbrev=1 \
	| sed 's/-g[0-9a-z]*//; s/-/+/g')"
export HAIKU_REVISION HAIKU_IMAGE_LABEL=RenkuOS RENKUOS_BUILD=cb3110
git am -q /patches/*.patch || {
	git am --abort
	echo "error: the patches do not apply to $REF. If they were merged, the" \
		"normal RenkuOS image is all you need." >&2
	exit 1
}
git log --oneline -5

# Sound Open Firmware for the speaker (patch 0005): sof-bin's community
# signed sof-jsl.ri, unmodified, with its licence. The haiku package brings
# it from this directory.
SOF_BIN=sof-bin-2026.09.2
SOF_SHA256=5f7bc30b2b5c1e6b0da55a33fc44e2b7f56ae9b06952edcde614f51ef6b943e1
mkdir -p /work/cache
if ! echo "$SOF_SHA256  /work/cache/$SOF_BIN.tar.gz" | sha256sum -c --status; then
	echo "Downloading $SOF_BIN..."
	wget -q -O /work/cache/$SOF_BIN.tar.gz \
		"https://github.com/thesofproject/sof-bin/releases/download/v${SOF_BIN#sof-bin-}/$SOF_BIN.tar.gz"
	echo "$SOF_SHA256  /work/cache/$SOF_BIN.tar.gz" | sha256sum -c --quiet
fi
SOF_DIR=data/system/data/firmware/intel/sof/community
mkdir -p "$SOF_DIR"
tar -xzf /work/cache/$SOF_BIN.tar.gz -O $SOF_BIN/sof/community/sof-jsl.ri \
	> "$SOF_DIR/sof-jsl.ri"
tar -xzf /work/cache/$SOF_BIN.tar.gz -O $SOF_BIN/LICENCE.Intel \
	> "$SOF_DIR/LICENCE.Intel"

cat > build/jam/UserBuildConfig <<EOF
HAIKU_IMAGE_LABEL = "$HAIKU_IMAGE_LABEL" ;
HAIKU_REVISION = "$HAIKU_REVISION" ;
RENKUOS_BUILD = "$RENKUOS_BUILD" ;
EOF

if [ -z "$JOBS" ]; then
	JOBS=$(nproc)
	[ "$JOBS" -le 6 ] || JOBS=6
fi
mkdir -p generated.x86_64
cd generated.x86_64
[ -f build/BuildConfig ] || ../configure --distro-compatibility default \
	--cross-tools-prefix /tools/cross-tools-x86_64/bin/x86_64-unknown-haiku-
rm -f ./*anyboot*.iso
jam -q -j"$JOBS" @nightly-anyboot
mv ./*anyboot*.iso /work/result.iso
}
build < /dev/null
BUILD

log "Copying the image out"
docker run --rm --platform linux/amd64 -v "$VOLUME:/work" --entrypoint cat \
	"$IMAGE" /work/result.iso > "$OUT.part"
mv "$OUT.part" "$OUT"
ls -lh "$OUT"

if [ -n "$USB" ]; then
	write_usb "$OUT"
else
	log "To write it to a USB stick: $0 --iso '$OUT' --usb /dev/diskN"
fi
