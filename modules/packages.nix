{ pkgs, ... }:
{
  # 系统级工具：硬件排查、磁盘维护、网络诊断
  environment.systemPackages = with pkgs; [
    git
    neovim

    wget
    curl

    pciutils
    usbutils
    lshw
    hwinfo
    lm_sensors
    smartmontools
    nvme-cli

    btrfs-progs
    cryptsetup
    dosfstools
    e2fsprogs
    gptfdisk
    parted

    p7zip
    unzip
    zip
    file
    psmisc
    sysstat
    iotop

    htop
    btop
    tree
    jq
    bc

    ffmpeg

    iw
    ethtool
    wireless-regdb
    dnsutils
    traceroute
  ];
}
