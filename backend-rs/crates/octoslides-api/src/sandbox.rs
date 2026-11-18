//! Runs one command in a fresh OctoSlides sandbox container (the same image as
//! the web: infra/octoslides-sandbox). The model's scripts only ever run here.
//!
//! Per job: no network, read-only root filesystem (only /work and a /tmp tmpfs
//! are writable), uid 10001 with every capability dropped, memory/CPU/pid and
//! wall-clock limits, nothing from this process's environment passed in.

use std::path::Path;
use std::sync::Arc;
use std::time::{Duration, Instant};

use tokio::io::AsyncReadExt;
use tokio::process::Command;
use tokio::sync::Semaphore;

use crate::cancel::Cancel;

const OUTPUT_CAP: usize = 48 * 1024;

#[derive(Debug, Clone)]
pub struct SandboxResult {
    pub exit_code: Option<i32>,
    pub stdout: String,
    pub stderr: String,
    pub timed_out: bool,
    pub duration: Duration,
}

impl SandboxResult {
    pub fn ok(&self) -> bool {
        self.exit_code == Some(0) && !self.timed_out
    }

    /// JSON for the model: exit code, time and the tails of the output.
    pub fn report(&self, limit: usize) -> String {
        let tail = |s: &str| {
            let s = s.trim();
            if s.len() > limit {
                let mut i = s.len() - limit;
                while !s.is_char_boundary(i) {
                    i += 1;
                }
                format!("…{}", &s[i..])
            } else {
                s.to_string()
            }
        };
        serde_json::json!({
            "exitCode": self.exit_code,
            "timedOut": self.timed_out,
            "seconds": (self.duration.as_millis() as f64 / 100.0).round() / 10.0,
            "stdout": tail(&self.stdout),
            "stderr": tail(&self.stderr),
        })
        .to_string()
    }
}

#[derive(Clone)]
pub struct Sandbox {
    image: String,
    slots: Arc<Semaphore>,
}

pub struct Limits {
    pub timeout: Duration,
    pub memory_mb: u32,
    pub cpus: f32,
}

impl Default for Limits {
    fn default() -> Self {
        Self { timeout: Duration::from_secs(60), memory_mb: 1024, cpus: 1.5 }
    }
}

impl Sandbox {
    pub fn new(image: String, slots: usize) -> Self {
        Self { image, slots: Arc::new(Semaphore::new(slots.max(1))) }
    }

    pub async fn run(&self, work_dir: &Path, argv: &[&str], limits: Limits, stop: Option<&Cancel>) -> SandboxResult {
        let started = Instant::now();
        let cancelled = |stderr: &str| SandboxResult { exit_code: None, stdout: String::new(), stderr: stderr.into(), timed_out: false, duration: started.elapsed() };
        if stop.is_some_and(Cancel::is_cancelled) {
            return cancelled("cancelled");
        }
        let _permit = self.slots.acquire().await.expect("semaphore open");
        let name = format!("octoslides-{}", uuid::Uuid::new_v4());
        let mut cmd = Command::new("docker");
        cmd.args(["run", "--rm", "--name", &name, "--network", "none", "--read-only", "--tmpfs", "/tmp:rw,size=512m,mode=1777"])
            .args(["--memory", &format!("{}m", limits.memory_mb), "--memory-swap", &format!("{}m", limits.memory_mb)])
            .args(["--cpus", &limits.cpus.to_string(), "--pids-limit", "256", "--cap-drop", "ALL", "--security-opt", "no-new-privileges"])
            .args(["--user", "10001:10001", "--env", "HOME=/tmp/home"])
            .arg("-v")
            .arg(format!("{}:/work:rw", work_dir.display()))
            .args(["-w", "/work", &self.image])
            .args(argv)
            // only PATH reaches the docker CLI; nothing reaches the container
            .env_clear()
            .env("PATH", std::env::var("PATH").unwrap_or_else(|_| "/usr/bin:/bin".into()))
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::piped())
            .stderr(std::process::Stdio::piped())
            .kill_on_drop(true);
        let mut child = match cmd.spawn() {
            Ok(c) => c,
            Err(e) => return cancelled(&format!("could not start docker: {e}")),
        };
        let out = child.stdout.take().expect("piped");
        let err = child.stderr.take().expect("piped");
        let read = |mut r: Box<dyn tokio::io::AsyncRead + Unpin + Send>| async move {
            let mut buf = Vec::new();
            let mut chunk = [0u8; 8192];
            loop {
                match r.read(&mut chunk).await {
                    Ok(0) | Err(_) => break,
                    Ok(n) => {
                        if buf.len() < OUTPUT_CAP {
                            buf.extend_from_slice(&chunk[..n]);
                        }
                    }
                }
            }
            let mut s = String::from_utf8_lossy(&buf).to_string();
            if buf.len() >= OUTPUT_CAP {
                s.push_str("\n…[output truncated]");
            }
            s
        };
        let out_task = tokio::spawn(read(Box::new(out)));
        let err_task = tokio::spawn(read(Box::new(err)));

        let kill = |name: String| async move {
            let _ = Command::new("docker").args(["kill", &name]).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).status().await;
        };
        let mut timed_out = false;
        let status = tokio::select! {
            s = child.wait() => s.ok(),
            _ = tokio::time::sleep(limits.timeout) => { timed_out = true; kill(name.clone()).await; child.wait().await.ok() }
            _ = async { match stop { Some(c) => c.cancelled().await, None => std::future::pending().await } } => { kill(name.clone()).await; child.wait().await.ok() }
        };
        let stdout = out_task.await.unwrap_or_default();
        let stderr = err_task.await.unwrap_or_default();
        SandboxResult { exit_code: status.and_then(|s| s.code()), stdout, stderr, timed_out, duration: started.elapsed() }
    }
}
