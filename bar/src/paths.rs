//! Where Price Watch keeps its things (as the core's paths.dart): the settings in
//! `$XDG_CONFIG_HOME/maprisma-price-watch`, the database and the runner lock in
//! `$XDG_STATE_HOME/maprisma-price-watch`.
use maprisma_kit_applet::files::{Xdg, language_in};
use std::path::PathBuf;

/// `settings.json` is read when it changed; anything larger is not ours.
pub const MAX_SETTINGS_BYTES: u64 = 256 * 1024;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Paths {
    pub home: PathBuf,
    pub config: PathBuf,
    pub state: PathBuf,
}

impl Paths {
    /// From an environment lookup (XDG_*_HOME when absolute, else the defaults under HOME).
    pub fn from(env: impl Fn(&str) -> Option<String>) -> Self {
        let xdg = Xdg::from(env);
        Paths {
            config: xdg.config.join("maprisma-price-watch"),
            state: xdg.state.join("maprisma-price-watch"),
            home: xdg.home,
        }
    }

    pub fn session() -> Self {
        Self::from(|k| std::env::var(k).ok())
    }

    pub fn settings(&self) -> PathBuf {
        self.config.join("settings.json")
    }
    pub fn database(&self) -> PathBuf {
        self.state.join("watch.db")
    }
    pub fn lock(&self) -> PathBuf {
        self.state.join("runner.lock")
    }

    /// The files whose change means "ask the core again" (the database, its WAL, the settings).
    pub fn watched(&self) -> [PathBuf; 3] {
        [self.database(), self.state.join("watch.db-wal"), self.settings()]
    }

    /// The language setting (`auto` when missing or broken; a link, a FIFO or a file over
    /// [MAX_SETTINGS_BYTES] isn't read).
    pub fn language(&self) -> String {
        language_in(&self.settings(), MAX_SETTINGS_BYTES)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn xdg_and_defaults() {
        let p = Paths::from(|k| match k {
            "HOME" => Some("/home/u".into()),
            "XDG_CONFIG_HOME" => Some("relative".into()),
            "XDG_STATE_HOME" => Some("/s".into()),
            _ => None,
        });
        assert_eq!(p.config, PathBuf::from("/home/u/.config/maprisma-price-watch"));
        assert_eq!(p.lock(), PathBuf::from("/s/maprisma-price-watch/runner.lock"));
        assert_eq!(p.watched()[1], PathBuf::from("/s/maprisma-price-watch/watch.db-wal"));
    }

    #[test]
    fn language_setting() {
        let dir = std::env::temp_dir().join(format!("pw-paths-{}", std::process::id()));
        let p = Paths { home: dir.clone(), config: dir.clone(), state: dir.clone() };
        assert_eq!(p.language(), "auto");
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(p.settings(), r#"{"language": "nl", "window_size": [1, 2]}"#).unwrap();
        assert_eq!(p.language(), "nl");
        std::fs::write(p.settings(), "{broken").unwrap();
        assert_eq!(p.language(), "auto");
        let real = dir.join("real.json");
        std::fs::write(&real, r#"{"language": "nl"}"#).unwrap();
        std::fs::remove_file(p.settings()).unwrap();
        std::os::unix::fs::symlink(&real, p.settings()).unwrap();
        assert_eq!(p.language(), "auto", "a link is not followed");
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
