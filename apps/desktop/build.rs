//! Compiles the UI. Debug builds keep the names of its elements, which the tests find them by.

/// The compiler goes as deep as the UI is nested, and Windows gives a program's first thread very little for that.
const STACK: usize = 256 << 20;

fn main() {
    // What Windows shows of a program: in its folder, in the task manager, and above its notifications.
    #[cfg(windows)]
    {
        println!("cargo::rerun-if-env-changed=RAINDROP_VERSION");
        let version = std::env::var("RAINDROP_VERSION").or_else(|_| std::env::var("CARGO_PKG_VERSION"));
        let version = version.expect("Cargo names one");
        let mut parts = version.split('.').map(|part| part.parse::<u64>().unwrap_or_default());
        let number = (0..4).fold(0, |number, _| number << 16 | parts.next().unwrap_or_default());
        winresource::WindowsResource::new()
            .set_icon("raindrop.ico")
            .set("ProductName", "Raindrop")
            .set("FileDescription", "Raindrop")
            .set("ProductVersion", &version)
            .set("FileVersion", &version)
            .set_version_info(winresource::VersionInfo::PRODUCTVERSION, number)
            .set_version_info(winresource::VersionInfo::FILEVERSION, number)
            .compile()
            .expect("the program's icon and name");
    }

    let compiling = std::thread::Builder::new().stack_size(STACK).spawn(compile);
    compiling.expect("a thread").join().expect("the UI compiles");
}

fn compile() {
    let debug = std::env::var("PROFILE").is_ok_and(|profile| profile == "debug");
    let config = slint_build::CompilerConfiguration::new()
        .with_style("fluent".into())
        .with_debug_info(debug);
    slint_build::compile_with_config("ui/main.slint", config).expect("the UI compiles");
}
