//! `com.maprisma.PriceWatch.Tray`: the bar process's notification relay. The core (a run of the
//! timer, Check all now) hands it a notification as JSON (`Notify(s) → u`); it shows it through
//! `org.freedesktop.Notifications` with the buttons the core named (Open, Snooze 1 day; the desktop's
//! own server or Maprisma Notifier, whoever owns the name) and, staying alive, acts on the click:
//! Open → the window on that watch, Snooze 1 day → `maprisma-price-watch-core snooze <ids> --for 1d`.
use crate::programs::{Command, Programs};
use futures_util::StreamExt;
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use zbus::Connection;
use zbus::zvariant::Value;

pub const NAME: &str = "com.maprisma.PriceWatch.Tray";
pub const PATH: &str = "/com/maprisma/PriceWatch/Tray";
pub const INTERFACE: &str = "com.maprisma.PriceWatch.Tray";
const NOTIFICATIONS: &str = "org.freedesktop.Notifications";
const NOTIFICATIONS_PATH: &str = "/org/freedesktop/Notifications";

/// Texts of this file (the buttons when the core named none).
pub const TEXTS: &[&str] = &["Open", "Snooze 1 day"];

/// A notification as the core sends it (notify.dart's NotificationText.toJson).
#[derive(Clone, Debug, PartialEq)]
pub struct Payload {
    pub app_name: String,
    pub icon: String,
    pub desktop_entry: String,
    pub summary: String,
    pub body: String,
    pub watches: Vec<i64>,
    pub open: i64,
    /// (key, label): default, open, snooze.
    pub actions: Vec<(String, String)>,
}

pub fn parse_payload(text: &str) -> Option<Payload> {
    let v: serde_json::Value = serde_json::from_str(text).ok()?;
    let s = |k: &str, d: &str| v.get(k).and_then(|x| x.as_str()).unwrap_or(d).to_string();
    let summary = v.get("summary")?.as_str()?.to_string();
    let body = s("body", "");
    if summary.is_empty() || summary.chars().count() > MAX_TEXT || body.chars().count() > MAX_TEXT {
        return None;
    }
    // watch ids: positive, at most MAX_WATCHES, each once; Open must be one of them
    let list = v.get("watches")?.as_array()?;
    if list.is_empty() || list.len() > MAX_WATCHES {
        return None;
    }
    let mut watches: Vec<i64> = vec![];
    for x in list {
        let id = x.as_i64().filter(|id| *id > 0)?;
        if !watches.contains(&id) {
            watches.push(id);
        }
    }
    let open = match v.get("open") {
        Some(x) => x.as_i64()?,
        None => watches[0],
    };
    if !watches.contains(&open) {
        return None;
    }
    let mut actions: Vec<(String, String)> = v
        .get("actions")
        .and_then(|a| a.as_array())
        .map(|a| {
            a.iter()
                .filter_map(|pair| {
                    let pair = pair.as_array()?;
                    Some((pair.first()?.as_str()?.to_string(), pair.get(1)?.as_str()?.to_string()))
                })
                .filter(|(key, _)| matches!(key.as_str(), "default" | "open" | "snooze"))
                .collect()
        })
        .unwrap_or_default();
    if actions.is_empty() {
        actions = vec![("default".into(), crate::i18n::tr("Open")), ("open".into(), crate::i18n::tr("Open")), ("snooze".into(), crate::i18n::tr("Snooze 1 day"))];
    }
    Some(Payload {
        app_name: s("app_name", "Maprisma Price Watch"),
        icon: s("icon", "com.maprisma.PriceWatch"),
        desktop_entry: s("desktop_entry", "com.maprisma.PriceWatch"),
        summary,
        body,
        watches,
        open,
        actions,
    })
}

/// At most this many watches in one notification, and this many characters in its texts.
pub const MAX_WATCHES: usize = 100;
pub const MAX_TEXT: usize = 4096;

/// What a shown notification's buttons act on, and the notification server (its unique bus
/// name) that showed it: only that server's signals count for it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Pending {
    pub watches: Vec<i64>,
    pub open: i64,
    pub server: String,
}

/// Whether a signal from [sender] may act on [pending]: it must come from the server that showed it.
pub fn from_its_server(sender: Option<&str>, pending: &Pending) -> bool {
    sender.is_some_and(|s| !s.is_empty() && s == pending.server)
}

/// Who may hand the relay a notification: a process of this user that is the installed core,
/// or `gdbus` started by it (the core sends with `gdbus call`).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Policy {
    pub uid: u32,
    /// The core's program, resolved (links followed).
    pub cores: Vec<std::path::PathBuf>,
}

/// The program a pid runs (`/proc/<pid>/exe`, " (deleted)" cut off: an install replaced it).
pub fn exe_of(pid: u32) -> Option<std::path::PathBuf> {
    let link = std::fs::read_link(format!("/proc/{pid}/exe")).ok()?;
    let text = link.to_string_lossy();
    Some(std::path::PathBuf::from(text.strip_suffix(" (deleted)").unwrap_or(&text)))
}

/// A pid's parent (`/proc/<pid>/stat`, the field after the state).
pub fn parent_of(pid: u32) -> Option<u32> {
    let stat = std::fs::read_to_string(format!("/proc/{pid}/stat")).ok()?;
    stat.rsplit_once(") ")?.1.split_whitespace().nth(1)?.parse().ok()
}

/// A process's start time in clock ticks since boot (`/proc/<pid>/stat` field 22): with the pid
/// it names one process, also when pids are reused.
pub fn start_time(pid: u32) -> Option<u64> {
    let stat = std::fs::read_to_string(format!("/proc/{pid}/stat")).ok()?;
    // after "pid (comm) " field 3 (the state) is the first: field 22 is the 20th
    stat.rsplit_once(") ")?.1.split_whitespace().nth(19)?.parse().ok()
}

/// What pins a caller: its start time, its parent and the parent's start time.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Pins {
    pub start: u64,
    pub parent: u32,
    pub parent_start: Option<u64>,
}

pub fn pins(pid: u32) -> Option<Pins> {
    let start = start_time(pid)?;
    let parent = parent_of(pid)?;
    Some(Pins { start, parent, parent_start: start_time(parent) })
}

/// The caller's program and its parent's, read between two readings of its [Pins]: None when it
/// ended, its pid was reused, or its parent changed meanwhile (then nothing read can be trusted).
pub fn pinned_programs(pid: u32) -> Option<(std::path::PathBuf, Option<std::path::PathBuf>)> {
    let before = pins(pid)?;
    let exe = exe_of(pid)?;
    let parent_exe = exe_of(before.parent);
    let after = pins(pid)?;
    (before == after).then_some((exe, parent_exe))
}

/// [program] as a resolved path: as given when it has a slash, else found on PATH.
pub fn resolve(program: &std::path::Path) -> Option<std::path::PathBuf> {
    if program.components().count() > 1 {
        return std::fs::canonicalize(program).ok();
    }
    use std::os::unix::fs::PermissionsExt;
    // only absolute PATH entries (an empty one would be the current folder), only executables
    std::env::split_paths(&std::env::var_os("PATH")?)
        .filter(|d| d.is_absolute())
        .map(|d| d.join(program))
        .find(|p| std::fs::metadata(p).is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0))
        .and_then(|p| std::fs::canonicalize(p).ok())
}

impl Policy {
    /// This user and the core the bar starts; `MAPRISMA_PRICE_WATCH_RELAY_CALLER` names one more
    /// allowed program (tests on a private bus).
    pub fn session(programs: &Programs) -> Self {
        let mut cores: Vec<_> = resolve(&programs.core).into_iter().collect();
        if let Some(extra) = std::env::var_os("MAPRISMA_PRICE_WATCH_RELAY_CALLER").and_then(|p| std::fs::canonicalize(p).ok()) {
            cores.push(extra);
        }
        Policy { uid: unsafe { libc::getuid() }, cores }
    }

    /// The decision, from the caller's uid, program and its parent's program.
    pub fn allows(&self, uid: u32, exe: Option<&std::path::Path>, parent: Option<&std::path::Path>) -> bool {
        let ours = |p: Option<&std::path::Path>| p.is_some_and(|p| self.cores.iter().any(|c| c == p));
        uid == self.uid && (ours(exe) || (exe.and_then(|e| e.file_name()).is_some_and(|n| n == "gdbus") && ours(parent)))
    }
}

/// The command a click on [key] starts (None: not ours to act on).
pub fn action_command(key: &str, pending: &Pending, programs: &Programs) -> Option<Command> {
    match key {
        "default" | "open" => Some(programs.show_watch(pending.open)),
        "snooze" if !pending.watches.is_empty() => Some(programs.snooze(&pending.watches)),
        _ => None,
    }
}

/// Notifications shown and not closed yet (id → what their buttons act on); at most [KEEP].
pub type Shown = Arc<Mutex<HashMap<u32, Pending>>>;
const KEEP: usize = 64;

/// org.freedesktop.Notifications.Notify's arguments: app name, replaces id, icon, summary, body,
/// actions, hints, timeout.
pub type NotifyArgs = (String, u32, String, String, String, Vec<String>, HashMap<&'static str, Value<'static>>, i32);

/// org.freedesktop.Notifications.Notify's arguments for [p].
pub fn notify_args(p: &Payload) -> NotifyArgs {
    let actions = p.actions.iter().flat_map(|(k, l)| [k.clone(), l.clone()]).collect();
    let mut hints = HashMap::new();
    hints.insert("desktop-entry", Value::from(p.desktop_entry.clone()));
    hints.insert("category", Value::from("x-maprisma.price-drop"));
    hints.insert("urgency", Value::U8(1));
    (p.app_name.clone(), 0, p.icon.clone(), p.summary.clone(), p.body.clone(), actions, hints, -1)
}

struct Relay {
    shown: Shown,
    policy: Policy,
}

/// The caller of a method: its uid and pid from the bus daemon.
async fn caller(connection: &Connection, sender: &str) -> Option<(u32, u32)> {
    let dbus = zbus::fdo::DBusProxy::new(connection).await.ok()?;
    let name = zbus::names::BusName::try_from(sender).ok()?;
    let uid = dbus.get_connection_unix_user(name.clone()).await.ok()?;
    let pid = dbus.get_connection_unix_process_id(name).await.ok()?;
    Some((uid, pid))
}

#[zbus::interface(name = "com.maprisma.PriceWatch.Tray")]
impl Relay {
    /// Shows the core's notification with its buttons; returns the notification server's id.
    async fn notify(&self, #[zbus(connection)] connection: &Connection, #[zbus(header)] header: zbus::message::Header<'_>, payload: String) -> zbus::fdo::Result<u32> {
        // only the core (or the gdbus it started), as this user
        let sender = header.sender().map(|s| s.to_string()).unwrap_or_default();
        let allowed = match caller(connection, &sender).await {
            Some((uid, pid)) => match pinned_programs(pid) {
                // the pid is still the caller's: the bus still gives it for the sender, so the
                // process read above (pinned by its start time) is the one that called
                Some((exe, parent)) => caller(connection, &sender).await == Some((uid, pid)) && self.policy.allows(uid, Some(&exe), parent.as_deref()),
                None => false,
            },
            None => false,
        };
        if !allowed {
            return Err(zbus::fdo::Error::AccessDenied("only maprisma-price-watch-core may send Price Watch notifications".into()));
        }
        let p = parse_payload(&payload).ok_or_else(|| zbus::fdo::Error::InvalidArgs("not a Price Watch notification".into()))?;
        let reply = connection
            .call_method(Some(NOTIFICATIONS), NOTIFICATIONS_PATH, Some(NOTIFICATIONS), "Notify", &notify_args(&p))
            .await
            .map_err(|e| zbus::fdo::Error::Failed(e.to_string()))?;
        let id: u32 = reply.body().deserialize().map_err(|e| zbus::fdo::Error::Failed(e.to_string()))?;
        // the server that answered: only its ActionInvoked counts for this id
        let server = reply.header().sender().map(|s| s.to_string()).unwrap_or_default();
        let mut shown = self.shown.lock().unwrap();
        if shown.len() >= KEEP {
            shown.clear();
        }
        shown.insert(id, Pending { watches: p.watches, open: p.open, server });
        Ok(id)
    }
}

/// Puts the relay on [connection] and claims its name. Ok(false): another bar process has it.
pub async fn serve(connection: &Connection, shown: Shown, policy: Policy) -> zbus::Result<bool> {
    connection.object_server().at(PATH, Relay { shown, policy }).await?;
    match connection.request_name_with_flags(NAME, zbus::fdo::RequestNameFlags::DoNotQueue.into()).await {
        Ok(_) => Ok(true),
        Err(zbus::Error::NameTaken) => Ok(false),
        Err(e) => Err(e),
    }
}

/// A notification event: (id, Some(action key)) for ActionInvoked, (id, None) for NotificationClosed.
pub fn decode(message: &zbus::Message) -> Option<(u32, Option<String>)> {
    let header = message.header();
    match header.member()?.as_str() {
        "ActionInvoked" => message.body().deserialize::<(u32, String)>().ok().map(|(id, key)| (id, Some(key))),
        "NotificationClosed" => message.body().deserialize::<(u32, u32)>().ok().map(|(id, _)| (id, None)),
        _ => None,
    }
}

/// Acts on the clicks of the notifications this relay showed: only signals from the server
/// that showed them count (anyone on the bus can send a signal); when the notification server
/// changes owner (a restart), every pending notification is forgotten, as its ids may be
/// reused. Returns only when the bus fails.
pub async fn listen(connection: &Connection, shown: Shown, programs: Programs, spawn: impl Fn(Command)) -> zbus::Result<()> {
    use zbus::{MatchRule, MessageStream, message::Type};
    let mut streams = vec![];
    for member in ["ActionInvoked", "NotificationClosed"] {
        let rule = MatchRule::builder().msg_type(Type::Signal).interface(NOTIFICATIONS)?.path(NOTIFICATIONS_PATH)?.member(member)?.build();
        streams.push(MessageStream::for_match_rule(rule, connection, Some(32)).await?);
    }
    let owner_rule = MatchRule::builder()
        .msg_type(Type::Signal)
        .sender("org.freedesktop.DBus")?
        .interface("org.freedesktop.DBus")?
        .member("NameOwnerChanged")?
        .add_arg(NOTIFICATIONS)?
        .build();
    streams.push(MessageStream::for_match_rule(owner_rule, connection, Some(8)).await?);
    let mut messages = futures_util::stream::select_all(streams);
    while let Some(message) = messages.next().await {
        let message = message?;
        let header = message.header();
        if header.member().is_some_and(|m| m.as_str() == "NameOwnerChanged") {
            shown.lock().unwrap().clear();
            continue;
        }
        let sender = header.sender().map(|s| s.to_string());
        let Some((id, key)) = decode(&message) else { continue };
        let pending = shown.lock().unwrap().get(&id).cloned();
        let Some(pending) = pending else { continue };
        if !from_its_server(sender.as_deref(), &pending) {
            continue;
        }
        match key {
            // a button: act once; the server closes the notification itself
            Some(key) => {
                if let Some(command) = action_command(&key, &pending, &programs) {
                    shown.lock().unwrap().remove(&id);
                    spawn(command);
                }
            }
            None => {
                shown.lock().unwrap().remove(&id);
            }
        }
    }
    Ok(())
}

/// Starts [c], or says why not.
pub fn spawn_logged(c: Command) {
    c.spawn_logged("maprisma-price-watch");
}

#[cfg(test)]
mod tests {
    use super::*;

    const PAYLOAD: &str = r#"{"app_name":"Maprisma Price Watch","icon":"com.maprisma.PriceWatch","desktop_entry":"com.maprisma.PriceWatch",
        "summary":"Guitar now €249.00 (−14 %) at Thomann","body":"Before: €289.00","watches":[4,2],"open":4,
        "actions":[["default","Öffnen"],["open","Öffnen"],["snooze","1 Tag stummschalten"],["rm -rf","evil"]]}"#;

    #[test]
    fn payloads() {
        let p = parse_payload(PAYLOAD).unwrap();
        assert_eq!(p.summary, "Guitar now €249.00 (−14 %) at Thomann");
        assert_eq!((p.watches.clone(), p.open), (vec![4, 2], 4));
        assert_eq!(p.actions.iter().map(|a| a.0.as_str()).collect::<Vec<_>>(), ["default", "open", "snooze"], "only our keys");
        let args = notify_args(&p);
        assert_eq!(args.5, ["default", "Öffnen", "open", "Öffnen", "snooze", "1 Tag stummschalten"]);
        assert_eq!(args.6.get("desktop-entry"), Some(&Value::from("com.maprisma.PriceWatch")));
        assert_eq!((args.1, args.7), (0, -1));
        // no buttons named: ours
        let bare = parse_payload(r#"{"summary":"x","watches":[9]}"#).unwrap();
        assert_eq!((bare.open, bare.actions.len()), (9, 3));
        assert!(parse_payload(r#"{"body":"no summary"}"#).is_none());
        assert!(parse_payload(r#"{"summary":"no watch"}"#).is_none());
        assert!(parse_payload("[]").is_none());
    }

    #[test]
    fn watch_ids_are_checked() {
        assert_eq!(parse_payload(r#"{"summary":"x","watches":[3,3,5],"open":5}"#).unwrap().watches, [3, 5], "each once");
        assert!(parse_payload(r#"{"summary":"x","watches":[3],"open":9}"#).is_none(), "Open must be one of them");
        assert!(parse_payload(r#"{"summary":"x","watches":[0]}"#).is_none());
        assert!(parse_payload(r#"{"summary":"x","watches":[-4]}"#).is_none());
        assert!(parse_payload(r#"{"summary":"x","watches":["1"]}"#).is_none());
        assert!(parse_payload(r#"{"summary":"x","watches":[]}"#).is_none());
        let many: Vec<String> = (1..=101).map(|i| i.to_string()).collect();
        assert!(parse_payload(&format!(r#"{{"summary":"x","watches":[{}]}}"#, many.join(","))).is_none());
        assert!(parse_payload(&format!(r#"{{"summary":"{}","watches":[1]}}"#, "x".repeat(5000))).is_none());
    }

    #[test]
    fn caller_policy() {
        let p = Policy { uid: 1000, cores: vec!["/opt/pw/bin/maprisma-price-watch-core".into()] };
        let core = std::path::Path::new("/opt/pw/bin/maprisma-price-watch-core");
        let gdbus = std::path::Path::new("/usr/bin/gdbus");
        let other = std::path::Path::new("/usr/bin/python3");
        assert!(p.allows(1000, Some(core), None));
        assert!(p.allows(1000, Some(gdbus), Some(core)), "the core's gdbus call");
        assert!(!p.allows(1000, Some(gdbus), Some(other)), "gdbus from anything else");
        assert!(!p.allows(1000, Some(other), Some(core)));
        assert!(!p.allows(1001, Some(core), None), "another user");
        assert!(!p.allows(1000, None, None));
        // this process's own program and parent, read from /proc
        let me = std::process::id();
        assert_eq!(exe_of(me), std::env::current_exe().ok());
        assert_eq!(parent_of(me), Some(std::os::unix::process::parent_id()));
    }

    #[test]
    fn callers_are_pinned_by_start_time() {
        let me = std::process::id();
        let p = pins(me).unwrap();
        assert_eq!(p.parent, std::os::unix::process::parent_id());
        assert!(p.parent_start.is_some());
        assert_eq!(pinned_programs(me), Some((std::env::current_exe().unwrap(), exe_of(p.parent))));
        // a process that is gone: refused
        let mut child = std::process::Command::new("true").spawn().unwrap();
        let pid = child.id();
        child.wait().unwrap();
        assert_eq!(start_time(pid), None);
        assert_eq!(pinned_programs(pid), None);
        // a started child has a later start time than this process
        let mut child = std::process::Command::new("sleep").arg("5").spawn().unwrap();
        assert!(start_time(child.id()).unwrap() >= p.start);
        assert_eq!(pinned_programs(child.id()).unwrap().1, std::env::current_exe().ok(), "its parent is this test");
        child.kill().unwrap();
        child.wait().unwrap();
        assert_eq!(pinned_programs(child.id()), None);
    }

    #[test]
    fn signals_only_from_the_server_that_showed_it() {
        let pending = Pending { watches: vec![1], open: 1, server: ":1.7".into() };
        assert!(from_its_server(Some(":1.7"), &pending));
        assert!(!from_its_server(Some(":1.99"), &pending), "anyone else on the bus");
        assert!(!from_its_server(None, &pending));
        assert!(!from_its_server(Some(""), &Pending { server: String::new(), ..pending.clone() }));
    }

    #[test]
    fn buttons_to_commands() {
        let programs = Programs { window: "w".into(), core: "c".into() };
        let pending = Pending { watches: vec![4, 2], open: 4, server: ":1.2".into() };
        assert_eq!(action_command("open", &pending, &programs), Some(programs.show_watch(4)));
        assert_eq!(action_command("default", &pending, &programs), Some(programs.show_watch(4)));
        assert_eq!(action_command("snooze", &pending, &programs), Some(programs.snooze(&[4, 2])));
        assert_eq!(action_command("snooze", &Pending { watches: vec![], open: 1, server: String::new() }, &programs), None);
        assert_eq!(action_command("inline-reply", &pending, &programs), None);
    }
}
