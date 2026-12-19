use std::{env, path::PathBuf, process::Command};

/// 一个表示“成功”的退出状态（Windows 上 0 即成功）。
fn empty_status_success() -> std::process::ExitStatus {
    Command::new("cmd")
        .args(["/C", "exit", "0"])
        .status()
        .expect("spawn cmd to build success status")
}

/// 最小可链接的 COFF 对象：x64 机器类型 + 0 个节。
fn empty_coff_object() -> [u8; 20] {
    let mut header = [0u8; 20];
    header[0..2].copy_from_slice(&0x8664u16.to_le_bytes());
    // NumberOfSections(2..4)=0，其余字段为 0 即合法空对象。
    header
}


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
        match Command::new(&compiler)
            .args(["-O", "coff", "-I", "."])
            .arg("-i")
            .arg("app.rc")
            .arg("-o")
            .arg(&resource)
            .status()
        {
            Ok(status) => status,
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => {
                // 没有 mingw binutils：写一个合法的空 COFF 对象占位，图标丢失但可正常链接。
                println!(
                    "cargo:warning=windres 未安装，跳过图标资源（exe 无自定义图标）"
                );
                std::fs::write(&resource, empty_coff_object())
                    .expect("write placeholder coff object");
                // 视为成功：占位对象已写好。
                empty_status_success()
            }
            Err(err) => panic!("Run windres failed: {err}"),
        }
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
