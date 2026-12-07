# patches/oos

Applied in the order of `series`, to OOS's `oos-mho` at `481e2696` (the flake input `oos`). What each patch does and
why: [docs/patches.md](../../docs/patches.md).

0016 adds `hal/src/update/restart.rs` to OOS's `tools/unsafe-files.txt`, a list OOS's maintainer decides: it needs
that approval upstream, whatever the lower `unsafe` counts ([docs/patches.md](../../docs/patches.md)).
