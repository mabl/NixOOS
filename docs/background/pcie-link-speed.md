# PCIe link speed on the MHO900: 2.5 GT/s (mainline) or 5.0 GT/s (stock)

Background for gap G-PCIE-1 and the optional Linux patch `patches/linux/optional/pcie-gen2-mho900.patch`.

## What sits on the PCIe bus

Only the FPGA. The RK3399 has one PCIe root port (x4). On the MHO900 its single endpoint is the FPGA's Xilinx XDMA
function `10ee:7024` at bus 1, device 0, function 0, with no switch in between. Nothing else uses PCIe: storage is the
SD card, Ethernet is the SoC's GMAC, WLAN and Bluetooth are USB sticks. The link only exists after the FPGA has been
configured, which is why OOS loads the PCIe host driver late.

| Function | Carried over PCIe | Direction |
|---|---|---|
| FPGA register window (BAR1, 16 MiB, "bypass") | all control and status of the acquisition | CPU reads and writes, small |
| XDMA configuration (BAR0, 64 KiB) | DMA engine set-up | small |
| Sample read-out (`/dev/xdma0_c2h_0`) | waveform records | FPGA → memory, bulk |

So the link speed matters only for the bulk sample read-out. Register access is latency-bound, not bandwidth-bound.

## Does the hardware support 5.0 GT/s?

- **The FPGA side does.** Under the stock system the root port and the endpoint both report 5 GT/s at x4 (read under
  stock), and OOS on its BSP kernel trains the same link at 5.0 GT/s x4 (OOS `docs/mho.md`, bring-up step `pcie`).
  The device ID `0x7024` is the Xilinx default for a 7-series XDMA core configured as Gen2 x4 (the default IDs encode
  generation and width; `0x7022` on the DHO800/DHO900 is Gen2 x2). The ID is configurable, so this is consistent with,
  not proof of, the core's configuration *(inferred)*. A Gen2 core must also train at 2.5 GT/s; the PCIe
  specification requires every device to support it.
- **The SoC side, officially, does not.** The RK3399 datasheet (Rev 2.1, 2020-03, section 1.2.17) specifies
  2.5 GT/s per lane. Rockchip set `max-link-speed = <1>` in mainline `rk3399.dtsi` in December 2016, "per the errata
  of TRM, rk3399 won't support gen2 from now on"
  (<https://lists.infradead.org/pipermail/linux-rockchip/2016-December/013422.html>). Chromium engineers noted that
  the RK3399 "supports PCIe 2.x link speeds marginally at best", with boards where 5 GT/s does not train at all
  because of signal-integrity issues
  (<https://patchwork.kernel.org/project/linux-pci/patch/1474565478-27242-1-git-send-email-briannorris@chromium.org/>).
- **Rigol ships it at 5.0 GT/s anyway.** The stock device tree sets `max-link-speed = 2` and the stock (BSP) driver
  trains Gen2. That shows the link works on this board design. It says nothing about the failure Rockchip warns of.

## Mainline's limit, and why

Shawn Lin (Rockchip) on the mailing list, November 2025:

> Gen2 is merely functional, but this does not mean it is 100% production-ready. It has some inherent issues that
> cannot be resolved, which may lead to failures beyond imagination. Even if the probability of occurrence is as low
> as 1 in 100,000. I cannot share further details.

(<https://lore.kernel.org/all/ffd05070-9879-4468-94e3-b88968b4c21b@rock-chips.com/>)

In mainline:

- the last board override (`max-link-speed = <2>` on Helios64) is removed (6.19);
- the series "PCI: rockchip: 5.0 GT/s speed discouraged by Rockchip" (Geraldo Nascimento, v6, acked by Rockchip)
  makes the driver always program 2.5 GT/s, warns on `max-link-speed = <2>` ("5.0 GT/s may cause data loss or
  worse"), and removes the Gen2 retraining code from the host and endpoint drivers
  (<https://patchew.org/linux/cover.1781207474.git.geraldogabriel@gmail.com/>); it is marked for stable and is in
  6.12.117, 6.18.63, 7.3.4 and later.

What is **not** known: the failure mechanism, its trigger, its unit of probability ("1 in 100,000" of what: links,
transfers, hours?), and its consequence. Rockchip published no erratum text. "Data loss or worse" is the kernel
developers' wording, not a description from Rockchip. For a scope, the plausible consequences are corrupted sample
data or a bus hang or SError (crash); there is no storage on this bus. Damage to hardware cannot be excluded because
nothing is disclosed, but nothing points to it *(inferred)*.

## What 2.5 GT/s costs

Raw link bandwidth at x4: 2.5 GT/s → 1.0 GB/s per direction (8b/10b), 5.0 GT/s → 2.0 GB/s. After packet overhead
the usable rate is lower (about 80 % with 256-byte payloads, less with 128 *(inferred)*).

But the RK3399 seems to be limited elsewhere. The mailing-list test that started the discussion (an NVMe SSD on a
Rock Pi N10, the same direction as our sample read-out: device writes into memory) measured 680.79 MB/s at 5.0 GT/s
and 675.71 MB/s at 2.5 GT/s for buffered reads, about the same. So halving the link speed may cost much less
than half in practice. That was a different device and workload; the FPGA read-out has not been measured at either
speed.

What OOS needs: the MHO900 read-out OOS uses takes at most 1 M points per channel for a live picture (16-bit
samples), 2 MB per channel, 8 MB with four channels. At 30 pictures per second that is 240 MB/s, well under either
ceiling. Deep records (for example 100 M points on four channels, 800 MB) are where speed shows: about 1.2 s at
680 MB/s. If the host limit above also applies to the FPGA read-out, Gen2 would not make that much faster
*(inferred)*.

## What we do

- Default: **2.5 GT/s**, as mainline. No patch. Recorded as gap G-PCIE-1. Verified on unit 2 (see
  [bringup.md](../bringup.md)): under mainline the FPGA link trains at 2.5 GT/s x4 and `xdma_chr` binds (RAM boot).
  The read-out's throughput and error rate are not measured.
- Option `oos.hardware.pcie.allowGen2` (default `false`; check `pcie-gen2` keeps it applying). When enabled it:
  - applies `patches/linux/optional/pcie-gen2-mho900.patch` (local, not for upstream), which brings back Gen2
    retraining in `pcie-rockchip` for boards compatible with `rigol,mho900` whose device tree asks for it (not a
    global revert); every other board keeps the limit;
  - sets `max-link-speed = <2>` through a device tree overlay (`boards/mho900/linux/overlays/pcie-gen2.dtso`);
  - keeps the kernel's warning and adds its own at every probe ("5.0 GT/s allowed for this board against Rockchip's
    advice; it may cause data loss or worse"), so a kernel with it is identifiable from its log;
  - runs against Rockchip's explicit advice. Not run on a unit (bring-up step H3).
- Hardware validation: measure the C2H read-out's throughput and error rate at 2.5 GT/s first; only if the read-out
  is link-bound, compare with 5.0 GT/s. Check the negotiated speed and width after enumeration
  (`/sys/bus/pci/devices/0000:01:00.0/current_link_speed`) instead of assuming them.
