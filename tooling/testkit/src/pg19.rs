//! Isolated PostgreSQL 19 test server harness.

use std::net::{SocketAddr, TcpStream};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

use erp_sdk_core::PrefixedUlid;

const RUN_WHILE_ATTACHED: &str = r#"
exec 3<&0
docker-entrypoint.sh postgres "$@" </dev/null 3<&- &
server=$!
(
    IFS= read -r unused <&3 || :
    kill -INT "$server" 2>/dev/null || exit 0
    sleep 5
    kill -KILL "$server" 2>/dev/null || :
) &
wait "$server"
"#;

/// Isolated PostgreSQL 19 test server.
pub struct TestPg19 {
    container: String,
    docker: Child,
    port: u16,
    /// Initial database name.
    pub src_db: String,
}

impl TestPg19 {
    /// Start an isolated server for the selected database and bootstrap profile.
    pub fn start(tag: &str, database: &str, password: &str) -> Result<Self, String> {
        Self::start_with_settings(tag, database, password, &[])
    }

    /// Start a server with additional PostgreSQL configuration settings (`name=value`).
    pub fn start_with_settings(
        tag: &str,
        database: &str,
        password: &str,
        settings: &[&str],
    ) -> Result<Self, String> {
        let id = PrefixedUlid::generate("tst").map_err(|e| e.to_string())?;
        let container = format!("axioma-{tag}-{id}");
        let docker = Command::new("docker")
            .args([
                "run",
                "--rm",
                "-i",
                "--attach",
                "stdin",
                "--attach",
                "stdout",
                "--name",
                &container,
                "-e",
                &format!("POSTGRES_PASSWORD={password}"),
                "-e",
                &format!("POSTGRES_DB={database}"),
                "-p",
                "127.0.0.1::5432",
                "postgres:19.0-trixie",
                "sh",
                "-c",
                RUN_WHILE_ATTACHED,
                "postgres-fixture",
                "-c",
                "password_encryption=scram-sha-256",
                "-c",
                "jit=off",
                "-c",
                "timezone=UTC",
            ])
            .args(settings.iter().flat_map(|setting| ["-c", *setting]))
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .spawn()
            .map_err(|e| format!("docker run failed: {e}"))?;
        let mut server = Self {
            container,
            docker,
            port: 0,
            src_db: database.to_owned(),
        };
        server.port = server.wait_for_port()?;
        server.wait_for_ready()?;
        Ok(server)
    }

    /// TCP port on `127.0.0.1` mapped to PostgreSQL `5432`.
    #[must_use]
    pub const fn port(&self) -> u16 {
        self.port
    }

    /// Connection URL for `database` with `password`.
    #[must_use]
    pub fn url(&self, database: &str, password: &str) -> String {
        format!(
            "postgres://postgres:{password}@127.0.0.1:{}/{database}",
            self.port
        )
    }

    fn wait_for_port(&mut self) -> Result<u16, String> {
        let deadline = Instant::now() + Duration::from_secs(30);
        while Instant::now() < deadline {
            if let Ok(Some(status)) = self.docker.try_wait() {
                return Err(format!("docker exited early: {status}"));
            }
            if let Ok(out) = Command::new("docker")
                .args(["port", &self.container, "5432/tcp"])
                .output()
                && out.status.success()
            {
                let text = String::from_utf8_lossy(&out.stdout);
                if let Some(port) = text
                    .lines()
                    .next()
                    .and_then(|line| line.rsplit(':').next())
                    .and_then(|raw| raw.trim().parse::<u16>().ok())
                {
                    return Ok(port);
                }
            }
            std::thread::sleep(Duration::from_millis(100));
        }
        Err("timed out waiting for docker port".to_owned())
    }

    fn wait_for_ready(&self) -> Result<(), String> {
        let addr = SocketAddr::from(([127, 0, 0, 1], self.port));
        let deadline = Instant::now() + Duration::from_secs(30);
        while Instant::now() < deadline {
            if TcpStream::connect_timeout(&addr, Duration::from_millis(200)).is_ok() {
                return Ok(());
            }
            std::thread::sleep(Duration::from_millis(100));
        }
        Err("timed out waiting for postgres tcp".to_owned())
    }
}

impl Drop for TestPg19 {
    fn drop(&mut self) {
        let _ = self.docker.stdin.take();
        let _ = Command::new("docker")
            .args(["rm", "-f", &self.container])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
        let _ = self.docker.wait();
    }
}
