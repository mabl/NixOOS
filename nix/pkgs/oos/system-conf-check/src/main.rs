// SPDX-License-Identifier: GPL-2.0-or-later

//! oos-system-conf-check FILE [--name NAME]: every line of an OOS system settings file (system.conf) that OOS rejects
//! or ignores, so that a file put on a card or into an image does on the scope what it says.
//!
//! OOS's own code decides wherever it is in a library: the lines and the keys of the settings (`oos_system::sysconf`:
//! `SysConf::parse` names every value it does not take, and keeps every line it does not know), `net.allow` for oos-ui
//! (`oos_system::netacl::Acl::parse`) and the comparator mapping (`oos_hal::dho::mask::Map::set`). The keys only oos-ui's
//! program, oos-fpgad or the scripts of the image read have their rule here, each taken from the code that reads it
//! (named at the rule). A key is checked for the board family this checker is built for (`OOS_BOARD`, as OOS's crates):
//! a key only another family reads is ignored on this one.
//!
//! A value counts as taken when every program that reads it takes it the same way; one that a program logs as not
//! taken, falls back from, or reads as if the line were not there is refused.

use oos_system::netacl::Acl;
use oos_system::sysconf::{self, SysConf};

/// The board family of this build (OOS's `board_cfg.rs`: `dho` when `OOS_BOARD` is not set).
const BOARD: &str = match option_env!("OOS_BOARD") {
    Some(b) => b,
    None => "dho",
};

/// Keys `SysConf::parse` takes with any value and drops (sysconf.rs: `remote.telnet`, ADR 0054; `acq.pipeline`,
/// ADR 0059): a line with them does nothing.
const DROPPED: [&str; 2] = ["remote.telnet", "acq.pipeline"];

/// A line no OOS version reads (`check`).
const MARKER: &str = "oos-system-conf-check.marker = 1";

/// The comparator mapping's keys (ui/src/board/dho/hw/units.rs `MASK_MAP_KEYS`).
const MASK_MAP_KEYS: [&str; 8] = ["domain", "cpd", "mid", "shift", "offs", "invert", "cols", "range"];

/// Keys only the DHO800/DHO900 code reads (ui/src/board/dho/, compiled with `oos_board = "dho"` only).
const DHO_ONLY: [&str; 9] = [
    "acq.prearm",
    "acq.frame0",
    "trig.hw_status",
    "dvm.hw",
    "mask.hw",
    "zone.hw",
    "trig.serial_hw",
    "cal.core_offset",
    "zone.batch",
];

/// The problems of `text` for board family `board`: (line number, what OOS does with the line).
pub fn check(text: &str, board: &str) -> Vec<(usize, String)> {
    let mut out = Vec::new();
    let mut seen: Vec<(String, usize)> = Vec::new();
    for (n, line, kv) in oos_hal::key_value_lines(text, str::trim) {
        // OOS's parser on the line alone: what it does not take
        let (_, bad) = SysConf::parse(line);
        if !bad.is_empty() {
            out.extend(bad.into_iter().map(|b| (n, b)));
            continue;
        }
        let Some((k, _)) = kv else { continue };
        let k = k.trim();
        match seen.iter().find(|(s, _)| s == k) {
            Some((_, m)) => out.push((n, format!("{} given again: OOS takes this line and ignores line {}", k, m))),
            None => seen.push((k.to_string(), n)),
        }
        // a line SysConf does not know is kept, after every known setting and in file order: behind a marker line
        // (unknown too), only an unknown line follows the marker
        let (marked, _) = SysConf::parse(&format!("{}\n{}", MARKER, line));
        let unknown = marked.text().ends_with(&format!("{}\n{}\n", MARKER, line));
        if !unknown {
            if DROPPED.contains(&k) {
                out.push((n, format!("{}: OOS reads it and drops it (a key of an earlier version)", k)));
            }
            continue;
        }
        // the value as every reader takes it (`sysconf::value`, the rule of oos-conf too)
        let v = sysconf::value(line, k).unwrap_or("");
        if let Err(e) = other(k, v, board) {
            out.push((n, e));
        }
    }
    out
}

/// A key `SysConf` keeps as a line it does not know: read elsewhere, or by nobody.
fn other(k: &str, v: &str, board: &str) -> Result<(), String> {
    let dho = board == "dho";
    let words = |ok: &[&str], what: &str| {
        if ok.contains(&v) {
            Ok(())
        } else {
            Err(format!("{} = {:?}: {}", k, v, what))
        }
    };
    match k {
        "net.allow" => net_allow(v),
        // ui/system/src/net6.rs `FLAG` (on: "on") and rcS (`[ "$(oos-conf net.ipv6)" = on ]`) take only `on` as on;
        // rootfs/initramfs/bin/oos-ssh (`case ... net.ipv6 off`: `on|true|1`) also true and 1
        "net.ipv6" => words(&["on", "off", "false", "0"], "on, or off (false, 0): oos-ui and rcS take only `on` as on, oos-ssh also true and 1"),
        // ui/system/src/placement.rs `FLAG` (on: "on")
        "perf.place" => words(&["on", "off"], "only `on` switches it on (off: the default)"),
        "eth.mac" => eth_mac(v),
        "usb.net.prefix" => usb_net_prefix(v),
        "xdma.params" => xdma_params(v),
        // ui/src/ui/overclock.rs `SWITCH`, ui/src/board/policy/compress.rs `FLAG` (on: "on")
        "adc.overclock" | "acq.compress" => words(&["on", "off"], "only `on` switches it on (off: the default)"),
        // ui/src/deepmeas.rs `OFF` (on: "off": on unless off)
        "meas.deep_raw" => words(&["off", "on"], "only `off` switches it off (on: the default)"),
        // ui/src/sparse.rs `interp_from`: `fast`, anything else exact
        "acq.interp" => words(&["fast", "exact"], "fast or exact (the default)"),
        // ui/src/ui/autoset.rs `unit_levels_from`: `unit`, anything else from the records
        "autoset.levels" => words(&["unit", "records"], "unit or records (the default)"),
        // ui/src/board/dho/hw/plan.rs `PREARM`, units.rs `DVM_HW`, `MASK_HW`, `ZONE_HW`, serial.rs `SERIAL_HW` (on: "on")
        "acq.prearm" | "dvm.hw" | "mask.hw" | "zone.hw" | "trig.serial_hw" if dho => {
            words(&["on", "off"], "only `on` switches it on (off: the default)")
        }
        // ui/src/board/dho/hw/units.rs `HW_STATUS` (on: "off": on unless off)
        "trig.hw_status" if dho => words(&["off", "on"], "only `off` switches it off (on: the default)"),
        // ui/src/board/dho/hw/plan.rs `FRAME0_KEEP` (on: "keep")
        "acq.frame0" if dho => words(&["keep"], "only `keep` does something (leave the line out for the default)"),
        // ui/src/board/dho/hw/trim.rs (on: "tight")
        "cal.core_offset" if dho => words(&["tight"], "only `tight` does something (leave the line out for the default)"),
        // ui/src/board/dho/hw/plan.rs `zone_batch_from`: a u32, else 1, clamped to 1..=1000
        "zone.batch" if dho => match v.parse::<u32>() {
            Ok(b) if (1..=1000).contains(&b) => Ok(()),
            _ => Err(format!("zone.batch = {:?}: a number of frames from 1 to 1000", v)),
        },
        _ if dho && k.starts_with("mask.map.") => mask_map(k, v),
        _ if DHO_ONLY.contains(&k) || k.starts_with("mask.map.") => {
            Err(format!("{} is read only on the DHO800/DHO900, not on this board family ({})", k, board))
        }
        _ => Err(format!("{} is not a key OOS reads", k)),
    }
}

/// `net.allow`: every word as oos-ui's list takes it (`Acl::parse`, which leaves out what does not parse) and as the
/// firewall takes it (rootfs/initramfs/bin/oos-firewall, the loop over `$(echo "$allow" | tr ',' ' ')`, which logs
/// "left out" for the rest).
fn net_allow(v: &str) -> Result<(), String> {
    let (_, mut bad) = Acl::parse(v);
    for w in v.split(|c: char| c == ',' || c.is_whitespace()).filter(|w| !w.is_empty()) {
        if !firewall_word(w) && !bad.iter().any(|b| b == w) {
            bad.push(w.to_string());
        }
    }
    if bad.is_empty() {
        Ok(())
    } else {
        Err(format!("net.allow: {:?} left out: address prefixes as a.b.c.d/n or IPv6/n, or onlink6", bad.join(" ")))
    }
}

/// One word as oos-firewall takes it: `a=${w%%/*}`; the length after the first `/` (empty after a `/`: none); `onlink6`;
/// IPv6 by `v6ok` (groups of 1 to 4 hex digits, eight, or fewer with one `::`) and a length of digits up to 128;
/// IPv4 as four octets of digits up to 255 and a length of digits up to 32.
fn firewall_word(w: &str) -> bool {
    let (a, n) = match w.split_once('/') {
        Some((a, n)) => (a, Some(n)),
        None => (w, None),
    };
    let len_ok = |max: u64| match n {
        None => true,
        Some(n) => !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()) && n.parse::<u64>().is_ok_and(|x| x <= max),
    };
    if a == "onlink6" {
        return true;
    }
    if a.contains(':') {
        let d = a.matches("::").count();
        if d > 1 || a.contains(":::") {
            return false;
        }
        let groups: Vec<&str> = a.split(':').filter(|g| !g.is_empty()).collect();
        let groups_ok = groups.iter().all(|g| g.len() <= 4 && g.bytes().all(|b| b.is_ascii_hexdigit()));
        let count_ok = if d > 0 { groups.len() <= 7 } else { groups.len() == 8 };
        return groups_ok && count_ok && len_ok(128);
    }
    ipv4_octets(a).is_some() && len_ok(32)
}

/// Four octets as the scripts read them (`IFS=. read -r o1 o2 o3 o4 rest`, each digits only and at most 255, nothing
/// after the fourth): oos-firewall `octet`, oos-gadget `prefix`.
fn ipv4_octets(a: &str) -> Option<[u64; 4]> {
    let p: Vec<&str> = a.splitn(5, '.').collect();
    if p.len() != 4 {
        return None;
    }
    let mut o = [0u64; 4];
    for (i, s) in p.iter().enumerate() {
        if s.is_empty() || !s.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        o[i] = s.parse::<u64>().ok().filter(|&x| x <= 255)?;
    }
    Some(o)
}

/// `eth.mac` as rootfs/initramfs/bin/oos-mac takes it: `cid` or empty (the default), `vendor`, or an address `ok`
/// takes (six hex pairs, unicast, not all zero); anything else is logged and the card's CID address used instead.
fn eth_mac(v: &str) -> Result<(), String> {
    let pairs: Vec<&str> = v.split(':').collect();
    let mac = pairs.len() == 6 && pairs.iter().all(|p| p.len() == 2 && p.bytes().all(|b| b.is_ascii_hexdigit()));
    let ok = matches!(v, "" | "cid" | "vendor")
        || (mac
            && u8::from_str_radix(pairs[0], 16).is_ok_and(|b| b & 1 == 0)
            && v.bytes().any(|b| b != b':' && b != b'0'));
    if ok {
        Ok(())
    } else {
        Err(format!("eth.mac = {:?}: cid, vendor or a unicast address 02:00:00:00:00:01 (oos-mac uses the CID's otherwise)", v))
    }
}

/// `usb.net.prefix` as rootfs/initramfs/bin/oos-gadget `prefix` takes it: `a.b.c.d/29` (`/29` may be left out), `d` a
/// multiple of 8; anything else is logged and the default used instead.
fn usb_net_prefix(v: &str) -> Result<(), String> {
    // a=${p%/*}; n=29; case "$p" in */*) n=${p#*/};; esac
    let a = v.rfind('/').map_or(v, |i| &v[..i]);
    let n = v.find('/').map_or("29", |i| &v[i + 1..]);
    match ipv4_octets(a) {
        Some(o) if n == "29" && o[3] % 8 == 0 => Ok(()),
        _ => Err(format!("usb.net.prefix = {:?}: a /29 network a.b.c.d/29 with d a multiple of 8 (oos-gadget uses its default otherwise)", v)),
    }
}

/// `xdma.params` as oos-fpgad takes it (fpgad/src/pcie.rs `xdma_params`: `c2h_timeout_ms=<n>` and `h2c_timeout_ms=<n>`,
/// 1 to 600000 without a leading zero (the kernel would read `01000` as octal), each once, separated by white space;
/// anything else loads xdma with the family's default: the DHO800/DHO900's `c2h_timeout_ms=1000`, none on the MHO900).
fn xdma_params(v: &str) -> Result<(), String> {
    let mut seen = Vec::new();
    for w in v.split_whitespace() {
        let (key, val) = w.split_once('=').unwrap_or((w, ""));
        let ok = matches!(key, "c2h_timeout_ms" | "h2c_timeout_ms")
            && !val.is_empty()
            && val.bytes().all(|b| b.is_ascii_digit())
            && !val.starts_with('0')
            && val.parse::<u32>().is_ok_and(|n| (1..=600_000).contains(&n));
        if !ok || seen.contains(&key) {
            return Err(format!(
                "xdma.params: {:?} is not allowed (c2h_timeout_ms=<n>, h2c_timeout_ms=<n>, 1 to 600000, each once)",
                w
            ));
        }
        seen.push(key);
    }
    Ok(())
}

/// `mask.map.<key>` as oos-ui takes it (units.rs `mask_map_from`: one of `MASK_MAP_KEYS`, the value through
/// `mask::Map::set`).
fn mask_map(k: &str, v: &str) -> Result<(), String> {
    let key = &k["mask.map.".len()..];
    if !MASK_MAP_KEYS.contains(&key) {
        return Err(format!("{} is not a key OOS reads (mask.map.{{{}}})", k, MASK_MAP_KEYS.join(",")));
    }
    oos_hal::dho::mask::Map::default().set(&format!("{}={}", key, v)).map_err(|e| format!("{}: {}", k, e))
}

fn main() {
    let mut args: Vec<String> = std::env::args().skip(1).collect();
    let mut name = None;
    if let Some(i) = args.iter().position(|a| a == "--name") {
        if i + 1 < args.len() {
            name = Some(args.remove(i + 1));
            args.remove(i);
        }
    }
    if args.len() != 1 || args[0].starts_with('-') {
        eprintln!("usage: oos-system-conf-check FILE [--name NAME]   (board family {})", BOARD);
        std::process::exit(2);
    }
    let path = &args[0];
    let name = name.unwrap_or_else(|| path.clone());
    let raw = std::fs::read(path).unwrap_or_else(|e| {
        eprintln!("{}: {}", name, e);
        std::process::exit(1)
    });
    let Ok(text) = String::from_utf8(raw) else {
        eprintln!("{}: not UTF-8 text", name);
        std::process::exit(1)
    };
    let problems = check(&text, BOARD);
    for (n, p) in &problems {
        eprintln!("{}:{}: {}", name, n, p);
    }
    if !problems.is_empty() {
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::check;

    fn taken(board: &str, text: &str) {
        let p = check(text, board);
        assert!(p.is_empty(), "{:?} refused on {}: {:?}", text, board, p);
    }

    fn refused(board: &str, text: &str, says: &str) {
        let p = check(text, board);
        assert!(p.iter().any(|(_, m)| m.contains(says)), "{:?} on {}: expected {:?}, got {:?}", text, board, says, p);
    }

    // what OOS takes: the switches in every spelling its readers share, an empty eth.mac, the documented examples
    #[test]
    fn takes_what_oos_takes() {
        for b in ["mho", "dho"] {
            for v in ["on", "off", "true", "false", "1", "0"] {
                for k in ["remote.ssh", "ssh.password", "usb.net", "remote.web", "ntp"] {
                    taken(b, &format!("{} = {}\n", k, v));
                }
            }
            taken(b, "eth.mac =\n");
            taken(b, "eth.mac = cid\n");
            taken(b, "eth.mac = vendor\n");
            taken(b, "eth.mac = 02:00:00:00:00:01\n");
            taken(b, "net.ipv6 = on\n");
            taken(b, "net.ipv6 = off\n");
            taken(b, "net.allow = 192.0.2.0/24, fd00::/8 onlink6 192.0.2.7\n");
            taken(b, "net.allow =\n");
            taken(b, "usb.net.prefix = 10.9.9.8/29\n");
            taken(b, "usb.net.prefix = 10.9.9.16\n");
            taken(b, "tz = CET-1CEST,M3.5.0,M10.5.0/3  # Berlin\n");
            taken(b, "tz = dhcp\ntz.fallback = UTC0\n");
            taken(b, "net.name = Bench-1\nbacklight = 80\ngraphics = cpu\nfeatures.off = bode\n");
            taken(b, "xdma.params = c2h_timeout_ms=20000 h2c_timeout_ms=5\n");
            taken(b, "acq.compress = on\nacq.interp = fast\nautoset.levels = unit\nperf.place = on\n");
            taken(b, "# a comment\n\n   # another\n");
        }
        taken("dho", "mask.map.domain = readout\nmask.map.cols = raw:4:2\nzone.batch = 1000\nacq.frame0 = keep\n");
    }

    // what OOS rejects or ignores
    #[test]
    fn refuses_what_oos_discards() {
        let b = "mho";
        refused(b, "tz = Europe/Amsterdam\n", "tz: \"Europe/Amsterdam\" not taken");
        refused(b, "usb.net.prefix = 10.9.9.9/29\n", "usb.net.prefix = \"10.9.9.9/29\"");
        refused(b, "usb.net.prefix = 10.9.9.8/28\n", "usb.net.prefix = \"10.9.9.8/28\"");
        refused(b, "usb.net.prefix = 10.9.9.8/029\n", "usb.net.prefix");
        refused(b, "usb.net.prefix =\n", "usb.net.prefix");
        refused(b, "net.allow = 192.0.2.0/abc\n", "192.0.2.0/abc");
        refused(b, "net.allow = 192.0.2.0/\n", "192.0.2.0/");
        refused(b, "net.allow = 192.0.2.0/+24\n", "192.0.2.0/+24");
        refused(b, "net.allow = ::ffff:192.0.2.1\n", "::ffff:192.0.2.1");
        refused(b, "net.allow = 2001:db8:::1\n", "2001:db8:::1");
        refused(b, "net.ipv6 = true\n", "oos-ui and rcS take only `on`");
        refused(b, "remote.ssh = yes\n", "remote.ssh: \"yes\" not taken");
        refused(b, "eth.mac = 01:00:00:00:00:00\n", "eth.mac");
        refused(b, "eth.mac = 00:00:00:00:00:00\n", "eth.mac");
        refused(b, "net.name = -x\n", "net.name");
        refused(b, "backlight = 5\n", "backlight");
        refused(b, "xdma.params = c2h_timeout_ms=0\n", "xdma.params");
        refused(b, "xdma.params = c2h_timeout_ms=01\n", "xdma.params");
        refused(b, "xdma.params = h2c_timeout_ms=01000\n", "xdma.params");
        refused(b, "acq.compress = true\n", "only `on` switches it on");
        refused(b, "remote.shh = on\n", "remote.shh is not a key OOS reads");
        // the USB instrument is out of OOS again (acc7b54d): nothing reads its switch
        refused(b, "usb.tmc = on\n", "usb.tmc is not a key OOS reads");
        refused(b, "remote.telnet = on\n", "drops it");
        refused(b, "net allow 192.0.2.0/24\n", "not key = value");
        refused(b, "remote.ssh = on\nremote.ssh = off\n", "given again");
        refused(b, "mask.map.domain = readout\n", "only on the DHO800/DHO900");
        refused(b, "zone.batch = 4\n", "only on the DHO800/DHO900");
        refused("dho", "mask.map.foo = 1\n", "mask.map.foo is not a key OOS reads");
        refused("dho", "mask.map.domain = sideways\n", "mask.map.domain");
        refused("dho", "zone.batch = 0\n", "zone.batch");
    }
}
