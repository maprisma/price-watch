//! The notification relay end to end on a private session bus (never the user's):
//!
//!   dbus-run-session -- cargo test --no-default-features --test relay_bus -- --ignored
//!
//! A fake org.freedesktop.Notifications records Notify and answers id 42; the relay is served as
//! the bar process does; the core's side is `gdbus call` with the payload it sends (notify.dart);
//! then the fake server's ActionInvoked must start the right command, and only for our ids.

use price_watch_bar::programs::{Command, Programs};
use price_watch_bar::relay;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use zbus::object_server::SignalEmitter;

/// The Notify calls recorded: (app name, summary, body, actions).
type Calls = Arc<Mutex<Vec<(String, String, String, Vec<String>)>>>;

#[derive(Default, Clone)]
struct FakeServer {
    calls: Calls,
}

#[zbus::interface(name = "org.freedesktop.Notifications")]
impl FakeServer {
    #[allow(clippy::too_many_arguments)]
    fn notify(
        &self,
        app_name: String,
        _replaces: u32,
        _icon: String,
        summary: String,
        body: String,
        actions: Vec<String>,
        _hints: std::collections::HashMap<String, zbus::zvariant::OwnedValue>,
        _timeout: i32,
    ) -> u32 {
        self.calls.lock().unwrap().push((app_name, summary, body, actions));
        42
    }
    fn get_capabilities(&self) -> Vec<String> {
        vec!["actions".into(), "body".into()]
    }
    #[zbus(signal)]
    async fn action_invoked(emitter: &SignalEmitter<'_>, id: u32, key: &str) -> zbus::Result<()>;
    #[zbus(signal)]
    async fn notification_closed(emitter: &SignalEmitter<'_>, id: u32, reason: u32) -> zbus::Result<()>;
}

async fn wait_for<T>(mut f: impl FnMut() -> Option<T>) -> T {
    for _ in 0..100 {
        if let Some(v) = f() {
            return v;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("timed out");
}

/// The payload as the core writes it, in GVariant text form (gvariantString in notify.dart).
const PAYLOAD: &str = r#"'{"app_name":"Maprisma Price Watch","icon":"com.maprisma.PriceWatch","desktop_entry":"com.maprisma.PriceWatch","summary":"3 products dropped in price","body":"Bob\'s guitar now €90.00 (−10 %) at Thomann","watches":[2,5,1],"open":2,"actions":[["default","Open"],["open","Open"],["snooze","Snooze 1 day"]]}'"#;

async fn gdbus_notify(payload: &str) -> std::process::Output {
    tokio::process::Command::new("gdbus")
        .args(["call", "--session", "--timeout", "5", "--dest", relay::NAME, "--object-path", relay::PATH, "--method", &format!("{}.Notify", relay::INTERFACE), payload])
        .output()
        .await
        .unwrap()
}

#[tokio::test(flavor = "multi_thread")]
#[ignore = "needs a private session bus: dbus-run-session -- cargo test --no-default-features --test relay_bus -- --ignored"]
async fn notify_and_act_on_the_buttons() {
    assert!(std::env::var("DBUS_SESSION_BUS_ADDRESS").is_ok(), "run it under dbus-run-session");
    let server = FakeServer::default();
    let notifications = zbus::connection::Builder::session().unwrap().name("org.freedesktop.Notifications").unwrap().serve_at("/org/freedesktop/Notifications", server.clone()).unwrap().build().await.unwrap();

    let uid = unsafe { libc::getuid() };
    // a relay whose policy doesn't name this caller refuses it (the gdbus below is started by
    // this test program, not by the core)
    {
        let strict = zbus::Connection::session().await.unwrap();
        assert!(relay::serve(&strict, relay::Shown::default(), relay::Policy { uid, cores: vec!["/nonexistent/maprisma-price-watch-core".into()] }).await.unwrap());
        let out = gdbus_notify(PAYLOAD).await;
        assert!(!out.status.success());
        assert!(String::from_utf8_lossy(&out.stderr).contains("AccessDenied"), "{}", String::from_utf8_lossy(&out.stderr));
        assert!(server.calls.lock().unwrap().is_empty());
    }
    tokio::time::sleep(Duration::from_millis(200)).await;

    let bar = zbus::Connection::session().await.unwrap();
    let shown = relay::Shown::default();
    // the "core" here is this test program: gdbus is its child, as it is the core's
    let policy = relay::Policy { uid, cores: vec![std::fs::canonicalize(std::env::current_exe().unwrap()).unwrap()] };
    assert!(relay::serve(&bar, shown.clone(), policy.clone()).await.unwrap());
    // a second bar process can't take the name
    let other = zbus::Connection::session().await.unwrap();
    assert!(!relay::serve(&other, relay::Shown::default(), policy).await.unwrap());

    let started: Arc<Mutex<Vec<Command>>> = Arc::default();
    let record = started.clone();
    let programs = Programs { window: "maprisma-price-watch".into(), core: "maprisma-price-watch-core".into() };
    let listen_bar = bar.clone();
    let listen_shown = shown.clone();
    let listen_programs = programs.clone();
    tokio::spawn(async move {
        relay::listen(&listen_bar, listen_shown, listen_programs, move |c| record.lock().unwrap().push(c)).await.unwrap();
    });
    tokio::time::sleep(Duration::from_millis(200)).await;

    // the core's call
    let out = tokio::process::Command::new("gdbus")
        .args(["call", "--session", "--timeout", "5", "--dest", relay::NAME, "--object-path", relay::PATH, "--method", &format!("{}.Notify", relay::INTERFACE), PAYLOAD])
        .output()
        .await
        .unwrap();
    assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
    assert_eq!(String::from_utf8_lossy(&out.stdout).trim(), "(uint32 42,)");
    let call = server.calls.lock().unwrap()[0].clone();
    assert_eq!(call.0, "Maprisma Price Watch");
    assert_eq!(call.1, "3 products dropped in price");
    assert_eq!(call.2, "Bob's guitar now €90.00 (−10 %) at Thomann");
    assert_eq!(call.3, ["default", "Open", "open", "Open", "snooze", "Snooze 1 day"]);

    let emitter = SignalEmitter::new(&notifications, "/org/freedesktop/Notifications").unwrap();
    // someone else's notification: ignored
    FakeServer::action_invoked(&emitter, 7, "snooze").await.unwrap();
    // a spoofed ActionInvoked for our id from another client on the bus: ignored
    let spoofer = zbus::Connection::session().await.unwrap();
    FakeServer::action_invoked(&SignalEmitter::new(&spoofer, "/org/freedesktop/Notifications").unwrap(), 42, "open").await.unwrap();
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(started.lock().unwrap().is_empty(), "a spoofed signal started {:?}", started.lock().unwrap());
    // ours: Snooze 1 day for every watch of the notification
    FakeServer::action_invoked(&emitter, 42, "snooze").await.unwrap();
    let first = wait_for(|| started.lock().unwrap().first().cloned()).await;
    assert_eq!(first, programs.snooze(&[2, 5, 1]));
    // acted on once: a second click (or Open after Snooze) does nothing
    FakeServer::action_invoked(&emitter, 42, "open").await.unwrap();
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(started.lock().unwrap().len(), 1);

    // the next one: Open shows the watch with the biggest drop; closed ones are forgotten
    let out = tokio::process::Command::new("gdbus")
        .args(["call", "--session", "--dest", relay::NAME, "--object-path", relay::PATH, "--method", &format!("{}.Notify", relay::INTERFACE), PAYLOAD])
        .output()
        .await
        .unwrap();
    assert!(out.status.success());
    FakeServer::action_invoked(&emitter, 42, "default").await.unwrap();
    let second = wait_for(|| started.lock().unwrap().get(1).cloned()).await;
    assert_eq!(second, programs.show_watch(2));
    FakeServer::notification_closed(&emitter, 42, 2).await.unwrap();
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert!(shown.lock().unwrap().is_empty());

    // the notification server restarts: pending notifications are forgotten (ids are reused)
    assert!(gdbus_notify(PAYLOAD).await.status.success());
    assert_eq!(shown.lock().unwrap().len(), 1);
    drop(emitter);
    drop(notifications);
    tokio::time::sleep(Duration::from_millis(300)).await;
    let restarted = zbus::connection::Builder::session().unwrap().name("org.freedesktop.Notifications").unwrap().serve_at("/org/freedesktop/Notifications", server.clone()).unwrap().build().await.unwrap();
    wait_for(|| shown.lock().unwrap().is_empty().then_some(())).await;
    FakeServer::action_invoked(&SignalEmitter::new(&restarted, "/org/freedesktop/Notifications").unwrap(), 42, "snooze").await.unwrap();
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(started.lock().unwrap().len(), 2, "the new server's id 42 is not ours: {:?}", started.lock().unwrap());

    // a broken payload is refused, not shown
    let bad = tokio::process::Command::new("gdbus")
        .args(["call", "--session", "--dest", relay::NAME, "--object-path", relay::PATH, "--method", &format!("{}.Notify", relay::INTERFACE), "'not json'"])
        .output()
        .await
        .unwrap();
    assert!(!bad.status.success());
    assert_eq!(server.calls.lock().unwrap().len(), 3);
}
