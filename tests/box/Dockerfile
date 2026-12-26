# a throwaway ubuntu with systemd, to run first-boot.sh for real
FROM ubuntu:26.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y systemd systemd-sysv systemd-resolved dbus \
  openssh-server sudo netplan.io python3-yaml curl ca-certificates iproute2 iputils-ping ufw lvm2 wpasupplicant \
  tmux jq git iw avahi-daemon ncurses-term unattended-upgrades procps >/dev/null
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
