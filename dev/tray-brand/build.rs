use std::{env as e,path::PathBuf,process::Command};
fn main(){println!("cargo:rerun-if-changed=app.rc");for name in ["brand","zh","en","caps"] {println!("cargo:rerun-if-changed=src/{name}.ico");}
let out=PathBuf::from(e::var_os("OUT_DIR").unwrap()).join("app_res.o");
let s=Command::new(e::var_os("WINDIRES").unwrap_or("windres".into())).args(["-O","coff","-I","."]).arg("-i").arg("app.rc").arg("-o").arg(&out).status().expect("windres");assert!(s.success());println!("cargo:rustc-link-arg={}",out.display());}
