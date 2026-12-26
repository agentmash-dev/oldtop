# shellcheck shell=bash disable=SC2034
# the ubuntu image we install. the checksum is pinned here, from
# https://releases.ubuntu.com/26.04/SHA256SUMS
UBUNTU_VERSION=26.04.1
UBUNTU_SERIES=26.04
UBUNTU_ISO=ubuntu-26.04.1-live-server-amd64.iso
UBUNTU_SHA256=cc8a95cde20f6ced61a322420de00f10cc3c90ced545daa46cb9c1a117f1d927
UBUNTU_URLS="https://releases.ubuntu.com/$UBUNTU_SERIES/$UBUNTU_ISO https://old-releases.ubuntu.com/releases/$UBUNTU_SERIES/$UBUNTU_ISO"
