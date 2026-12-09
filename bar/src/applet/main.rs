//! maprisma-price-watch-applet: Price Watch's icon in the COSMIC panel (KDE and Hyprland have the
//! tray). Minimal on purpose: the icon shows the state (idle, a run going on, new drops with their
//! count, attention, paused) and a click toggles the window (`maprisma-price-watch --toggle`).
//! Like the tray it owns `com.maprisma.PriceWatch.Tray`, the relay that shows the core's
//! notifications with the buttons Open and Snooze 1 day and acts on them.
//!
//! The applet itself (panel size, click on press, accent, badge, the tooltip below the icon, the
//! watch loop) is maprisma-kit-applet's; here is what Price Watch shows and its relay.
use maprisma_kit_applet::bar::{self, Bar, Face, TooltipAt, Watch};
use maprisma_kit_applet::watch::Language;
use price_watch_bar::paths::Paths;
use price_watch_bar::programs::Programs;
use price_watch_bar::relay;
use price_watch_bar::state::{self, Look, Poller, Status};
use std::time::{Duration, Instant};

fn main() -> maprisma_kit_applet::cosmic::iced::Result {
    bar::run::<PriceWatch>()
}

struct PriceWatch;

impl Bar for PriceWatch {
    const APP_ID: &'static str = price_watch_bar::APP_ID;
    const AUTOSIZE_ID: &'static str = "price-watch-autosize";
    const TOOLTIP_AT: TooltipAt = TooltipAt::Bottom;
    type State = Status;
    type Watch = PwWatch;

    fn face(status: &Status) -> Face {
        let look = state::look(status);
        // in the accent while a run goes on, as every Maprisma bar icon that is on; the count of
        // new drops after the icon
        Face::symbolic(state::icon(look))
            .accent(look == Look::Running)
            .badge((look == Look::Drops).then(|| status.unread.to_string()))
    }

    fn tooltip(status: &Status) -> Option<String> {
        Some(state::status_lines(status).join("\n"))
    }

    fn click(_: &Status) {
        relay::spawn_logged(Programs::session().toggle());
    }
}

/// A task that is aborted when this is dropped (the relay ends with the watch loop).
struct AbortOnDrop(tokio::task::JoinHandle<()>);

impl Drop for AbortOnDrop {
    fn drop(&mut self) {
        self.0.abort();
    }
}

/// The notification relay on the session bus for as long as the applet runs: kept while the bus
/// is there, retried when it went away; another bar process holding it is looked at again later.
async fn serve_relay(programs: Programs) {
    loop {
        if let Ok(connection) = zbus::Connection::session().await {
            let shown = relay::Shown::default();
            if let Ok(true) = relay::serve(&connection, shown.clone(), relay::Policy::session(&programs)).await {
                let _ = relay::listen(&connection, shown, programs.clone(), relay::spawn_logged).await;
            } else {
                // another bar process has it: keep the connection, look again later
                tokio::time::sleep(Duration::from_secs(60)).await;
            }
        }
        tokio::time::sleep(Duration::from_secs(5)).await;
    }
}

/// The state every 3 s (the core asked only when its files changed, or once a minute), the
/// queued notifications delivered, and the relay.
struct PwWatch {
    paths: Paths,
    programs: Programs,
    language: Language,
    poller: Poller,
    known: Status,
    delivered: Option<Instant>,
    _relay: Option<AbortOnDrop>,
}

impl PwWatch {
    fn new(paths: Paths, programs: Programs, relay: Option<AbortOnDrop>) -> Self {
        PwWatch {
            language: Language::new(paths.settings()),
            poller: Poller::new(paths.clone()),
            paths,
            programs,
            known: Status::default(),
            delivered: None,
            _relay: relay,
        }
    }
}

impl Watch for PwWatch {
    type State = Status;
    const PERIOD: Duration = Duration::from_secs(3);

    fn start() -> Option<Self> {
        let programs = Programs::session();
        let relay = AbortOnDrop(tokio::spawn(serve_relay(programs.clone())));
        Some(PwWatch::new(Paths::session(), programs, Some(relay)))
    }

    fn language_changed(&mut self) -> bool {
        let paths = &self.paths;
        self.language.check(|_| price_watch_bar::i18n::set_language(&paths.language()))
    }

    async fn read(&mut self) -> Status {
        if self.poller.due(Instant::now()) {
            self.known = state::read_status(&self.programs).await.unwrap_or_default();
        }
        let mut status = self.known.clone();
        status.running = self.poller.running();
        if state::should_deliver(&status, self.delivered, Instant::now()) {
            self.delivered = Some(Instant::now());
            relay::spawn_logged(self.programs.deliver());
        }
        status
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::{Path, PathBuf};
    use std::sync::Arc;
    use std::sync::Mutex;
    use std::sync::atomic::{AtomicBool, Ordering};

    /// The bar's language is one per process: tests that set it take turns.
    static LANGUAGE: Mutex<()> = Mutex::new(());

    fn status(f: impl FnOnce(&mut Status)) -> Status {
        let mut s = Status { known: true, background: true, watches: 3, ..Default::default() };
        f(&mut s);
        s
    }

    #[test]
    fn ids_and_loop_as_before() {
        assert_eq!(<PriceWatch as Bar>::APP_ID, "io.github.ubruckhaus.CosmicMaprismaPriceWatch");
        assert_eq!(PriceWatch::AUTOSIZE_ID, "price-watch-autosize");
        assert_eq!(PriceWatch::TOOLTIP_AT, TooltipAt::Bottom, "below the icon, as before");
        const { assert!(!PriceWatch::KEEP_FONTS) };
        assert_eq!(PwWatch::PERIOD, Duration::from_secs(3));
        assert_eq!(PriceWatch::init(), Status::default());
    }

    #[test]
    fn faces() {
        let idle = PriceWatch::face(&status(|_| {}));
        assert_eq!(idle, Face::symbolic("io.github.ubruckhaus.CosmicMaprismaPriceWatch-symbolic"));
        let running = PriceWatch::face(&status(|s| {
            s.running = true;
            s.unread = 4;
        }));
        assert_eq!(running.icon, "io.github.ubruckhaus.CosmicMaprismaPriceWatch-running-active-symbolic");
        assert!(running.accent && running.badge.is_none(), "a run wins; no count while it runs");
        let drops = PriceWatch::face(&status(|s| s.unread = 4));
        assert_eq!(drops.icon, "io.github.ubruckhaus.CosmicMaprismaPriceWatch-drops-symbolic");
        assert!(!drops.accent);
        assert_eq!(drops.badge.as_deref(), Some("4"));
        let paused = PriceWatch::face(&status(|s| s.paused = true));
        assert_eq!(paused, Face::symbolic("io.github.ubruckhaus.CosmicMaprismaPriceWatch-paused-symbolic"));
        let attention = PriceWatch::face(&status(|s| s.attention = 2));
        assert_eq!(attention, Face::symbolic("io.github.ubruckhaus.CosmicMaprismaPriceWatch-attention-symbolic"));
        assert!(PriceWatch::face(&Status::default()).symbolic);
    }

    #[test]
    fn tooltips() {
        let _turn = LANGUAGE.lock().unwrap_or_else(|e| e.into_inner());
        price_watch_bar::i18n::set_language("en");
        assert_eq!(PriceWatch::tooltip(&Status::default()).as_deref(), Some("Price Watch is not installed"));
        assert_eq!(PriceWatch::tooltip(&status(|_| {})).as_deref(), Some("Watching 3 products"));
        let tip = PriceWatch::tooltip(&status(|s| {
            s.running = true;
            s.unread = 2;
            s.background = false;
        }));
        assert_eq!(tip.as_deref(), Some("Checking prices…\n2 new drops\nBackground checks are off"));
    }

    #[test]
    fn the_relay_ends_with_the_watch() {
        struct SetOnDrop(Arc<AtomicBool>);
        impl Drop for SetOnDrop {
            fn drop(&mut self) {
                self.0.store(true, Ordering::SeqCst);
            }
        }
        let rt = tokio::runtime::Builder::new_current_thread().enable_time().build().unwrap();
        let ended = Arc::new(AtomicBool::new(false));
        let flag = ended.clone();
        rt.block_on(async move {
            let guard = SetOnDrop(flag);
            let task = AbortOnDrop(tokio::spawn(async move {
                let _guard = guard;
                std::future::pending::<()>().await;
            }));
            tokio::task::yield_now().await;
            let watch = PwWatch::new(Paths::from(|_| None), Programs { window: "w".into(), core: "c".into() }, Some(task));
            drop(watch);
            tokio::task::yield_now().await;
        });
        assert!(ended.load(Ordering::SeqCst), "the relay task was aborted when the watch went");
    }

    fn temp(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("pw-applet-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn paths_in(root: &Path) -> Paths {
        Paths { home: root.to_path_buf(), config: root.join("config"), state: root.join("state") }
    }

    #[test]
    fn the_watch_follows_the_language() {
        let _turn = LANGUAGE.lock().unwrap_or_else(|e| e.into_inner());
        let root = temp("lang");
        let paths = paths_in(&root);
        std::fs::create_dir_all(&paths.config).unwrap();
        let mut watch = PwWatch::new(paths.clone(), Programs { window: "w".into(), core: "c".into() }, None);
        std::fs::write(paths.settings(), r#"{"language": "fr"}"#).unwrap();
        assert!(watch.language_changed(), "the first look");
        assert_eq!(price_watch_bar::i18n::current(), "fr");
        assert!(!watch.language_changed(), "unchanged");
        std::fs::write(paths.settings(), r#"{"language": "pl", "window_size": [1, 2]}"#).unwrap();
        assert!(watch.language_changed());
        assert_eq!(price_watch_bar::i18n::current(), "pl");
        price_watch_bar::i18n::set_language("en");
        std::fs::remove_dir_all(&root).unwrap();
    }

    /// A stand-in core: `status` answers `answer`; `deliver` leaves a mark in `root/delivered`.
    fn fake_core(root: &Path, answer: &str) -> PathBuf {
        use std::os::unix::fs::PermissionsExt;
        let core = root.join("core");
        let script = format!(
            "#!/bin/sh\ncase \"$1\" in\n  status) printf '%s' '{answer}' ;;\n  deliver) echo x >> '{}' ;;\nesac\n",
            root.join("delivered").display()
        );
        std::fs::write(&core, script).unwrap();
        std::fs::set_permissions(&core, std::fs::Permissions::from_mode(0o755)).unwrap();
        core
    }

    #[test]
    fn the_watch_reads_the_core_and_delivers() {
        let root = temp("read");
        let core = fake_core(&root, r#"{"ok": true, "status": {"unread": 2, "watches": 5, "background": true, "pending_notifications": 1}}"#);
        let mut watch = PwWatch::new(paths_in(&root), Programs { window: "w".into(), core }, None);
        let rt = tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap();
        let s = rt.block_on(watch.read());
        assert_eq!((s.known, s.unread, s.watches, s.pending, s.running), (true, 2, 5, 1, false));
        assert_eq!(PriceWatch::face(&s).badge.as_deref(), Some("2"));
        // the queued drop is delivered once, not again within the minute
        let delivered = root.join("delivered");
        for _ in 0..100 {
            if delivered.exists() {
                break;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        assert!(delivered.exists(), "deliver ran");
        fake_core(&root, r#"{"ok": true, "status": {"unread": 9, "watches": 5, "background": true}}"#);
        let s2 = rt.block_on(watch.read());
        assert_eq!(s2, s, "the core isn't asked again before a file changed or a minute went by");
        std::thread::sleep(Duration::from_millis(200));
        assert_eq!(std::fs::read_to_string(&delivered).unwrap().lines().count(), 1, "delivered once");
        std::fs::remove_dir_all(&root).unwrap();
    }
}
