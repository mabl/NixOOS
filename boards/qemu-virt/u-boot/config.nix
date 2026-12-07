# U-Boot configuration for QEMU's virt machine, on top of qemu_arm64_defconfig: the boot flow of the scope.
[
  "CONFIG_ENV_IS_NOWHERE=y"
  "# CONFIG_ENV_IS_IN_FLASH is not set"
  ''CONFIG_ENV_SOURCE_FILE="qemu-oos"''
  "CONFIG_BOOTDELAY=0"
  "CONFIG_CMD_SETEXPR=y"
  "CONFIG_CMD_ITEST=y"
  "CONFIG_CMD_PART=y"
  "CONFIG_CMD_FDT=y"
  "CONFIG_CMD_BOOTI=y"
  "CONFIG_CMD_MEMORY=y"
  "CONFIG_HUSH_PARSER=y"
  # the image id check (SHA-1, as the stock loader checks it)
  "CONFIG_CMD_HASH=y"
  "CONFIG_HASH_VERIFY=y"
  "CONFIG_SHA1=y"
  # the GPT check (CRC32 of the header and the entries)
  "CONFIG_CRC32=y"
  "CONFIG_CMD_VIRTIO=y"
  "CONFIG_EFI_PARTITION=y"
]
