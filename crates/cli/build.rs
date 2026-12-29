fn main() {
    println!("cargo:rerun-if-env-changed=VELARIA_LINUX_RUNPATH");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("linux")
        && std::env::var("VELARIA_LINUX_RUNPATH").as_deref() == Ok("1")
    {
        println!("cargo:rustc-link-arg-bin=story-cli=-Wl,-rpath,$ORIGIN:$ORIGIN/../lib");
    }
}
