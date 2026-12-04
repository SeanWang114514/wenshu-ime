use std::{env, path::PathBuf, process::Command};

fn main() {
    if env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") {
        return;
    }
    println!("cargo:rerun-if-changed=app.rc");
    println!("cargo:rerun-if-changed=app.ico");
    println!("cargo:rerun-if-env-changed=LLVM_RC");
    println!("cargo:rerun-if-env-changed=WINDIRES");

    let gnu = env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("gnu");
    let resource = PathBuf::from(env::var_os("OUT_DIR").unwrap()).join(if gnu {
        "app_res.o"
    } else {
        "app.res"
    });

    // gnu 目标的链接器是 GNU ld，它只吃 COFF 对象，不吃 Win32 .res；
    // 所以交叉编译时改用 windres -O coff，msvc 目标仍走 llvm-rc。
    let status = if gnu {
        let compiler = env::var_os("WINDIRES").unwrap_or_else(|| "windres".into());
        Command::new(compiler)
            .args(["-O", "coff", "-I", "."])
            .arg("-i")
            .arg("app.rc")
            .arg("-o")
            .arg(&resource)
            .status()
            .expect("Run windres (install mingw-w64 or set WINDIRES)")
    } else {
        let compiler = env::var_os("LLVM_RC").unwrap_or_else(|| {
            env::var_os("ProgramFiles")
                .map(PathBuf::from)
                .map(|dir| dir.join("LLVM/bin/llvm-rc.exe"))
                .filter(|path| path.is_file())
                .unwrap_or_else(|| PathBuf::from("llvm-rc"))
                .into_os_string()
        });
        Command::new(compiler)
            .args(["/no-preprocess", "/FO"])
            .arg(&resource)
            .arg("app.rc")
            .status()
            .expect("Run llvm-rc (install LLVM or set LLVM_RC)")
    };
    assert!(status.success(), "resource compiler failed: {status}");
    println!("cargo:rustc-link-arg={}", resource.display());
}
