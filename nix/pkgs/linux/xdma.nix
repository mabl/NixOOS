# XDMA character driver (Prandr's rework of Xilinx dma_ip_drivers) for the FPGA's PCIe endpoint.
# Builds xdma-chr.ko with the endpoint's IDs compiled in; installs it under lib/modules/<version>/updates.
{
  lib,
  stdenv,
  kernel,
  kernelModuleMakeFlags,
  src,
  patches ? [ ],
  vendorId ? "0x10ee",
  deviceId,
  # polled completion (the stock driver on this board runs in poll mode)
  polling ? true,
}:
stdenv.mkDerivation {
  pname = "xdma-chr";
  version = "prandr-${src.shortRev or "unstable"}-${kernel.modDirVersion}";

  inherit src patches;
  sourceRoot = "source/XDMA/linux-kernel/xdma";
  # the patches are made at the top of the repository
  patchFlags = [ "-p4" ];

  nativeBuildInputs = kernel.moduleBuildDependencies;

  makeFlags =
    kernelModuleMakeFlags
    ++ [
      "-C"
      "${kernel.dev}/lib/modules/${kernel.modDirVersion}/build"
      "M=$(PWD)"
      "VENDOR_ID=${vendorId}"
      "DEVICE_ID=${deviceId}"
    ]
    ++ lib.optional polling "POLLING=1";

  buildFlags = [ "modules" ];

  installPhase = ''
    runHook preInstall
    install -Dm644 xdma-chr.ko $out/lib/modules/${kernel.modDirVersion}/updates/xdma-chr.ko
    install -Dm644 xdma_ioctl.h $out/include/xdma_ioctl.h
    runHook postInstall
  '';

  meta = {
    description = "XDMA character driver for the FPGA's PCIe endpoint";
    homepage = "https://github.com/Prandr/dma_ip_drivers";
    license = lib.licenses.gpl2Only;
  };
}
