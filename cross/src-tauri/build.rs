use std::env;

fn main() {
    // Cross-check shim (ARCHITECTURE section 4): on a non-Windows host `tauri_build` needs
    // `llvm-rc` for a Windows target, which Command Line Tools do not ship. Under
    // GHN_CROSS_CHECK we skip it and emit what `generate_context!` would otherwise get from it.
    println!("cargo:rerun-if-env-changed=GHN_CROSS_CHECK");
    let target_os = env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    let host_is_windows = cfg!(windows);
    if target_os == "windows" && !host_is_windows && env::var_os("GHN_CROSS_CHECK").is_some() {
        let target = env::var("TARGET").unwrap_or_default();
        println!("cargo:rustc-env=TAURI_ENV_TARGET_TRIPLE={target}");
        println!("cargo:rustc-check-cfg=cfg(desktop)");
        println!("cargo:rustc-cfg=desktop");
        return;
    }
    tauri_build::build();
}
