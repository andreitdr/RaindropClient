//! Compiles the UI. Debug builds keep the names of its elements, which the tests find them by.

/// The compiler goes as deep as the UI is nested, and Windows gives a program's first thread very little for that.
const STACK: usize = 256 << 20;

fn main() {
    // What Windows shows of a program: in its folder, in the task manager, and above its notifications.
    #[cfg(windows)]
    winresource::WindowsResource::new()
        .set_icon("raindrop.ico")
        .set("ProductName", "Raindrop")
        .set("FileDescription", "Raindrop")
        .compile()
        .expect("the program's icon and name");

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
