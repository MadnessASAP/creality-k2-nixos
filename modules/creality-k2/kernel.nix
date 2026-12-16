{
  lib,
  pkgs,
  ...
}:
{
  boot.kernelPatches = [
    {
      name = "sun20i-d1-dsi-clock";
      patch = ../../patches/linux-k2-dsi-clock.patch;
    }
    {
      name = "creality-k2-panel";
      patch = ../../patches/linux-k2-panel.patch;
    }
  ];

  boot.kernelPackages = pkgs.linuxPackagesFor (
    pkgs.linux.override {
      defconfig = "sunxi_defconfig";
      autoModules = false;
      enableCommonConfig = false;
      ignoreConfigErrors = false;
      buildDTBs = false; # NixOS builds and installs the K2 board DTB separately.
      structuredExtraConfig = with lib.kernel; {
        # The boot ROM, SPL and U-Boot supply DRAM setup and the board DTB.
        KERNEL_XZ = yes;
        SMP = yes;
        VFP = yes;
        NEON = yes;
        AEABI = yes;
        IKCONFIG = yes;
        IKCONFIG_PROC = yes;
        BLK_DEV_INITRD = yes;
        RD_GZIP = yes;
        RD_XZ = yes;
        RD_ZSTD = yes;
        DEVTMPFS = yes;
        DEVTMPFS_MOUNT = yes;
        EFI_PARTITION = yes;
        MSDOS_PARTITION = yes;
        IP_PNP = no;
        SERIAL_8250 = yes;
        SERIAL_8250_CONSOLE = yes;
        SERIAL_8250_DW = yes;
        # ttyS5 (the RS485 bus) needs more than the default four lines.
        SERIAL_8250_NR_UARTS = freeform "6";
        SERIAL_8250_RUNTIME_UARTS = freeform "6";
        SERIAL_OF_PLATFORM = yes;
        SUN20I_D1_CCU = yes;
        SUN20I_D1_R_CCU = yes;
        WATCHDOG = yes;
        SUNXI_WATCHDOG = yes;
        PINCTRL_SUN20I_D1 = yes;
        REGULATOR_FIXED_VOLTAGE = yes;
        MMC = yes;
        MMC_SUNXI = yes;
        MMC_BLOCK = yes;
        PWRSEQ_SIMPLE = yes;
        EXT4_FS = yes;
        EXT4_FS_POSIX_ACL = yes;
        EXT4_FS_SECURITY = yes;
        SQUASHFS = yes;
        SQUASHFS_ZLIB = yes;
        SQUASHFS_XATTR = yes;
        OVERLAY_FS = yes;
        TMPFS = yes;
        TMPFS_POSIX_ACL = yes;
        TMPFS_XATTR = yes;
        AUTOFS_FS = yes; # systemd checks for it before the rootfs modules are available.

        # Built in so fbcon can show boot messages before switch-root.
        VT = yes;
        VT_CONSOLE = yes;
        DRM = yes;
        DRM_SUN4I = yes;
        DRM_SUN4I_BACKEND = no;
        DRM_SUN4I_HDMI = no;
        DRM_SUN8I_DW_HDMI = no;
        DRM_SUN8I_MIXER = yes;
        DRM_SUN6I_DSI = yes;
        SUN8I_DE2_CCU = yes;
        DRM_PANEL_CREALITY_K2 = yes;
        DRM_FBDEV_EMULATION = yes;
        # /dev/fb0 for userspace (HelixScreen's fbdev backend), not only fbcon.
        FB_DEVICE = yes;
        FRAMEBUFFER_CONSOLE = yes;
        FRAMEBUFFER_CONSOLE_ROTATION = yes;
        BACKLIGHT_CLASS_DEVICE = yes;
        BACKLIGHT_PWM = yes;
        PWM = yes;
        PWM_GPIO = yes;

        # NixOS userspace and early systemd/udev need more than stock OpenWrt.
        MODULES = yes;
        MODULE_UNLOAD = yes;
        MODULE_SIG = yes;
        MODULE_SIG_KEY = freeform "";
        MODULE_COMPRESS = yes;
        MODULE_COMPRESS_XZ = yes;
        BINFMT_SCRIPT = yes;
        UNIX98_PTYS = yes;
        PROC_FS = yes;
        SYSFS = yes;
        FHANDLE = yes;
        INOTIFY_USER = yes;
        SIGNALFD = yes;
        TIMERFD = yes;
        EPOLL = yes;
        UNIX = yes;
        INET = yes;
        # NixOS loads these by default (boot.kernelModules).
        BLK_DEV_LOOP = yes;
        TLS = yes;
        IPV6 = yes;
        PACKET = yes;
        CGROUPS = yes;
        CGROUP_PIDS = yes;
        CGROUP_SCHED = yes;
        CGROUP_NET_PRIO = yes;
        MEMCG = yes;
        NAMESPACES = yes;
        UTS_NS = yes;
        SYSVIPC = yes;
        POSIX_MQUEUE = yes;
        IPC_NS = yes;
        USER_NS = yes;
        PID_NS = yes;
        NET_NS = yes;
        SECCOMP = yes;
        SECCOMP_FILTER = yes;
        BPF_SYSCALL = yes;
        BPF_JIT = yes;
        CGROUP_BPF = yes;
        SECURITY = yes;
        SECURITY_YAMA = yes;
        SECURITY_LANDLOCK = yes;

        # Runtime drivers: these are available from the rootfs after switch-root.
        WIRELESS = yes;
        WLAN = yes;
        FW_LOADER = yes;
        CFG80211 = module;
        RFKILL = module;
        STMMAC_ETH = module;
        DWMAC_SUN8I = module;
        SUN4I_EMAC = module;
        MICREL_PHY = module;
        REALTEK_PHY = module;
        USB = module;
        USB_EHCI_HCD = module;
        USB_EHCI_HCD_PLATFORM = module;
        USB_OHCI_HCD = module;
        USB_OHCI_HCD_PLATFORM = module;
        USB_MUSB_HDRC = module;
        USB_MUSB_SUNXI = module;
        NOP_USB_XCEIV = module;
        PHY_SUN4I_USB = module;
        USB_GADGET = module;
        USB_STORAGE = module;
        SCSI = module;
        BLK_DEV_SD = module;
        USB_HID = module;
        MEDIA_SUPPORT = module;
        MEDIA_CAMERA_SUPPORT = yes;
        MEDIA_USB_SUPPORT = yes;
        VIDEO_DEV = module;
        USB_VIDEO_CLASS = module;
        SND = module;
        CAN = module;
        I2C_CHARDEV = module;
        INPUT_EVDEV = module;
        TOUCHSCREEN_GOODIX = module;
        ATA = no;
        NFS_FS = no;
        STAGING = no;
        VFAT_FS = module;
        FUSE_FS = module;

        # The configured firewall uses iptables over nf_tables.
        NETFILTER = yes;
        NETFILTER_ADVANCED = yes;
        NF_CONNTRACK = module;
        NF_TABLES = module;
        NF_TABLES_INET = yes;
        NF_TABLES_IPV4 = yes;
        NF_TABLES_IPV6 = yes;
        NF_TABLES_NETDEV = yes;
        NFT_CT = module;
        NFT_COMPAT = module;
        NFT_FIB_IPV4 = module;
        NFT_FIB_IPV6 = module;
        NFT_FIB_INET = module;
        NFT_LIMIT = module;
        NFT_LOG = module;
        NFT_REJECT = module;
        NETFILTER_XTABLES = module;
        NETFILTER_XT_MATCH_CONNTRACK = module;
        IP_NF_IPTABLES = module;
        IP6_NF_IPTABLES = module;
        IP_NF_MATCH_RPFILTER = module;
        IP6_NF_MATCH_RPFILTER = module;
        NETFILTER_XT_MATCH_PKTTYPE = module;
        NETFILTER_XT_MATCH_COMMENT = module;
      };
    }
  );
}
