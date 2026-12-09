//! maprisma-price-watch-tray: Price Watch's icon in the KDE Plasma tray and Maprisma Shell's on
//! Hyprland (COSMIC has the applet). Left click toggles the window (`maprisma-price-watch
//! --toggle`); the menu: Open Price Watch, New watch… (`--focus-prompt`), Check all now, Pause all checks / Resume checks,
//! Settings…, Quit tray. It also owns `com.maprisma.PriceWatch.Tray`, the relay that shows the
//! core's notifications with their buttons and acts on them (src/relay.rs). The icon follows the
//! core's status (src/state.rs).
use price_watch_bar::i18n::tr;
use price_watch_bar::paths::Paths;
use price_watch_bar::programs::Programs;
use price_watch_bar::state::{self, Look, Poller, Status};
use price_watch_bar::{SNI_ID, TRAY_NAME, relay};
use maprisma_kit_tray::{Event, MenuItem, Tray};
use std::{error::Error, time::Duration};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Action {
    /// Left click: the window shows or hides.
    Toggle,
    Open,
    /// New watch…: the window with its "What would you like to watch?" field focused.
    NewWatch,
    CheckAll,
    /// Pause all (true) or Resume (false).
    Pause(bool),
    Settings,
    Quit,
}

/// The app's menu entry, with what it does.
#[derive(Clone, Debug, PartialEq)]
struct Item {
    id: i32,
    label: String,
    enabled: bool,
    separator: bool,
    children: Vec<Item>,
    action: Option<Action>,
}

impl Item {
    fn find(&self, id: i32) -> Option<&Self> {
        if self.id == id { Some(self) } else { self.children.iter().find_map(|c| c.find(id)) }
    }

    /// What clicking the entry [id] does (nothing while it is disabled).
    fn activate(&self, id: i32) -> Option<Action> {
        self.find(id).filter(|i| i.enabled).and_then(|i| i.action)
    }
}

fn menu(status: &Status) -> Item {
    let item = |id, label: String, action| Item { id, label, enabled: true, separator: false, children: vec![], action };
    let mut separator = item(5, String::new(), None);
    separator.separator = true;
    let mut check = item(2, tr("Check all now"), Some(Action::CheckAll));
    // a run is going on (or the core is missing): asking for another would only be skipped
    check.enabled = status.known && !status.running;
    // Each id means one action in every state: a click queued against the menu just before the
    // state flips must never do the opposite.
    let pause = if status.paused { item(8, tr("Resume checks"), Some(Action::Pause(false))) } else { item(3, tr("Pause all checks"), Some(Action::Pause(true))) };
    let mut root = item(0, String::new(), None);
    root.children = vec![item(1, tr("Open Price Watch"), Some(Action::Open)), item(7, tr("New watch…"), Some(Action::NewWatch)), check, pause, item(4, tr("Settings…"), Some(Action::Settings)), separator, item(6, tr("Quit tray"), Some(Action::Quit))];
    root
}

/// The app's menu as the shared tray shows it.
fn menu_of(item: &Item) -> MenuItem {
    let entry = if item.separator { MenuItem::separator(item.id) } else { MenuItem::item(item.id, item.label.clone()) };
    entry.enabled(item.enabled).children(item.children.iter().map(menu_of).collect())
}

/// NeedsAttention while there are new drops (Plasma shows the icon even when it hides others).
fn sni_status(look: Look) -> maprisma_kit_tray::Status {
    if look == Look::Drops { maprisma_kit_tray::Status::NeedsAttention } else { maprisma_kit_tray::Status::Active }
}

/// Everything the tray shows for [status], in the current language. The title starts with
/// "Maprisma" in every language: the KDE "Maprisma Icons" widget picks it up.
fn look(status: &Status) -> maprisma_kit_tray::Look {
    let now = state::look(status);
    maprisma_kit_tray::Look {
        id: SNI_ID.into(),
        title: tr("Maprisma Price Watch"),
        status: sni_status(now),
        icon_name: state::icon(now).into(),
        attention_icon_name: state::icon(Look::Drops).into(),
        tooltip_title: tr("Maprisma Price Watch"),
        tooltip_body: state::status_lines(status).join("\n"),
        menu: menu_of(&menu(status)),
        ..Default::default()
    }
}

/// Shows [status] (or the same again in a new language): icon, status, title, tooltip, menu.
async fn refresh(tray: &Tray, status: &Status) -> Result<(), Box<dyn Error>> {
    let next = look(status);
    tray.update(|l| {
        l.status = next.status;
        l.icon_name = next.icon_name;
        l.title = next.title;
        l.tooltip_title = next.tooltip_title;
        l.tooltip_body = next.tooltip_body;
        l.menu = next.menu;
    })
    .await?;
    Ok(())
}

/// What a tray event does: left click toggles, middle click is Check all now; [status] is what
/// the menu showed.
fn action_of(event: Event, status: &Status) -> Option<Action> {
    match event {
        Event::Activate { .. } => Some(Action::Toggle),
        Event::SecondaryActivate { .. } => Some(Action::CheckAll),
        Event::Menu(id) => menu(status).activate(id),
        _ => None, // wheel, menu opened or closed: nothing
    }
}

/// Starts a command in the background (stdin closed); a task on the tray's one thread reaps it.
fn start(c: price_watch_bar::programs::Command) {
    match tokio::process::Command::new(&c.program).args(&c.args).stdin(std::process::Stdio::null()).spawn() {
        Ok(mut child) => {
            tokio::spawn(async move {
                let _ = child.wait().await;
            });
        }
        Err(e) => eprintln!("maprisma-price-watch: could not start {}: {e}", c.program.display()),
    }
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<(), Box<dyn Error>> {
    let paths = Paths::session();
    price_watch_bar::i18n::set_language(&paths.language());
    let programs = Programs::session();
    // One tray per session: a second one ends here. It registers with the watcher now and
    // whenever one (re)appears (Plasma or the shell restarted).
    let first = maprisma_kit_tray::Look {
        // Where the icons are when they aren't in the icon theme's search path (a prefix install).
        icon_theme_path: maprisma_kit_tray::bundled_icons(state::icon(Look::Idle)),
        ..look(&Status::default())
    };
    let Some((tray, mut events)) = maprisma_kit_tray::start(TRAY_NAME, first).await? else {
        return Ok(());
    };
    // The notification relay: shows the core's notifications with buttons and acts on them.
    let connection = tray.connection().clone();
    let shown = relay::Shown::default();
    if relay::serve(&connection, shown.clone(), relay::Policy::session(&programs)).await? {
        let relay_programs = programs.clone();
        tokio::spawn(async move {
            loop {
                let _ = relay::listen(&connection, shown.clone(), relay_programs.clone(), start).await;
                tokio::time::sleep(Duration::from_secs(5)).await;
            }
        });
    }
    // The state: the lock every 3 s, the core's status when its files changed (or each minute).
    let mut poller = Poller::new(paths.clone());
    let mut tick = tokio::time::interval(Duration::from_secs(3));
    let mut known = Status::default();
    let mut served = Status::default();
    let mut delivered = None;
    let mut settings = price_watch_bar::stamp::Watch::default();
    settings.changed(&paths.settings()); // read above
    loop {
        tokio::select! {
            _ = tick.tick() => {
                if settings.changed(&paths.settings()) {
                    price_watch_bar::i18n::set_language(&paths.language());
                }
                if poller.due(std::time::Instant::now()) {
                    known = state::read_status(&programs).await.unwrap_or_default();
                }
                let mut status = known.clone();
                status.running = poller.running();
                // drops a run couldn't deliver: retried from here (the core waits between tries)
                if state::should_deliver(&status, delivered, std::time::Instant::now()) {
                    delivered = Some(std::time::Instant::now());
                    start(programs.deliver());
                }
                refresh(&tray, &status).await?;
                served = status;
            }
            Some(event) = events.recv() => {
                let command = match action_of(event, &served) {
                    Some(Action::Toggle) => programs.toggle(),
                    Some(Action::Open) => programs.open(),
                    Some(Action::NewWatch) => programs.new_watch(),
                    Some(Action::CheckAll) => programs.check_all(),
                    Some(Action::Pause(on)) => programs.pause_all(on),
                    Some(Action::Settings) => programs.settings(),
                    Some(Action::Quit) => return Ok(()),
                    None => continue,
                };
                start(command);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use maprisma_kit_tray::Kind;

    fn known() -> Status {
        Status { known: true, background: true, ..Default::default() }
    }

    /// The language is global: tests that switch it or read texts take turns.
    static LANGUAGE: std::sync::Mutex<()> = std::sync::Mutex::new(());
    fn language() -> std::sync::MutexGuard<'static, ()> {
        LANGUAGE.lock().unwrap_or_else(|e| e.into_inner())
    }

    #[test]
    fn menu_entries() {
        let _language = language();
        price_watch_bar::i18n::set_language("en");
        let m = menu(&known());
        let labels: Vec<&str> = m.children.iter().map(|c| c.label.as_str()).collect();
        assert_eq!(labels, ["Open Price Watch", "New watch…", "Check all now", "Pause all checks", "Settings…", "", "Quit tray"]);
        assert_eq!(m.find(1).unwrap().action, Some(Action::Open));
        assert_eq!(m.find(7).unwrap().action, Some(Action::NewWatch));
        assert!(m.find(7).unwrap().enabled, "a new watch can be started while a run goes on");
        assert!(menu(&Status { running: true, ..known() }).find(7).unwrap().enabled);
        assert_eq!(m.find(2).unwrap().action, Some(Action::CheckAll));
        assert_eq!(m.find(3).unwrap().action, Some(Action::Pause(true)));
        assert_eq!(m.find(4).unwrap().action, Some(Action::Settings));
        assert!(m.find(5).unwrap().separator);
        assert_eq!(m.find(6).unwrap().action, Some(Action::Quit));
        assert!(m.find(99).is_none());
        let paused = menu(&Status { paused: true, ..known() });
        assert_eq!((paused.find(8).unwrap().label.as_str(), paused.find(8).unwrap().action), ("Resume checks", Some(Action::Pause(false))));
        assert!(paused.find(3).is_none());
        assert!(!menu(&Status { running: true, ..known() }).find(2).unwrap().enabled, "no second run while one goes on");
        assert!(!menu(&Status::default()).find(2).unwrap().enabled, "the core is missing");
    }

    #[test]
    fn the_shared_menu_mirrors_the_apps() {
        let _language = language();
        for status in [known(), Status { running: true, ..known() }, Status { paused: true, ..known() }, Status::default()] {
            let ours = menu(&status);
            let shown = menu_of(&ours);
            assert_eq!(shown.id, 0);
            let expected: Vec<(i32, String, bool, Kind)> = ours
                .children
                .iter()
                .map(|c| (c.id, c.label.clone(), c.enabled, if c.separator { Kind::Separator } else { Kind::Normal }))
                .collect();
            let entries: Vec<(i32, String, bool, Kind)> = shown.children.iter().map(|c| (c.id, c.label.clone(), c.enabled, c.kind.clone())).collect();
            assert_eq!(entries, expected);
        }
        assert!(!menu_of(&menu(&Status { running: true, ..known() })).find(2).unwrap().enabled, "Check all now greyed out during a run");
    }

    #[test]
    fn clicks_map_to_the_same_actions() {
        let s = known();
        assert_eq!(action_of(Event::Activate { x: 0, y: 0 }, &s), Some(Action::Toggle));
        assert_eq!(action_of(Event::SecondaryActivate { x: 0, y: 0 }, &s), Some(Action::CheckAll));
        assert_eq!(action_of(Event::Menu(1), &s), Some(Action::Open));
        assert_eq!(action_of(Event::Menu(7), &s), Some(Action::NewWatch));
        assert_eq!(action_of(Event::Menu(2), &s), Some(Action::CheckAll));
        assert_eq!(action_of(Event::Menu(3), &s), Some(Action::Pause(true)));
        assert_eq!(action_of(Event::Menu(8), &Status { paused: true, ..known() }), Some(Action::Pause(false)));
        // A click on Pause queued just before the state flipped to paused does nothing (never Resume).
        assert_eq!(action_of(Event::Menu(3), &Status { paused: true, ..known() }), None);
        assert_eq!(action_of(Event::Menu(8), &s), None);
        assert_eq!(action_of(Event::Menu(4), &s), Some(Action::Settings));
        assert_eq!(action_of(Event::Menu(6), &s), Some(Action::Quit));
        assert_eq!(action_of(Event::Menu(2), &Status { running: true, ..known() }), None, "disabled while a run goes on");
        assert_eq!(action_of(Event::Menu(5), &s), None);
        assert_eq!(action_of(Event::Menu(99), &s), None);
        assert_eq!(action_of(Event::MenuOpened(0), &s), None);
    }

    #[test]
    fn each_id_means_one_action_in_every_state() {
        let _language = language();
        let mut seen: std::collections::HashMap<i32, Option<Action>> = Default::default();
        for paused in [false, true] {
            for running in [false, true] {
                for k in [false, true] {
                    let m = menu(&Status { paused, running, known: k, ..known() });
                    for c in &m.children {
                        let before = seen.insert(c.id, c.action);
                        assert!(before.is_none() || before == Some(c.action), "id {} means {:?} and {:?}", c.id, before, c.action);
                    }
                }
            }
        }
    }

    #[test]
    fn the_look_follows_the_status() {
        let _language = language();
        let l = look(&Status::default());
        assert_eq!(l.id, "maprisma-price-watch");
        assert_eq!((l.title.clone(), l.tooltip_title.clone()), (tr("Maprisma Price Watch"), tr("Maprisma Price Watch")));
        assert_eq!(l.icon_name, state::icon(state::look(&Status::default())));
        assert_eq!(l.attention_icon_name, state::icon(Look::Drops));
        assert!(l.tooltip_icon.is_empty(), "the tooltip shows the item's icon");
        assert_eq!(l.tooltip_body, state::status_lines(&Status::default()).join("\n"));
        assert_eq!(sni_status(Look::Drops), maprisma_kit_tray::Status::NeedsAttention);
        assert_eq!(sni_status(Look::Idle), maprisma_kit_tray::Status::Active);
    }
}
