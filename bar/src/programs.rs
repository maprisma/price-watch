//! The programs the bar icon starts: the window (`maprisma-price-watch`, single instance: a second
//! start toggles it or hands it words such as `--show-watch 3`) and the core
//! (`maprisma-price-watch-core`). Each is looked for next to the bar program (an install puts them
//! together), then in ~/.local/bin, then on PATH. Argv only, never a shell.
use std::path::{Path, PathBuf};

pub const WINDOW: &str = "maprisma-price-watch";
pub const CORE: &str = "maprisma-price-watch-core";

/// [name] next to [exe], else ~/.local/bin/[name], else the bare name (PATH).
pub fn program(name: &str, exe: Option<&Path>, home: &Path) -> PathBuf {
    if let Some(sibling) = exe.and_then(Path::parent).map(|dir| dir.join(name)) {
        if sibling.is_file() {
            return sibling;
        }
    }
    let local = home.join(".local/bin").join(name);
    if local.is_file() { local } else { PathBuf::from(name) }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Command {
    pub program: PathBuf,
    pub args: Vec<String>,
}

impl Command {
    /// Starts it in the background (stdin closed); a thread reaps it.
    pub fn spawn(&self) -> std::io::Result<()> {
        let mut child = std::process::Command::new(&self.program).args(&self.args).stdin(std::process::Stdio::null()).spawn()?;
        std::thread::spawn(move || {
            let _ = child.wait();
        });
        Ok(())
    }
}

/// The two programs, found once.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Programs {
    pub window: PathBuf,
    pub core: PathBuf,
}

impl Programs {
    pub fn find(exe: Option<&Path>, home: &Path) -> Self {
        Programs { window: program(WINDOW, exe, home), core: program(CORE, exe, home) }
    }

    pub fn session() -> Self {
        Self::find(std::env::current_exe().ok().as_deref(), &crate::paths::Paths::session().home)
    }

    fn window_with(&self, args: &[&str]) -> Command {
        Command { program: self.window.clone(), args: args.iter().map(|a| a.to_string()).collect() }
    }

    fn core_with(&self, args: Vec<String>) -> Command {
        Command { program: self.core.clone(), args }
    }

    /// Left click: the window's own toggle (shown → hidden, else shown and raised).
    pub fn toggle(&self) -> Command {
        self.window_with(&["--toggle"])
    }

    /// Open (menu): shows and raises the window.
    pub fn open(&self) -> Command {
        self.window_with(&[])
    }

    /// New watch… (menu): the window with its "What would you like to watch?" field focused,
    /// through the window's single instance (a running window gets the words).
    pub fn new_watch(&self) -> Command {
        self.window_with(&["--focus-prompt"])
    }

    /// A notification's Open: the window on that watch.
    pub fn show_watch(&self, watch: i64) -> Command {
        Command { program: self.window.clone(), args: vec!["--show-watch".into(), watch.to_string()] }
    }

    pub fn settings(&self) -> Command {
        self.window_with(&["--page", "settings"])
    }

    /// Check all now (menu): one batch, its notification through this bar process.
    pub fn check_all(&self) -> Command {
        self.core_with(vec!["run".into(), "--all".into(), "--trigger".into(), "tray".into()])
    }

    /// Pause all (true) / Resume (false): the timer stops checking; asked-for checks still run.
    pub fn pause_all(&self, on: bool) -> Command {
        self.core_with(vec!["pause-all".into(), if on { "on" } else { "off" }.into()])
    }

    /// Snooze 1 day: the alerts of these watches are muted for a day; checks go on.
    pub fn snooze(&self, watches: &[i64]) -> Command {
        let mut args = vec!["snooze".to_string()];
        args.extend(watches.iter().map(i64::to_string));
        args.extend(["--for".into(), "1d".into()]);
        self.core_with(args)
    }

    /// The notification queue: drops a run couldn't deliver (no bar process then, a failure).
    pub fn deliver(&self) -> Command {
        self.core_with(vec!["deliver".into()])
    }

    pub fn status(&self) -> Command {
        self.core_with(vec!["status".into()])
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finding_the_programs() {
        let root = std::env::temp_dir().join(format!("pw-programs-{}", std::process::id()));
        let bin = root.join("prefix/bin");
        let home = root.join("home");
        std::fs::create_dir_all(&bin).unwrap();
        std::fs::create_dir_all(home.join(".local/bin")).unwrap();
        let tray = bin.join("maprisma-price-watch-tray");
        assert_eq!(program(WINDOW, Some(&tray), &home), PathBuf::from(WINDOW));
        std::fs::write(home.join(".local/bin").join(WINDOW), "").unwrap();
        assert_eq!(program(WINDOW, Some(&tray), &home), home.join(".local/bin").join(WINDOW));
        std::fs::write(bin.join(WINDOW), "").unwrap();
        assert_eq!(program(WINDOW, Some(&tray), &home), bin.join(WINDOW));
        assert_eq!(program(CORE, None, &home), PathBuf::from(CORE));
        std::fs::remove_dir_all(&root).unwrap();
    }

    #[test]
    fn commands() {
        let p = Programs { window: "w".into(), core: "c".into() };
        let args = |c: Command| (c.program.to_string_lossy().into_owned(), c.args.join(" "));
        assert_eq!(args(p.toggle()), ("w".into(), "--toggle".into()));
        assert_eq!(args(p.open()), ("w".into(), String::new()));
        assert_eq!(args(p.new_watch()), ("w".into(), "--focus-prompt".into()));
        assert_eq!(args(p.show_watch(7)), ("w".into(), "--show-watch 7".into()));
        assert_eq!(args(p.settings()), ("w".into(), "--page settings".into()));
        assert_eq!(args(p.check_all()), ("c".into(), "run --all --trigger tray".into()));
        assert_eq!(args(p.pause_all(true)), ("c".into(), "pause-all on".into()));
        assert_eq!(args(p.pause_all(false)), ("c".into(), "pause-all off".into()));
        assert_eq!(args(p.snooze(&[3, 5])), ("c".into(), "snooze 3 5 --for 1d".into()));
        assert_eq!(args(p.status()), ("c".into(), "status".into()));
        assert_eq!(args(p.deliver()), ("c".into(), "deliver".into()));
    }
}
