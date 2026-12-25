#!/bin/bash
# just netcheck: the app never connects to the internet (docs/PLAN.md C.3). Networking APIs may
# appear only under app/Sources/Link/ (the local device link, M9), and so may the SCLink package
# that wraps them. Each grep must print nothing.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1
FAIL=0
hit() { if [ -n "$2" ]; then echo "netcheck: $1"; echo "$2"; FAIL=1; fi; }
hit "networking API outside app/Sources/Link" "$(grep -rnI -E 'import (Network|SCLink|SCLinkProtocol)\b|NWConnection|NWListener|NWBrowser|NetService|CFSocket|import MultipeerConnectivity' app/Sources app/Shared app/Broadcast app/Widgets --include='*.swift' | grep -v '^app/Sources/Link/' | grep -v '^app/Sources/EngineFFI/')"
hit "Bonjour browsing in tests (trap 22)" "$(grep -rnI -E 'NWBrowser|LinkBrowser' app/Tests app/UITests --include='*.swift')"
hit "URL loading or web requests" "$(grep -rnI -E 'URLSession|URLRequest|NSURLConnection|CFNetwork|WKWebView|SFSafariViewController|https?://' app/Sources app/Shared app/Broadcast app/Widgets app/Tests app/UITests --include='*.swift' | grep -v '^app/Sources/EngineFFI/' | grep -v 'http://www.apache.org\|mozilla.org/MPL' )"
hit "Rust networking" "$(grep -rnI -E 'std::net|TcpStream|UdpSocket|reqwest|ureq|hyper|tokio::net' rust/sc-mobile/src rust/sc-mobile/tests)"
if [ -f rust/Cargo.lock ]; then
  hit "HTTP client crates in rust/Cargo.lock" "$(grep -E '^name = "(reqwest|ureq|hyper|isahc|curl|attohttpc|surf)"' rust/Cargo.lock)"
fi
[ "$FAIL" = 0 ] && echo "netcheck: ok"
exit "$FAIL"
