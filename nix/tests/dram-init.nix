# The full card's DRAM init in both modes (oos.uboot.dramInit): with `rockchip-blob` (the default) idbloader.img holds
# the selected file of rkbin byte for byte as its first stage (at byte 0x800) and U-Boot builds no TPL; with `open` it holds no Rockchip DDR init and
# U-Boot's TPL is built. Neither idbloader.img carries an eFuse magic.
{
  hostPkgs,
  system,
}:
let
  mode = m: (system.extendModules { modules = [ { oos.uboot.dramInit = m; } ]; }).config;
  blob = mode "rockchip-blob";
  open = mode "open";
  file = "${blob.system.build.rkbin}/${blob.oos.uboot.rkbinTpl}";
in
hostPkgs.runCommand "check-dram-init" { nativeBuildInputs = [ hostPkgs.python3 ]; } ''
  set -euo pipefail
  [ ${system.config.oos.uboot.dramInit} = rockchip-blob ] || { echo "the card's default is not Rockchip's DDR init"; exit 1; }
  b=${blob.system.build.uboot}
  o=${open.system.build.uboot}
  python3 ${../scripts/check-dram-init.py} $b/idbloader.img ${file} --packed | tee out.txt
  python3 ${../scripts/check-dram-init.py} $o/idbloader.img ${file} --absent | tee -a out.txt
  ! grep -q '^CONFIG_TPL=y' $b/.config || { echo "U-Boot builds a TPL beside Rockchip's DDR init"; exit 1; }
  [ ! -e $b/u-boot-tpl.bin ] || { echo "a TPL of U-Boot's own among the results with Rockchip's DDR init"; exit 1; }
  grep -qx 'CONFIG_TPL=y' $o/.config && grep -qx 'CONFIG_RAM_ROCKCHIP_LPDDR4=y' $o/.config \
    || { echo "the open mode builds no TPL with the open LPDDR4 init"; exit 1; }
  [ -s $o/u-boot-tpl.bin ] || { echo "the open mode's TPL is missing"; exit 1; }
  # the open init's LPDDR4 parameters are in the control device trees of the open mode only
  grep -q 'rockchip,sdram-params' $o/u-boot-tpl.bin || { echo "the open TPL without its LPDDR4 parameters"; exit 1; }
  ! grep -q 'rockchip,sdram-params' $b/idbloader.img $b/u-boot.itb \
    || { echo "open LPDDR4 parameters beside Rockchip's DDR init"; exit 1; }
  # SPL and U-Boot proper are configured the same: the configurations differ in the TPL's symbols only (and the
  # BootROM helper that the TPL's return to BootROM selects, which SPL links too)
  tpl='^(# )?CONFIG_(TPL|TPL_[A-Z0-9_]+|ROCKCHIP_EXTERNAL_TPL|RAM_ROCKCHIP_LPDDR4|ROCKCHIP_BROM_HELPER)[= ]'
  if ! diff <(grep CONFIG_ $b/.config | grep -Ev "$tpl") <(grep CONFIG_ $o/.config | grep -Ev "$tpl"); then
    echo "the modes' U-Boot configurations differ beyond the TPL"; exit 1
  fi
  for i in $b/idbloader.img $o/idbloader.img; do
    python3 ${../scripts/check-efuse-magics.py} $i | tee -a out.txt
  done
  mkdir $out
  cp out.txt $out/
''
