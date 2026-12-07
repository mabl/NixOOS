# What OOS needs from the kernel on any board: the system calls, file systems, block layer, network and firewall,
# GPIO, SPI and I2C character devices, input and the kernel features its update uses (kexec). Boards add their
# hardware (boards/<board>/linux/kconfig.nix); features add theirs (nix/modules/features).
{ lib, pkgsTarget, ... }:
{
  oos.kernel.config = lib.mkMerge [
    {
      LOCALVERSION = ''""'';
      LOCALVERSION_AUTO = "n";
      DEFAULT_HOSTNAME = ''"oos"'';
      SYSVIPC = "y";
      POSIX_MQUEUE = "y";
      NO_HZ_IDLE = "y";
      HIGH_RES_TIMERS = "y";
      PREEMPT_LAZY = "y";
      HZ_250 = "y";
      IKCONFIG = "y";
      IKCONFIG_PROC = "y";
      LOG_BUF_SHIFT = "17";
      PRINTK = "y";
      BUG = "y";
      ELF_CORE = "y";
      KALLSYMS = "y";
      MULTIUSER = "y";
      FUTEX = "y";
      EPOLL = "y";
      SIGNALFD = "y";
      TIMERFD = "y";
      EVENTFD = "y";
      SHMEM = "y";
      AIO = "y";
      ADVISE_SYSCALLS = "y";
      MEMBARRIER = "y";
      BLK_DEV_INITRD = "y";
      RD_GZIP = "y";
      BINFMT_ELF = "y";
      BINFMT_SCRIPT = "y";
      MODULES = "y";
      # the kernel's own module requests (a crypto algorithm by name: ccm(aes) for WPA2's keys, sha256 for the
      # signature of regulatory.db) run this; OOS's image has busybox's applets in /bin only (its /init: `busybox
      # --install -s /bin`), not the default /sbin/modprobe (G-MOD-2 in docs/mainline-gaps.md)
      MODPROBE_PATH = ''"/bin/modprobe"'';
      MODULE_UNLOAD = "y";
      MODULE_FORCE_UNLOAD = "y";
      MODULE_COMPRESS = "n";
      MODULE_SIG = "n";
      SUSPEND = "y";
      KEXEC = "y";
      KEXEC_FILE = "y";
      MAGIC_SYSRQ = "y";
      PANIC_TIMEOUT = "10";
      CMA = "y";
      DMA_CMA = "y";
      CMA_SIZE_MBYTES = "64";
      SMP = "y";
      CPU_IDLE = "y";
      CPU_FREQ = "y";
      CPU_FREQ_STAT = "y";
      CPU_FREQ_DEFAULT_GOV_SCHEDUTIL = "y";
      CPU_FREQ_GOV_PERFORMANCE = "y";
      CPU_FREQ_GOV_POWERSAVE = "y";
      CPU_FREQ_GOV_ONDEMAND = "y";
      PM = "y";
      I2C = "y";
      I2C_CHARDEV = "y";
      RTC_CLASS = "y";
      RTC_HCTOSYS = "y";
      THERMAL = "y";
      THERMAL_HWMON = "y";
      THERMAL_DEFAULT_GOV_STEP_WISE = "y";
      THERMAL_GOV_STEP_WISE = "y";
      HWMON = "y";
      TTY = "y";
      VT = "y";
      VT_CONSOLE = "y";
      UNIX98_PTYS = "y";
      SPI = "y";
      SPI_SPIDEV = "y";
      GPIOLIB = "y";
      GPIO_CDEV = "y";
      GPIO_CDEV_V1 = "y";
      BLOCK = "y";
      BLK_DEV = "y";
      BLK_DEV_LOOP = "y";
      MMC = "y";
      MMC_BLOCK = "y";
      MMC_BLOCK_MINORS = "32";
      PARTITION_ADVANCED = "y";
      EFI_PARTITION = "y";
      MSDOS_PARTITION = "y";
      CMDLINE_PARTITION = "y";
      SCSI = "y";
      BLK_DEV_SD = "y";
      USB_STORAGE = "y";
      USB_UAS = "y";
      EXT4_FS = "y";
      EXT4_USE_FOR_EXT2 = "y";
      VFAT_FS = "y";
      FAT_DEFAULT_UTF8 = "y";
      EXFAT_FS = "y";
      NLS = "y";
      NLS_CODEPAGE_437 = "y";
      NLS_ISO8859_1 = "y";
      NLS_UTF8 = "y";
      PROC_FS = "y";
      SYSFS = "y";
      TMPFS = "y";
      DEVTMPFS = "y";
      CONFIGFS_FS = "y";
      DRM = "y";
      DRM_FBDEV_EMULATION = "y";
      FRAMEBUFFER_CONSOLE = "y";
      INPUT = "y";
      INPUT_EVDEV = "y";
      HID_SUPPORT = "y";
      HID = "y";
      HIDRAW = "y";
      HID_GENERIC = "y";
      HID_MULTITOUCH = "y";
      USB_HID = "y";
      USB_SUPPORT = "y";
      USB = "y";
      NET = "y";
      PACKET = "y";
      UNIX = "y";
      INET = "y";
      IPV6 = "y";
      NETDEVICES = "y";
      ETHERNET = "y";
      NETFILTER = "y";
      NETFILTER_ADVANCED = "y";
      NF_CONNTRACK = "y";
      NF_TABLES = "y";
      NF_TABLES_INET = "y";
      NF_TABLES_IPV4 = "y";
      NF_TABLES_IPV6 = "y";
      NFT_CT = "y";
      NFT_LIMIT = "y";
      NFT_LOG = "y";
      NFT_REJECT = "y";
      NFT_SOCKET = "y";
      NF_LOG_SYSLOG = "y";
      DEBUG_FS = "y";
      PSTORE = "y";
      PSTORE_RAM = "y";
      PSTORE_CONSOLE = "y";
      PSTORE_PMSG = "y";
      FTRACE = "n";
    }
    # what the device tree describes on arm64 (the x86_64 virtual machine has none)
    (lib.mkIf pkgsTarget.stdenv.hostPlatform.isAarch64 {
      CPUFREQ_DT = "y";
      THERMAL_OF = "y";
      CPU_THERMAL = "y";
      CPU_FREQ_THERMAL = "y";
    })
  ];
}
