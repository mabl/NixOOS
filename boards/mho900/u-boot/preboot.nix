# U-Boot's `preboot` (CONFIG_PREBOOT, run before the boot delay), from the options that need something started then:
# `dhcp` for the console over Ethernet (oos.uboot.netconsole: the address before the boot command's output, so that
# it goes to the listener from the DHCP lease on, not only as broadcasts from 0.0.0.0) and `usb start` for the USB
# keyboard (oos.uboot.usbKeyboard: a key during the delay stops autoboot); the network first. The RAM-only U-Boot in
# its prompt modes (oos.uboot.ramOnly = "prompt" or "ums", where no boot command runs) ends it with `run oos_ready`,
# the environment's ready line (ram-boot.env), which tells the tool over the network console that the prompt follows. On a
# normal card boot a boot-mode register asking for fastboot or UMS (arch/arm/mach-rockchip/boot_mode.c) replaces
# `preboot` with that command, which does not exist here and fails, and neither is started on that boot.
{
  netconsole,
  usbKeyboard,
  ready ? false,
}:
let
  commands =
    (if netconsole then [ "dhcp" ] else [ ])
    ++ (if usbKeyboard then [ "usb start" ] else [ ])
    ++ (if ready then [ "run oos_ready" ] else [ ]);
in
if commands == [ ] then
  # nothing runs before the boot delay
  [ "# CONFIG_USE_PREBOOT is not set" ]
else
  [
    "CONFIG_USE_PREBOOT=y"
    ''CONFIG_PREBOOT="${builtins.concatStringsSep "; " commands}"''
  ]
