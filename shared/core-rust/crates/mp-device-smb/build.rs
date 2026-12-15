use std::{env, path::PathBuf};

/// 链接由目标平台工具链构建的 libbluray、UDF 和描述符适配层。
fn main() {
    println!("cargo:rerun-if-env-changed=MOVIEPILOT_BLURAY_LIB_DIR");
    if env::var_os("CARGO_FEATURE_BLURAY").is_none() {
        return;
    }
    let directory = PathBuf::from(
        env::var_os("MOVIEPILOT_BLURAY_LIB_DIR").expect("build the target Blu-ray libraries first"),
    );
    for library in ["moviepilot_bluray", "bluray", "udfread"] {
        println!(
            "cargo:rerun-if-changed={}",
            directory.join(format!("lib{library}.a")).display()
        );
        println!("cargo:rustc-link-lib=static={library}");
    }
    println!("cargo:rustc-link-search=native={}", directory.display());
    if env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("macos") {
        println!("cargo:rustc-link-lib=framework=CoreFoundation");
        println!("cargo:rustc-link-lib=framework=DiskArbitration");
    }
}
