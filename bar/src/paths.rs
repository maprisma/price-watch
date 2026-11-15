//! Where Price Watch keeps its things (as the core's paths.dart): the settings in
//! `$XDG_CONFIG_HOME/maprisma-price-watch`, the database and the runner lock in
//! `$XDG_STATE_HOME/maprisma-price-watch`.
use std::path::{Path, PathBuf};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Paths {
    pub home: PathBuf,
    pub config: PathBuf,
    pub state: PathBuf,
}

impl Paths {
    /// From an environment lookup (XDG_*_HOME when absolute, else the defaults under HOME).
    pub fn from(env: impl Fn(&str) -> Option<String>) -> Self {
        let home = PathBuf::from(env("HOME").unwrap_or_else(|| "/".into()));
        let root = |key: &str, fallback: &str| match env(key) {
            Some(v) if Path::new(&v).is_absolute() => PathBuf::from(v),
            _ => home.join(fallback),
        };
        Paths {
            config: root("XDG_CONFIG_HOME", ".config").join("maprisma-price-watch"),
            state: root("XDG_STATE_HOME", ".local/state").join("maprisma-price-watch"),
            home,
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

    /// The language setting (`auto` when missing or broken).
    pub fn language(&self) -> String {
        std::fs::read_to_string(self.settings())
            .ok()
            .and_then(|t| serde_json::from_str::<serde_json::Value>(&t).ok())
            .and_then(|v| v.get("language").and_then(|l| l.as_str()).map(str::to_string))
            .unwrap_or_else(|| "auto".into())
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
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
