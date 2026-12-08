//! What the bar icon shows, from the core's `status` (unread drops, attention, paused, …) and the
//! runner lock (a run going on). The core is asked again only when its database or settings
//! changed (file times), or once a minute; the lock is looked at every few seconds (cheap: a
//! small file and /proc/locks).
use crate::i18n::{tr, trf};
use crate::paths::Paths;
use std::path::PathBuf;
use std::time::{Duration, Instant, SystemTime};

/// The core's `status` (see the core's status.dart).
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Status {
    /// The core answered (false: not installed or broken: the plain icon, a note in the tooltip).
    pub known: bool,
    pub running: bool,
    pub unread: u64,
    pub attention: u64,
    pub paused: bool,
    pub background: bool,
    pub watches: u64,
    /// Drops waiting for their notification.
    pub pending: u64,
}

/// The JSON `maprisma-price-watch-core status` writes ({"ok": true, "status": {...}}).
pub fn parse_status(text: &str) -> Option<Status> {
    let v: serde_json::Value = serde_json::from_str(text).ok()?;
    if v.get("ok")?.as_bool() != Some(true) {
        return None;
    }
    let s = v.get("status")?;
    let flag = |k: &str| s.get(k).and_then(|x| x.as_bool()).unwrap_or(false);
    let count = |k: &str| s.get(k).and_then(|x| x.as_u64()).unwrap_or(0);
    Some(Status {
        known: true,
        running: flag("running"),
        unread: count("unread"),
        attention: count("attention"),
        paused: flag("paused"),
        background: flag("background"),
        watches: count("watches"),
        pending: count("pending_notifications"),
    })
}

/// The icon's state, most important first.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Look {
    /// A check runs (someone holds the runner lock).
    Running,
    /// New drops not read yet.
    Drops,
    /// Pause all is on: the timer checks nothing.
    Paused,
    /// Some watch's pages could not be read (blocked by robots.txt, failed).
    Attention,
    Idle,
}

pub fn look(s: &Status) -> Look {
    if s.running {
        Look::Running
    } else if s.unread > 0 {
        Look::Drops
    } else if s.paused {
        Look::Paused
    } else if s.attention > 0 {
        Look::Attention
    } else {
        Look::Idle
    }
}

/// Symbolic icons (currentColor + KDE's ColorScheme-Text); the running one ends in
/// `-active-symbolic` (Maprisma Shell tints those, as every Maprisma icon that is "on").
pub fn icon(look: Look) -> &'static str {
    match look {
        Look::Running => "io.github.ubruckhaus.CosmicMaprismaPriceWatch-running-active-symbolic",
        Look::Drops => "io.github.ubruckhaus.CosmicMaprismaPriceWatch-drops-symbolic",
        Look::Paused => "io.github.ubruckhaus.CosmicMaprismaPriceWatch-paused-symbolic",
        Look::Attention => "io.github.ubruckhaus.CosmicMaprismaPriceWatch-attention-symbolic",
        Look::Idle => "io.github.ubruckhaus.CosmicMaprismaPriceWatch-symbolic",
    }
}

pub const ALL_ICONS: [Look; 5] = [Look::Idle, Look::Running, Look::Drops, Look::Paused, Look::Attention];

/// Every text of this file, for the translation test (tools/i18n-keys reads the tr() calls).
pub const TEXTS: &[&str] = &[
    "Checking prices…",
    "{0} new drops",
    "1 new drop",
    "Checks are paused",
    "Pages of {0} watches could not be read",
    "Pages of 1 watch could not be read",
    "Watching {0} products",
    "Background checks are off",
    "Price Watch is not installed",
    "Open Price Watch",
    "Check all now",
    "Pause all checks",
    "Resume checks",
    "Settings…",
    "Quit tray",
];

/// The tooltip's lines: what goes on, then the counts.
pub fn status_lines(s: &Status) -> Vec<String> {
    if !s.known {
        return vec![tr("Price Watch is not installed")];
    }
    let mut lines = vec![];
    if s.running {
        lines.push(tr("Checking prices…"));
    }
    match s.unread {
        0 => {}
        1 => lines.push(tr("1 new drop")),
        n => lines.push(trf("{0} new drops", &[&n.to_string()])),
    }
    if s.paused {
        lines.push(tr("Checks are paused"));
    }
    match s.attention {
        0 => {}
        1 => lines.push(tr("Pages of 1 watch could not be read")),
        n => lines.push(trf("Pages of {0} watches could not be read", &[&n.to_string()])),
    }
    if lines.is_empty() {
        lines.push(trf("Watching {0} products", &[&s.watches.to_string()]));
    }
    if !s.background {
        lines.push(tr("Background checks are off"));
    }
    lines
}

/// Whether the bar process runs `deliver` now: drops are waiting, no run goes on (it delivers
/// itself), and the last time was at least a minute ago.
pub fn should_deliver(s: &Status, last: Option<Instant>, now: Instant) -> bool {
    s.known && s.pending > 0 && !s.running && last.is_none_or(|t| now.duration_since(t) >= Duration::from_secs(60))
}

/// Decides when to ask the core again: a watched file changed, or a minute went by.
pub struct Poller {
    paths: Paths,
    seen: Vec<Option<(SystemTime, u64)>>,
    asked: Option<Instant>,
    pub every: Duration,
    /// The runner lock's pid, read again only when the file changed.
    lock_pid: crate::stamp::Cached<Option<i64>>,
}

impl Poller {
    pub fn new(paths: Paths) -> Self {
        Poller { paths, seen: vec![], asked: None, every: Duration::from_secs(60), lock_pid: Default::default() }
    }

    fn stamps(&self) -> Vec<Option<(SystemTime, u64)>> {
        self.paths.watched().iter().map(|p: &PathBuf| std::fs::metadata(p).ok().and_then(|m| Some((m.modified().ok()?, m.len())))).collect()
    }

    /// Whether to run `status` now (and remembers that it was).
    pub fn due(&mut self, now: Instant) -> bool {
        let stamps = self.stamps();
        let changed = stamps != self.seen;
        let stale = self.asked.is_none_or(|t| now.duration_since(t) >= self.every);
        if changed || stale {
            self.seen = stamps;
            self.asked = Some(now);
            return true;
        }
        false
    }

    /// Whether a run is going on right now (the runner lock): the lock file is read again only
    /// when it changed, /proc/locks only while it names a pid.
    pub fn running(&mut self) -> bool {
        let lock = self.paths.lock();
        let pid = *self.lock_pid.get(&lock, crate::lock::pid);
        pid.is_some_and(|pid| std::fs::read_to_string("/proc/locks").is_ok_and(|t| crate::lock::flock_held_by(&t, pid)))
    }
}

/// Runs `status` (at most 10 s) and reads its answer; None when the core is missing or broken.
pub async fn read_status(programs: &crate::programs::Programs) -> Option<Status> {
    let c = programs.status();
    let run = tokio::process::Command::new(&c.program).args(&c.args).stdin(std::process::Stdio::null()).kill_on_drop(true).output();
    let out = tokio::time::timeout(Duration::from_secs(10), run).await.ok()?.ok()?;
    parse_status(&String::from_utf8_lossy(&out.stdout))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn status(f: impl FnOnce(&mut Status)) -> Status {
        let mut s = Status { known: true, background: true, watches: 3, ..Default::default() };
        f(&mut s);
        s
    }

    #[test]
    fn parsing() {
        let s = parse_status(r#"{"ok": true, "status": {"running": false, "unread": 2, "attention": 1, "paused": true, "background": true, "watches": 4, "last_batch": null}}"#).unwrap();
        assert_eq!(s, Status { known: true, running: false, unread: 2, attention: 1, paused: true, background: true, watches: 4, pending: 0 });
        assert_eq!(parse_status(r#"{"ok": true, "status": {"pending_notifications": 2}}"#).unwrap().pending, 2);
        assert!(parse_status(r#"{"ok": false, "error": "newer_schema"}"#).is_none());
        assert!(parse_status("garbage").is_none());
        assert_eq!(parse_status(r#"{"ok": true, "status": {}}"#).unwrap(), Status { known: true, ..Default::default() });
    }

    #[test]
    fn the_most_important_state_wins() {
        assert_eq!(look(&status(|_| {})), Look::Idle);
        assert_eq!(look(&status(|s| s.attention = 1)), Look::Attention);
        assert_eq!(look(&status(|s| {
            s.attention = 1;
            s.paused = true
        })), Look::Paused);
        assert_eq!(look(&status(|s| {
            s.paused = true;
            s.unread = 2
        })), Look::Drops);
        assert_eq!(look(&status(|s| {
            s.unread = 2;
            s.running = true
        })), Look::Running);
        assert_eq!(look(&Status::default()), Look::Idle);
        let names: std::collections::HashSet<_> = ALL_ICONS.iter().map(|l| icon(*l)).collect();
        assert_eq!(names.len(), 5);
        assert!(icon(Look::Running).ends_with("-active-symbolic"));
        assert!(ALL_ICONS.iter().all(|l| icon(*l).starts_with(crate::APP_ID) && icon(*l).ends_with("-symbolic")));
    }

    #[test]
    fn delivering_the_queue() {
        let t = Instant::now();
        let waiting = status(|s| s.pending = 1);
        assert!(should_deliver(&waiting, None, t));
        assert!(!should_deliver(&waiting, Some(t), t + Duration::from_secs(30)));
        assert!(should_deliver(&waiting, Some(t), t + Duration::from_secs(61)));
        assert!(!should_deliver(&status(|_| {}), None, t), "nothing waits");
        assert!(!should_deliver(&status(|s| {
            s.pending = 1;
            s.running = true
        }), None, t), "the run delivers itself");
        assert!(!should_deliver(&Status { pending: 1, ..Default::default() }, None, t), "no core");
    }

    #[test]
    fn tooltip() {
        crate::i18n::set_language("en");
        assert_eq!(status_lines(&status(|_| {})), ["Watching 3 products"]);
        assert_eq!(status_lines(&status(|s| {
            s.running = true;
            s.unread = 1;
            s.attention = 2;
            s.background = false
        })), ["Checking prices…", "1 new drop", "Pages of 2 watches could not be read", "Background checks are off"]);
        assert_eq!(status_lines(&Status::default()), ["Price Watch is not installed"]);
        crate::i18n::set_language("de");
        assert_eq!(status_lines(&status(|s| s.unread = 3)), ["3 neue Preissenkungen"]);
        crate::i18n::set_language("en");
    }

    #[test]
    fn asks_again_when_a_file_changed_or_a_minute_went_by() {
        let dir = std::env::temp_dir().join(format!("pw-poll-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let paths = Paths { home: dir.clone(), config: dir.clone(), state: dir.clone() };
        let mut p = Poller::new(paths.clone());
        let t = Instant::now();
        assert!(p.due(t), "the first time");
        assert!(!p.due(t + Duration::from_secs(3)));
        std::fs::write(paths.database(), "x").unwrap();
        assert!(p.due(t + Duration::from_secs(6)));
        assert!(!p.due(t + Duration::from_secs(9)));
        std::fs::write(paths.state.join("watch.db-wal"), "more").unwrap();
        assert!(p.due(t + Duration::from_secs(12)));
        assert!(p.due(t + Duration::from_secs(80)), "a minute later");
        assert!(!p.running());
        // a run: the lock file names a pid that holds its flock (another process, flock(1), so
        // lock.rs' own test of this process' locks is not disturbed)
        std::fs::write(paths.lock(), "").unwrap();
        let mut holder = std::process::Command::new("flock").arg(paths.lock()).args(["sleep", "5"]).spawn().unwrap();
        let locks = || std::fs::read_to_string("/proc/locks").unwrap_or_default();
        let until = Instant::now() + Duration::from_secs(3);
        while !crate::lock::flock_held_by(&locks(), holder.id() as i64) && Instant::now() < until {
            std::thread::sleep(Duration::from_millis(20));
        }
        std::fs::write(paths.lock(), holder.id().to_string()).unwrap();
        assert!(p.running(), "the lock file changed: read again");
        assert!(p.running());
        std::fs::write(paths.lock(), "").unwrap();
        assert!(!p.running(), "released");
        let _ = holder.kill();
        let _ = holder.wait();
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
