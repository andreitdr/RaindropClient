//! A throwaway RaindropServer with an empty database.

use std::{
    fs,
    io::{BufRead, BufReader, ErrorKind, Read, Write},
    net::{SocketAddr, TcpListener},
    path::{Path, PathBuf},
    process::{Child, ChildStdin, Command, Stdio},
    sync::{Arc, Mutex},
    thread,
    time::{Duration, Instant},
};

const STARTING: Duration = Duration::from_secs(30);

/// A port that was free may be another program's by the time the server asks for it.
const TRIES: usize = 3;

pub struct RaindropServer {
    process: Child,
    console: ChildStdin,
    log: Arc<Mutex<Vec<String>>>,
    port: u16,
    folder: PathBuf,
}

impl RaindropServer {
    /// Starts the server `tool/test-server.sh` built, or returns `None` when there is none. `settings` replace those of
    /// its `raindrop.json`, such as `("recoveryWaitDays", "0.0002")` or `("notifications.enabled", "true")`.
    pub fn start(settings: &[(&str, &str)]) -> Option<Self> {
        crate::print_log();
        let built = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../target/test-server");
        if !built.is_dir() {
            eprintln!("skipped: run tool/test-server.sh first");
            return None;
        }
        for attempt in 1.. {
            match Self::start_on_some_port(&built, settings) {
                Ok(server) => return Some(server),
                Err(why) if attempt < TRIES => eprintln!("the server did not start, and is started again: {why}"),
                Err(why) => panic!("the server did not start: {why}"),
            }
        }
        None
    }

    fn start_on_some_port(built: &Path, settings: &[(&str, &str)]) -> Result<Self, String> {
        // The server keeps its settings beside itself, so each gets a copy of its own. Tests that run at once may be
        // given the same free port, and the first to make its folder has it.
        let (port, folder) = loop {
            let free = TcpListener::bind("127.0.0.1:0").and_then(|listener| listener.local_addr());
            let port = free.expect("a free port").port();
            let folder = built.with_file_name(format!("test-server-{port}"));
            match fs::create_dir(&folder) {
                Ok(()) => break (port, folder),
                Err(error) if error.kind() == ErrorKind::AlreadyExists => {}
                Err(error) => panic!("no folder for the server: {error}"),
            }
        };
        fs::create_dir(folder.join("data")).expect("a folder for its data");
        for file in fs::read_dir(built).expect("the built server").flatten() {
            if file.path().is_file() && file.file_name() != "raindrop.json" {
                fs::hard_link(file.path(), folder.join(file.file_name())).expect("a link to the server's file");
            }
        }
        let mut config = fs::read_to_string(built.join("raindrop.json")).expect("the server's settings");
        // Many people sign up from this one address.
        for (name, value) in [("anonymousRequestsPerMinute", "0")].iter().chain(settings) {
            config = with_setting(&config, name, value);
        }
        fs::write(folder.join("raindrop.json"), config).expect("the server's settings");

        Self::run(folder, port)
    }

    /// Fails with what the server said, if it ends or takes too long.
    fn run(folder: PathBuf, port: u16) -> Result<Self, String> {
        let data = |name: &str| folder.join("data").join(name);
        let mut process = Command::new(folder.join(format!("ServerCli{}", std::env::consts::EXE_SUFFIX)))
            .env("RAINDROP_URLS", format!("https://127.0.0.1:{port}"))
            .env("RAINDROP_TLS_CERTIFICATE_PATH", data("raindrop.pfx"))
            .env("RAINDROP_TLS_IDENTITY_KEY_PATH", data("server-identity.key"))
            .env("RAINDROP_DB_PROVIDER", "sqlite")
            .env(
                "RAINDROP_DB_CONNECTION_STRING",
                format!("Data Source={}", data("raindrop.db").display()),
            )
            .env("RAINDROP_ATTACHMENTS_PATH", data("attachments"))
            // On a Mac it makes a keychain for its certificate there, and leaves it behind.
            .env("TMPDIR", folder.join("data"))
            .env("RAINDROP_DASHBOARD_ENABLED", "false")
            .env("RAINDROP_RATE_LIMITS_ENABLED", "false")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .expect("the server starts");
        let log = Arc::new(Mutex::new(Vec::new()));
        let output: Box<dyn Read + Send> = Box::new(process.stdout.take().expect("its output"));
        let errors: Box<dyn Read + Send> = Box::new(process.stderr.take().expect("its errors"));
        for source in [output, errors] {
            let kept = log.clone();
            thread::spawn(move || {
                for line in BufReader::new(source).lines().map_while(Result::ok) {
                    kept.lock().expect("the log").push(line);
                }
            });
        }
        let mut server = Self {
            console: process.stdin.take().expect("its console"),
            process,
            log,
            port,
            folder,
        };
        if server.wait_for("Raindrop server is running", STARTING).is_some() {
            return Ok(server);
        }
        server.stop();
        Err(format!("{:#?}", server.log.lock().expect("the log")))
    }

    /// Stops it and starts it again with what it had, but a new certificate, as an owner who renews it does.
    pub fn renew_certificate(&mut self) {
        self.stop();
        fs::remove_file(self.folder.join("data/raindrop.pfx")).expect("the old certificate goes");
        let folder = std::mem::take(&mut self.folder);
        *self = Self::run(folder, self.port).expect("the server starts again");
    }

    fn stop(&mut self) {
        let _ = self.process.kill();
        let _ = self.process.wait();
    }

    pub fn address(&self) -> SocketAddr {
        ([127, 0, 0, 1], self.port).into()
    }

    /// Types `line` into the server's console and returns the first new line of its output with `answer` in it.
    pub fn type_line(&mut self, line: &str, answer: &str) -> Option<String> {
        self.log.lock().expect("the log").clear();
        writeln!(self.console, "{line}").expect("the console takes it");
        self.wait_for(answer, Duration::from_secs(10))
    }

    fn wait_for(&mut self, text: &str, limit: Duration) -> Option<String> {
        let start = Instant::now();
        while start.elapsed() < limit && matches!(self.process.try_wait(), Ok(None)) {
            let line = self
                .log
                .lock()
                .expect("the log")
                .iter()
                .find(|line| line.contains(text))
                .cloned();
            if line.is_some() {
                return line;
            }
            thread::sleep(Duration::from_millis(20));
        }
        None
    }
}

impl Drop for RaindropServer {
    fn drop(&mut self) {
        self.stop();
        // Empty once another server has taken the folder over.
        if !self.folder.as_os_str().is_empty() {
            let _ = fs::remove_dir_all(&self.folder);
        }
    }
}

/// `config` (JSON with comments, so not parsed) with another value for the setting called `name`.
fn with_setting(config: &str, name: &str, value: &str) -> String {
    let start = name.split('.').fold(0, |from, part| {
        let part = format!("\"{part}\":");
        from + config[from..].find(&part).expect("the server has this setting") + part.len()
    });
    let end = start + config[start..].find([',', '\n']).expect("the end of the setting");
    format!("{} {value}{}", &config[..start], &config[end..])
}
