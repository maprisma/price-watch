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
use std::{collections::HashMap, sync::Arc, time::Duration};
use tokio::sync::{Mutex, mpsc};
use zbus::{
    Connection,
    object_server::SignalEmitter,
    zvariant::{OwnedObjectPath, OwnedValue, Value as Variant},
};

type Props = HashMap<String, OwnedValue>;
type Layout = (i32, Props, Vec<OwnedValue>);
type Pixmaps = Vec<(i32, i32, Vec<u8>)>;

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
}

fn menu(status: &Status) -> Item {
    let item = |id, label: String, action| Item { id, label, enabled: true, separator: false, children: vec![], action };
    let mut separator = item(5, String::new(), None);
    separator.separator = true;
    let mut check = item(2, tr("Check all now"), Some(Action::CheckAll));
    // a run is going on (or the core is missing): asking for another would only be skipped
    check.enabled = status.known && !status.running;
    let pause = if status.paused { item(3, tr("Resume checks"), Some(Action::Pause(false))) } else { item(3, tr("Pause all checks"), Some(Action::Pause(true))) };
    let mut root = item(0, String::new(), None);
    root.children = vec![item(1, tr("Open Price Watch"), Some(Action::Open)), item(7, tr("New watch…"), Some(Action::NewWatch)), check, pause, item(4, tr("Settings…"), Some(Action::Settings)), separator, item(6, tr("Quit tray"), Some(Action::Quit))];
    root
}

struct State {
    status: Status,
    menu: Item,
    revision: u32,
}
type Shared = Arc<Mutex<State>>;

fn owned<T: Into<Variant<'static>>>(value: T) -> OwnedValue {
    OwnedValue::try_from(value.into()).unwrap()
}

fn properties(item: &Item, names: &[String]) -> Props {
    let mut props = Props::new();
    props.insert("label".into(), owned(item.label.clone()));
    props.insert("enabled".into(), owned(item.enabled));
    props.insert("visible".into(), owned(true));
    if item.separator {
        props.insert("type".into(), owned("separator"));
    }
    if !names.is_empty() {
        props.retain(|key, _| names.contains(key));
    }
    props
}

fn layout(item: &Item, depth: i32, names: &[String]) -> Layout {
    let children = if depth == 0 {
        vec![]
    } else {
        item.children.iter().map(|c| OwnedValue::try_from(Variant::new(layout(c, if depth < 0 { -1 } else { depth - 1 }, names))).unwrap()).collect()
    };
    (item.id, properties(item, names), children)
}

#[derive(Clone)]
struct Menu {
    state: Shared,
    tx: mpsc::UnboundedSender<Action>,
}

impl Menu {
    async fn dispatch(&self, id: i32, event: &str) -> bool {
        let s = self.state.lock().await;
        let Some(item) = s.menu.find(id) else { return false };
        if event == "clicked" && item.enabled {
            if let Some(action) = item.action {
                let _ = self.tx.send(action);
            }
        }
        true
    }
}

#[zbus::interface(name = "com.canonical.dbusmenu")]
impl Menu {
    #[zbus(property)]
    fn version(&self) -> u32 {
        3
    }
    #[zbus(property)]
    fn text_direction(&self) -> &str {
        "ltr"
    }
    #[zbus(property)]
    fn status(&self) -> &str {
        "normal"
    }
    #[zbus(property)]
    fn icon_theme_path(&self) -> Vec<String> {
        vec![]
    }
    async fn get_layout(&self, parent_id: i32, recursion_depth: i32, property_names: Vec<String>) -> zbus::fdo::Result<(u32, Layout)> {
        let s = self.state.lock().await;
        let item = s.menu.find(parent_id).ok_or_else(|| zbus::fdo::Error::InvalidArgs("unknown menu id".into()))?;
        Ok((s.revision, layout(item, recursion_depth, &property_names)))
    }
    async fn get_group_properties(&self, ids: Vec<i32>, property_names: Vec<String>) -> Vec<(i32, Props)> {
        let s = self.state.lock().await;
        ids.iter().filter_map(|id| s.menu.find(*id).map(|i| (*id, properties(i, &property_names)))).collect()
    }
    async fn get_property(&self, id: i32, name: String) -> zbus::fdo::Result<OwnedValue> {
        let s = self.state.lock().await;
        s.menu.find(id).and_then(|i| properties(i, &[]).remove(&name)).ok_or_else(|| zbus::fdo::Error::InvalidArgs("unknown menu property".into()))
    }
    async fn event(&self, id: i32, event_id: String, _data: OwnedValue, _timestamp: u32) {
        self.dispatch(id, &event_id).await;
    }
    async fn event_group(&self, events: Vec<(i32, String, OwnedValue, u32)>) -> Vec<i32> {
        let mut errors = vec![];
        for (id, event, _, _) in events {
            if !self.dispatch(id, &event).await {
                errors.push(id);
            }
        }
        errors
    }
    async fn about_to_show(&self, _id: i32) -> bool {
        false
    }
    async fn about_to_show_group(&self, ids: Vec<i32>) -> (Vec<i32>, Vec<i32>) {
        let s = self.state.lock().await;
        (vec![], ids.into_iter().filter(|id| s.menu.find(*id).is_none()).collect())
    }
    #[zbus(signal)]
    async fn layout_updated(emitter: &SignalEmitter<'_>, revision: u32, parent: i32) -> zbus::Result<()>;
}

struct Tray {
    state: Shared,
    tx: mpsc::UnboundedSender<Action>,
}

/// Where the icons are when they aren't in the icon theme's search path (a prefix install).
fn icon_theme_path() -> String {
    let exe = std::env::current_exe().ok();
    let Some(icons) = exe.as_deref().and_then(std::path::Path::parent).and_then(std::path::Path::parent).map(|p| p.join("share/icons")) else { return String::new() };
    if icons.join(format!("hicolor/scalable/apps/{}.svg", state::icon(Look::Idle))).is_file() { icons.to_string_lossy().into_owned() } else { String::new() }
}

#[zbus::interface(name = "org.kde.StatusNotifierItem")]
impl Tray {
    #[zbus(property)]
    fn category(&self) -> &str {
        "ApplicationStatus"
    }
    #[zbus(property)]
    fn id(&self) -> &str {
        SNI_ID
    }
    /// Starts with "Maprisma" in every language: the KDE "Maprisma Icons" widget picks it up.
    #[zbus(property)]
    fn title(&self) -> String {
        tr("Maprisma Price Watch")
    }
    /// NeedsAttention while there are new drops (Plasma shows the icon even when it hides others).
    #[zbus(property)]
    async fn status(&self) -> &str {
        if state::look(&self.state.lock().await.status) == Look::Drops { "NeedsAttention" } else { "Active" }
    }
    #[zbus(property)]
    fn window_id(&self) -> u32 {
        0
    }
    #[zbus(property)]
    async fn icon_name(&self) -> &str {
        state::icon(state::look(&self.state.lock().await.status))
    }
    #[zbus(property)]
    fn icon_pixmap(&self) -> Pixmaps {
        vec![]
    }
    #[zbus(property)]
    fn icon_theme_path(&self) -> String {
        icon_theme_path()
    }
    #[zbus(property)]
    fn overlay_icon_name(&self) -> &str {
        ""
    }
    #[zbus(property)]
    fn overlay_icon_pixmap(&self) -> Pixmaps {
        vec![]
    }
    #[zbus(property)]
    fn attention_icon_name(&self) -> &str {
        state::icon(Look::Drops)
    }
    #[zbus(property)]
    fn attention_icon_pixmap(&self) -> Pixmaps {
        vec![]
    }
    #[zbus(property)]
    fn attention_movie_name(&self) -> &str {
        ""
    }
    #[zbus(property)]
    async fn tool_tip(&self) -> (String, Pixmaps, String, String) {
        let s = self.state.lock().await;
        (state::icon(state::look(&s.status)).into(), vec![], tr("Maprisma Price Watch"), state::status_lines(&s.status).join("\n"))
    }
    #[zbus(property)]
    fn item_is_menu(&self) -> bool {
        false
    }
    #[zbus(property)]
    fn menu(&self) -> OwnedObjectPath {
        OwnedObjectPath::try_from("/MenuBar").unwrap()
    }
    fn activate(&self, _x: i32, _y: i32) {
        let _ = self.tx.send(Action::Toggle);
    }
    // Middle click: Check all now.
    fn secondary_activate(&self, _x: i32, _y: i32) {
        let _ = self.tx.send(Action::CheckAll);
    }
    fn context_menu(&self, _x: i32, _y: i32) {} // The host shows the exported menu.
    fn scroll(&self, _delta: i32, _orientation: String) {}
    #[zbus(signal)]
    async fn new_status(emitter: &SignalEmitter<'_>, status: &str) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn new_tool_tip(emitter: &SignalEmitter<'_>) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn new_icon(emitter: &SignalEmitter<'_>) -> zbus::Result<()>;
}

/// Shows [status] (or the same again in a new language): icon, tooltip, menu.
async fn refresh(state: &Shared, connection: &Connection, status: Status) -> zbus::Result<()> {
    let mut s = state.lock().await;
    let menu = menu(&status);
    if s.menu != menu {
        s.menu = menu;
        s.revision += 1;
        Menu::layout_updated(&SignalEmitter::new(connection, "/MenuBar")?, s.revision, 0).await?;
    }
    let before = state::look(&s.status);
    let after = state::look(&status);
    let changed = s.status != status;
    s.status = status;
    drop(s);
    let emitter = SignalEmitter::new(connection, "/StatusNotifierItem")?;
    if before != after {
        Tray::new_icon(&emitter).await?;
        Tray::new_status(&emitter, if after == Look::Drops { "NeedsAttention" } else { "Active" }).await?;
    }
    if changed {
        Tray::new_tool_tip(&emitter).await?;
    }
    Ok(())
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let paths = Paths::session();
    price_watch_bar::i18n::set_language(&paths.language());
    let programs = Programs::session();
    let state = Arc::new(Mutex::new(State { status: Status::default(), menu: menu(&Status::default()), revision: 1 }));
    let (tx, mut rx) = mpsc::unbounded_channel();
    let connection = zbus::connection::Builder::session()?
        .serve_at("/StatusNotifierItem", Tray { state: state.clone(), tx: tx.clone() })?
        .serve_at("/MenuBar", Menu { state: state.clone(), tx })?
        .build()
        .await?;
    // One tray per session: a second one ends here (Builder::name would queue the request).
    match connection.request_name_with_flags(TRAY_NAME, zbus::fdo::RequestNameFlags::DoNotQueue.into()).await {
        Ok(_) => (),
        Err(zbus::Error::NameTaken) => return Ok(()),
        Err(error) => return Err(error.into()),
    }
    // The notification relay: shows the core's notifications with buttons and acts on them.
    let shown = relay::Shown::default();
    if relay::serve(&connection, shown.clone(), relay::Policy::session(&programs)).await? {
        let (relay_connection, relay_programs) = (connection.clone(), programs.clone());
        tokio::spawn(async move {
            loop {
                let _ = relay::listen(&relay_connection, shown.clone(), relay_programs.clone(), relay::spawn_logged).await;
                tokio::time::sleep(Duration::from_secs(5)).await;
            }
        });
    }
    // Register with the watcher, again whenever it changes (Plasma or the shell restarted).
    let watcher_connection = connection.clone();
    tokio::spawn(async move {
        let mut registered = String::new();
        loop {
            let owner = match zbus::fdo::DBusProxy::new(&watcher_connection).await {
                Ok(p) => p.get_name_owner("org.kde.StatusNotifierWatcher".try_into().unwrap()).await.map(|s| s.to_string()).unwrap_or_default(),
                Err(_) => String::new(),
            };
            if owner.is_empty() {
                registered.clear();
            } else if owner != registered {
                if let Ok(proxy) = zbus::Proxy::new(&watcher_connection, owner.as_str(), "/StatusNotifierWatcher", "org.kde.StatusNotifierWatcher").await {
                    if proxy.call::<_, _, ()>("RegisterStatusNotifierItem", &(watcher_connection.unique_name().unwrap().as_str(),)).await.is_ok() {
                        registered = owner;
                    }
                }
            }
            tokio::time::sleep(Duration::from_secs(2)).await;
        }
    });
    // The state: the lock every 3 s, the core's status when its files changed (or each minute).
    let mut poller = Poller::new(paths.clone());
    let mut tick = tokio::time::interval(Duration::from_secs(3));
    let mut known = Status::default();
    let mut delivered = None;
    loop {
        tokio::select! {
            _ = tick.tick() => {
                price_watch_bar::i18n::set_language(&paths.language());
                if poller.due(std::time::Instant::now()) {
                    known = state::read_status(&programs).await.unwrap_or_default();
                }
                let mut status = known.clone();
                status.running = poller.running();
                // drops a run couldn't deliver: retried from here (the core waits between tries)
                if state::should_deliver(&status, delivered, std::time::Instant::now()) {
                    delivered = Some(std::time::Instant::now());
                    relay::spawn_logged(programs.deliver());
                }
                refresh(&state, &connection, status).await?;
            }
            Some(action) = rx.recv() => {
                let command = match action {
                    Action::Toggle => programs.toggle(),
                    Action::Open => programs.open(),
                    Action::NewWatch => programs.new_watch(),
                    Action::CheckAll => programs.check_all(),
                    Action::Pause(on) => programs.pause_all(on),
                    Action::Settings => programs.settings(),
                    Action::Quit => return Ok(()),
                };
                relay::spawn_logged(command);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn known() -> Status {
        Status { known: true, background: true, ..Default::default() }
    }

    #[test]
    fn menu_entries() {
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
        assert_eq!((paused.find(3).unwrap().label.as_str(), paused.find(3).unwrap().action), ("Resume checks", Some(Action::Pause(false))));
        assert!(!menu(&Status { running: true, ..known() }).find(2).unwrap().enabled, "no second run while one goes on");
        assert!(!menu(&Status::default()).find(2).unwrap().enabled, "the core is missing");
    }

    #[test]
    fn dbus_layout() {
        let m = menu(&known());
        assert_eq!(Variant::new(layout(&m, -1, &[])).value_signature().to_string(), "(ia{sv}av)");
        assert!(layout(&m, 0, &[]).2.is_empty());
        assert_eq!(layout(&m, 1, &[]).2.len(), 7);
        assert_eq!(properties(m.find(1).unwrap(), &["label".into()]).len(), 1);
    }

    #[tokio::test]
    async fn menu_events() {
        let status = Status { running: true, ..known() };
        let state = Arc::new(Mutex::new(State { status: status.clone(), menu: menu(&status), revision: 1 }));
        let (tx, mut rx) = mpsc::unbounded_channel();
        let m = Menu { state, tx };
        m.event(1, "clicked".into(), owned(0i32), 0).await;
        assert_eq!(rx.try_recv().unwrap(), Action::Open);
        m.event(7, "clicked".into(), owned(0i32), 0).await;
        assert_eq!(rx.try_recv().unwrap(), Action::NewWatch);
        m.event(2, "clicked".into(), owned(0i32), 0).await;
        assert!(rx.try_recv().is_err(), "disabled while a run goes on");
        m.event(4, "hovered".into(), owned(0i32), 0).await;
        assert!(rx.try_recv().is_err());
        assert_eq!(m.event_group(vec![(99, "clicked".into(), owned(0i32), 0), (3, "clicked".into(), owned(0i32), 0)]).await, vec![99]);
        assert_eq!(rx.try_recv().unwrap(), Action::Pause(true));
    }
}
