{ pkgs, ... }:
{
  # 系统级工具：硬件排查、磁盘维护、网络诊断
  environment.systemPackages = with pkgs; [
    git
    neovim

    # DMS / 桌面工具通过 gsettings 读写 GTK 图标主题、字体等设置
    glib
    gsettings-desktop-schemas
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
    libva-utils
    vulkan-tools
    mesa-demos

    iw
    ethtool
    wireless-regdb
    dnsutils
    traceroute
  ];
}
