//! The real tray program on a private session bus (never the user's), in a temporary home whose
//! ~/.local/bin has a fake window and a fake core that log their arguments:
//!
//!   dbus-run-session -- cargo test --no-default-features --test tray_bus -- --ignored
//!
//! A fake StatusNotifierWatcher takes its registration; the icon follows the fake core's
//! `status`; a left click toggles the window, the menu's Check all now and Pause all run the
//! core; a notification sent the way the core sends it gets its buttons, and Snooze 1 day runs
//! `snooze <ids> --for 1d`.

use std::path::{Path, PathBuf};
use std::process::{Child, Command};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use zbus::object_server::SignalEmitter;
use zbus::zvariant::OwnedValue;

#[derive(Default, Clone)]
struct Watcher {
    items: Arc<Mutex<Vec<String>>>,
}

#[zbus::interface(name = "org.kde.StatusNotifierWatcher")]
impl Watcher {
    fn register_status_notifier_item(&self, service: String) {
        self.items.lock().unwrap().push(service);
    }
}

/// The notifications shown: (summary, actions).
type Shown = Arc<Mutex<Vec<(String, Vec<String>)>>>;

#[derive(Default, Clone)]
struct Server {
    shown: Shown,
}

#[zbus::interface(name = "org.freedesktop.Notifications")]
impl Server {
    #[allow(clippy::too_many_arguments)]
    fn notify(&self, _app: String, _replaces: u32, _icon: String, summary: String, body: String, actions: Vec<String>, _hints: std::collections::HashMap<String, OwnedValue>, _timeout: i32) -> u32 {
        assert_eq!(body, "A\nB", "the core's JSON newline arrives as a line break");
        self.shown.lock().unwrap().push((summary, actions));
        5
    }
    #[zbus(signal)]
    async fn action_invoked(emitter: &SignalEmitter<'_>, id: u32, key: &str) -> zbus::Result<()>;
}

struct Home {
    root: PathBuf,
    tray: Child,
}

impl Drop for Home {
    fn drop(&mut self) {
        let _ = self.tray.kill();
        let _ = self.tray.wait();
        let _ = std::fs::remove_dir_all(&self.root);
    }
}

fn fake(bin: &Path, name: &str) {
    use std::os::unix::fs::PermissionsExt;
    let file = bin.join(name);
    std::fs::write(&file, format!("#!/bin/sh\necho \"{name} $*\" >> \"$PW_LOG\"\n[ \"$1\" = status ] && cat \"$PW_STATUS\"\nexit 0\n")).unwrap();
    std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o755)).unwrap();
}

fn log(home: &Home) -> Vec<String> {
    std::fs::read_to_string(home.root.join("log")).unwrap_or_default().lines().map(str::to_string).collect()
}

async fn wait_for(what: &str, mut f: impl FnMut() -> bool) {
    for _ in 0..200 {
        if f() {
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("timed out waiting for {what}");
}

#[tokio::test(flavor = "multi_thread")]
#[ignore = "needs a private session bus: dbus-run-session -- cargo test --no-default-features --test tray_bus -- --ignored"]
async fn the_tray_end_to_end() {
    assert!(std::env::var("DBUS_SESSION_BUS_ADDRESS").is_ok(), "run it under dbus-run-session");
    let watcher = Watcher::default();
    let _w = zbus::connection::Builder::session().unwrap().name("org.kde.StatusNotifierWatcher").unwrap().serve_at("/StatusNotifierWatcher", watcher.clone()).unwrap().build().await.unwrap();
    let server = Server::default();
    let notifications = zbus::connection::Builder::session().unwrap().name("org.freedesktop.Notifications").unwrap().serve_at("/org/freedesktop/Notifications", server.clone()).unwrap().build().await.unwrap();

    let root = std::env::temp_dir().join(format!("pw-tray-{}", std::process::id()));
    let bin = root.join(".local/bin");
    std::fs::create_dir_all(&bin).unwrap();
    fake(&bin, "maprisma-price-watch");
    fake(&bin, "maprisma-price-watch-core");
    let status = root.join("status.json");
    std::fs::write(&status, r#"{"ok": true, "status": {"running": false, "unread": 2, "attention": 0, "paused": false, "background": true, "watches": 3}}"#).unwrap();
    let tray = Command::new(env!("CARGO_BIN_EXE_maprisma-price-watch-tray"))
        .env("HOME", &root)
        .env("XDG_CONFIG_HOME", root.join("config"))
        .env("XDG_STATE_HOME", root.join("state"))
        .env("LANG", "en_US.UTF-8")
        .env_remove("LC_ALL")
        .env_remove("LC_MESSAGES")
        .env("PW_LOG", root.join("log"))
        .env("PW_STATUS", &status)
        // the gdbus below is started by this test program, standing in for the core
        .env("MAPRISMA_PRICE_WATCH_RELAY_CALLER", std::env::current_exe().unwrap())
        .spawn()
        .unwrap();
    let home = Home { root, tray };

    let client = zbus::Connection::session().await.unwrap();
    wait_for("the registration", || !watcher.items.lock().unwrap().is_empty()).await;
    let item = watcher.items.lock().unwrap()[0].clone();
    let sni = zbus::Proxy::new(&client, item.as_str(), "/StatusNotifierItem", "org.kde.StatusNotifierItem").await.unwrap();
    assert_eq!(sni.get_property::<String>("Id").await.unwrap(), "maprisma-price-watch");
    // the fake core's status: 2 unread drops
    let mut icon = String::new();
    for _ in 0..100 {
        let p = zbus::Proxy::new(&client, item.as_str(), "/StatusNotifierItem", "org.kde.StatusNotifierItem").await.unwrap();
        icon = p.get_property::<String>("IconName").await.unwrap();
        if icon.ends_with("-drops-symbolic") {
            break;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    assert_eq!(icon, "io.github.ubruckhaus.CosmicMaprismaPriceWatch-drops-symbolic");
    assert!(log(&home).contains(&"maprisma-price-watch-core status".to_string()));

    // left click: the window's toggle; menu: Check all now (id 2), Pause all (id 3)
    let _: () = sni.call("Activate", &(0i32, 0i32)).await.unwrap();
    let menu = zbus::Proxy::new(&client, item.as_str(), "/MenuBar", "com.canonical.dbusmenu").await.unwrap();
    let _: () = menu.call("Event", &(2i32, "clicked", OwnedValue::from(0i32), 0u32)).await.unwrap();
    let _: () = menu.call("Event", &(3i32, "clicked", OwnedValue::from(0i32), 0u32)).await.unwrap();
    wait_for("the commands", || {
        let l = log(&home);
        l.contains(&"maprisma-price-watch --toggle".to_string())
            && l.contains(&"maprisma-price-watch-core run --all --trigger tray".to_string())
            && l.contains(&"maprisma-price-watch-core pause-all on".to_string())
    })
    .await;

    // a notification as the core sends it (notify.dart: gdbus call … Notify '<json>')
    let payload = r#"'{"app_name":"Maprisma Price Watch","icon":"com.maprisma.PriceWatch","desktop_entry":"com.maprisma.PriceWatch","summary":"2 products dropped in price","body":"A\\nB","watches":[3,1],"open":3,"actions":[["default","Open"],["open","Open"],["snooze","Snooze 1 day"]]}'"#;
    let out = tokio::process::Command::new("gdbus")
        .args(["call", "--session", "--timeout", "5", "--dest", "com.maprisma.PriceWatch.Tray", "--object-path", "/com/maprisma/PriceWatch/Tray", "--method", "com.maprisma.PriceWatch.Tray.Notify", payload])
        .output()
        .await
        .unwrap();
    assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
    assert_eq!(server.shown.lock().unwrap()[0].0, "2 products dropped in price");
    assert_eq!(server.shown.lock().unwrap()[0].1, ["default", "Open", "open", "Open", "snooze", "Snooze 1 day"]);
    let emitter = SignalEmitter::new(&notifications, "/org/freedesktop/Notifications").unwrap();
    Server::action_invoked(&emitter, 5, "snooze").await.unwrap();
    wait_for("snooze", || log(&home).contains(&"maprisma-price-watch-core snooze 3 1 --for 1d".to_string())).await;
}
