fn main() {
    #[cfg(target_os = "macos")]
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("macos") {
        println!("cargo:rerun-if-changed=src/mach.c");
        cc::Build::new().file("src/mach.c").compile("mach_metrics");
    }
}
