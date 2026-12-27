fn main() {
    println!("cargo:rerun-if-changed=assets");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") || !cfg!(windows) {
        return; // the resource compiler only runs on Windows
    }
    let mut r = winresource::WindowsResource::new();
    r.set_icon_with_id("assets/nearglass.ico", "1");
    r.set("ProductName", "Nearglass");
    r.set("FileDescription", "Nearglass");
    r.set_manifest_file("assets/app.manifest");
    r.compile().expect("compile resources");
}
