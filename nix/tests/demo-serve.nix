# `nix run .#demo` in the sandbox (loopback only): the native oos-ui serves the web remote and answers *IDN? on the
# SCPI socket, and the store folder is made under XDG_STATE_HOME. The ports are other than the defaults.
{ hostPkgs, demo }:
hostPkgs.runCommand "demo-serve"
  {
    nativeBuildInputs = [
      hostPkgs.curl
      hostPkgs.python3
    ];
  }
  ''
    set -euo pipefail
    export HOME=$TMPDIR XDG_STATE_HOME=$TMPDIR/state
    ${demo} --web-port 18080 --scpi-port 15555 --hislip-port 14880 > demo.log 2>&1 &
    pid=$!
    trap 'kill $pid 2>/dev/null || true' EXIT
    for _ in $(seq 60); do
      curl -sf http://127.0.0.1:18080/ -o page.html && break
      kill -0 $pid || { cat demo.log; echo "oos-demo ended"; exit 1; }
      sleep 1
    done
    cat demo.log
    grep -q "<title>OOS remote</title>" page.html || { echo "no OOS web remote on port 18080"; exit 1; }
    python3 - <<'EOF' | tee idn.txt
    import socket
    s = socket.create_connection(("127.0.0.1", 15555), 5)
    s.sendall(b"*IDN?\n")
    print(s.makefile().readline().strip())
    EOF
    grep -q "^OOS," idn.txt || { echo "*IDN? not answered by OOS"; exit 1; }
    [ -d "$XDG_STATE_HOME/oos-demo" ] || { echo "no store folder $XDG_STATE_HOME/oos-demo"; exit 1; }
    mkdir $out
    cp demo.log idn.txt $out/
  ''
