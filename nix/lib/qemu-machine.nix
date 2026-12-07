# The QEMU machines of the QEMU boards. qemu-virt (aarch64): its device tree is dumped from exactly this machine, so
# the tests must start QEMU with these arguments too. qemu-x86 (x86_64): the machine `nix run .#vm-x86` and
# checks.vm-x86 start (nix/scripts/vm-x86.sh).
rec {
  args = [
    "-machine"
    "virt"
    "-cpu"
    "cortex-a72"
    "-smp"
    "2"
    "-m"
    "2048"
  ];

  # The card image FILE as an SD card on QEMU's PCI SD host: mmcblk0 for Linux, as on the scope. `cache`: writethrough
  # where the file is a second drive too (qemu-virt's U-Boot view); writeback for a card that is only this drive
  # (qemu-x86): QEMU's SD card has no flush, so writethrough syncs every write (about 150 KB/s measured)
  sdCard =
    {
      cache ? "writethrough",
    }:
    file: [
      "-drive"
      "if=none,file=${file},format=raw,id=sd,cache=${cache},file.locking=off"
      "-device"
      "sdhci-pci"
      "-device"
      "sd-card,drive=sd"
    ];

  # The card image FILE as the scope sees its card: U-Boot reads it through virtio (the last virtio disk added is
  # virtio 0), Linux through the SD host (mmcblk0 on QEMU's PCI SD host); never both at once
  card =
    file:
    [
      "-drive"
      "if=none,file=${file},format=raw,id=card,cache=writethrough,file.locking=off"
      "-device"
      "virtio-blk-device,drive=card"
    ]
    ++ sdCard { } file;

  # q35; the run script adds the accelerator and the CPU (KVM and the host's CPU, TCG without /dev/kvm). An xHCI
  # controller (bus usb.0) for USB sticks: `device_add usb-storage,bus=usb.0,drive=...` in QEMU's monitor
  x86_64.args = [
    "-machine"
    "q35"
    "-smp"
    "2"
    "-m"
    "2048"
    "-device"
    "qemu-xhci,id=usb"
  ];
}
