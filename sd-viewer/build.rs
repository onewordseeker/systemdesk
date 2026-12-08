fn main() {
    println!("cargo:rerun-if-env-changed=SD_UPDATE_CHANNEL");
    println!("cargo:rerun-if-changed=../res/icon.ico");
    // the same switch as the app's own (see ../build.rs): a test build only ever opens the test portal
    let portal = match std::env::var("SD_UPDATE_CHANNEL").as_deref() {
        Ok("test") => "https://test.enterprise.systemdesk.net",
        _ => "https://enterprise.systemdesk.net",
    };
    println!("cargo:rustc-env=SD_PORTAL_URL={portal}");

    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        let mut resource = winresource::WindowsResource::new();
        resource
            .set_icon("../res/icon.ico")
            .set("ProductName", "SystemDesk")
            .set("FileDescription", "SystemDesk Viewer")
            .set("OriginalFilename", "SystemDeskViewer.exe")
            .set("LegalCopyright", "SystemDesk");
        if let Err(error) = resource.compile() {
            println!("cargo:warning=the icon and version details were not added: {error}");
        }
    }
}
