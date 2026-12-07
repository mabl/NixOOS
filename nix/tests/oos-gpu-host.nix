# OOS's GPU picture against its CPU picture without a scope (in place of OOS's gpu/test-host.sh, which runs the
# scope's aarch64 oos-ui in an arm64 container): the native oos-ui (family mho) renders every script of ui/tests twice,
# on the CPU and in layers put together by OOS's GPU helper (gpu/oos-gpu.c, built for the build host against
# libglvnd) on Mesa's software renderer llvmpipe (OOS_GPU_SOFT=1: EGL's surfaceless platform). OOS's gpu/compare.py
# names the pictures that differ more than rounding. Then gpu/bench.txt with a 1920x1080 monitor in each mode: a
# monitor frame may cost per pixel at most what a panel frame costs, test-host.sh's guard against a gross regression.
# Not covered: Panfrost and the Mali, the scan-out buffers (dma-bufs) of a display; the device test has those.
{
  hostPkgs,
  # the patched OOS tree and the native oos-ui built from it
  src,
  ui,
}:
let
  gpu = hostPkgs.callPackage ../pkgs/oos/gpu.nix {
    inherit src;
    mesa = hostPkgs.libGL;
  };
in
hostPkgs.runCommand "oos-gpu-host"
  {
    nativeBuildInputs = [ hostPkgs.python3 ];
    # libglvnd's EGL finds Mesa (llvmpipe) by its vendor file
    __EGL_VENDOR_LIBRARY_DIRS = "${hostPkgs.mesa}/share/glvnd/egl_vendor.d";
    OOS_GPU_SOFT = "1";
    OOS_FIXED_TIME = "1762862400";
  }
  ''
    set -euo pipefail
    export HOME=$TMPDIR
    mkdir -p $out shots/cpu shots/gpu
    for t in ${src}/ui/tests/*.txt; do
      n=$(basename "$t" .txt)
      for mode in cpu gpu; do
        # the same storage path for both: its name appears in some pictures
        w=$TMPDIR/w/$n; rm -rf "$w"; mkdir -p "$w/store"
        sed "s#\$S#$TMPDIR/shots/$mode#g" "$t" > "$w/script.txt"
        g=(); [ $mode = cpu ] || g=(--gpu ${gpu}/bin/oos-gpu)
        ${ui}/bin/oos-ui --script "$w/script.txt" --store-dir "$w/store" "''${g[@]}" > /dev/null 2> "err-$mode-$n" \
          || { echo "$mode $n failed:"; tail -5 "err-$mode-$n"; exit 1; }
      done
    done
    # the helper ran, on llvmpipe
    grep -h "oos-gpu:" err-gpu-* | sort -u | tee $out/renderer.txt
    grep -q "llvmpipe" $out/renderer.txt
    python3 ${src}/gpu/compare.py shots/cpu shots/gpu | tee $out/compare.txt
    grep -q '^[1-9][0-9]* pictures, 0 differ' $out/compare.txt

    # the cost of a monitor frame (gpu/bench.txt: four channels, a 1920x1080 monitor in each mode)
    for m in Mirror Waveform Layout; do
      w=$TMPDIR/w/bench-$m; rm -rf "$w"; mkdir -p "$w/store" "$w/shots"
      sed "s#\$S#$w/shots#g" ${src}/gpu/bench.txt > "$w/script.txt"
      OOS_GPU_HDMI=1920x1080 OOS_GPU_HDMI_MODE=$m OOS_GPU_TIMES=$out/times-$m.txt \
        ${ui}/bin/oos-ui --script "$w/script.txt" --store-dir "$w/store" --gpu ${gpu}/bin/oos-gpu > /dev/null 2>&1 \
        || { echo "bench $m failed"; exit 1; }
    done
    python3 - "$out" <<'EOF' | tee $out/bench.txt
    import statistics, sys
    bad = []
    for m in ("Mirror", "Waveform", "Layout"):
        r = [tuple(map(float, l.split())) for l in open(f"{sys.argv[1]}/times-{m}.txt")][2:]
        p, q = statistics.median(x[0] for x in r), statistics.median(x[1] for x in r)
        k = (q / (1920 * 1080)) / (p / (1024 * 600))
        print(f"monitor {m}: panel {p:.1f} ms, monitor {q:.1f} ms, cost per pixel {k:.2f} of the panel's")
        if k > 1.0:
            bad.append(m)
    if bad:
        sys.exit(f"monitor frames too dear per pixel: {', '.join(bad)}")
    EOF
  ''
