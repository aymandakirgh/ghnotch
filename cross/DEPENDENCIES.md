# cross/ dependency licences (X0, 2026-12-13)

Policy: permissive only (docs/LICENSING-POLICY.md). No GPL dependency was found.

## Direct dependencies

| Dependency | Pinned | Licence |
|---|---|---|
| tauri | =2.13.1 | Apache-2.0 OR MIT |
| tauri-build | =2.8.1 | Apache-2.0 OR MIT |
| starship-battery (ghn-core) | 0.12.0 | ISC |
| reqwest (ghn-core, rustls, no OpenSSL) | 0.13.5 | MIT OR Apache-2.0 |
| rustls (ghn-core) | 0.23 | Apache-2.0 OR ISC OR MIT |
| ring (ghn-core feature `tls-ring`, and tests) | 0.17.14 | Apache-2.0 AND ISC |
| tokio (ghn-core) | 1.54 | MIT |
| keyring (ghn-core, Windows and Linux only; pulls windows-native-keyring-store, zbus-secret-service-keyring-store, keyring-core, all MIT OR Apache-2.0, no libdbus) | 4.2.0 | MIT OR Apache-2.0 |
| unicode-normalization (ghn-core, history duplicate check matches Swift string equality) | 0.1.26 | (MIT OR Apache-2.0) AND Unicode-3.0 |
| base64 (ghn-core, tests only) | 0.23 | MIT OR Apache-2.0 |
| serde, serde_json | 1 | MIT OR Apache-2.0 |
| libloading (ghn-linux, Linux only) | 0.9.1 | ISC |
| x11rb (ghn-linux, Linux only; pulls gethostname 1.1.0 Apache-2.0, x11rb-protocol, rustix) | 0.13.2 | MIT OR Apache-2.0 |
| zbus (ghn-linux, Linux only, features `tokio` and `proxy`; MPRIS now playing, pure Rust, no libdbus) | 6.6.0 | MIT |
| tokio (ghn-linux, Linux only, `rt` `sync` `time` `macros`) | 1.54 | MIT |
| futures-util (ghn-linux, Linux only, stream `next`) | 0.3 | MIT OR Apache-2.0 |
| reqwest, rustls (ghn-linux, Linux only; remote cover art, no crypto provider of their own) | 0.13.5, 0.23 | MIT OR Apache-2.0; Apache-2.0 OR ISC OR MIT |
| tauri-plugin-single-instance (src-tauri) | =2.5.5 | Apache-2.0 OR MIT |
| tauri-plugin-autostart (src-tauri, Settings autostart; pulls auto-launch 0.6.1, MIT) | =2.7.0 | Apache-2.0 OR MIT |
| gtk (src-tauri, Linux only; already in the graph through Tauri) | 0.19 | MIT |
| react, react-dom | 19.3.1 | MIT |
| @tauri-apps/api | 2.13.0 | Apache-2.0 OR MIT |
| @tauri-apps/cli | 2.13.1 | Apache-2.0 OR MIT |
| vite, vitest | 8.4.2, 5.1.2 | MIT |
| @vitejs/plugin-react | 6.3.1 | MIT |
| typescript | 7.0.2 | Apache-2.0 |
| @playwright/test | 1.66.0 | Apache-2.0 |
| windows (ghn-windows, Windows target only) | 0.62 | MIT OR Apache-2.0 |
| @types/node, @types/react, @types/react-dom | 26.6.12, 19.3.3, 19.3.0 | MIT |

## Full Rust graph (`cargo metadata --all-features`)

| Licence expression | Crates |
|---|---|
| MIT OR Apache-2.0 | 166 |
| MIT | 98 |
| Apache-2.0 OR MIT | 34 |
| Unicode-3.0 | 18 |
| Zlib OR Apache-2.0 OR MIT | 15 |
| MIT/Apache-2.0 | 10 |
| MPL-2.0 | 5 |
| Unlicense OR MIT | 4 |
| Apache-2.0/MIT | 3 |
| Apache-2.0 WITH LLVM-exception OR Apache-2.0 OR MIT | 3 |
| BSD-3-Clause | 2 |
| Zlib | 2 |
| MIT OR Zlib OR Apache-2.0 | 2 |
| BSD-3-Clause OR MIT OR Apache-2.0 | 2 |
| MIT OR Apache-2.0 OR LGPL-2.1-or-later | 2 |
| MIT OR Apache-2.0 OR Zlib | 2 |
| Unlicense/MIT | 2 |
| Apache-2.0 | 2 |
| 0BSD OR MIT OR Apache-2.0 | 1 |
| BSD-3-Clause AND MIT | 1 |
| BSD-3-Clause/MIT | 1 |
| Apache-2.0 AND MIT | 1 |
| CC0-1.0 OR MIT-0 OR Apache-2.0 | 1 |
| Apache-2.0 / MIT | 1 |
| ISC | 1 |
| Apache-2.0 WITH LLVM-exception | 1 |
| (MIT OR Apache-2.0) AND Unicode-3.0 | 1 |

Only crates whose expression offers a permissive choice contain "LGPL"; each can be taken under
MIT or Apache-2.0. Regenerate this table when a slice adds a dependency.

Linux system libraries are never linked by us: libgtk-layer-shell, GTK 3, GDK and cairo are
resolved at runtime with libloading (LGPL rule, ARCHITECTURE 8.1).
