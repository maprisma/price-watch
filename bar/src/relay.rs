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
    let watches: Vec<i64> = v.get("watches").and_then(|w| w.as_array()).map(|a| a.iter().filter_map(|x| x.as_i64()).collect()).unwrap_or_default();
    let open = v.get("open").and_then(|x| x.as_i64()).or_else(|| watches.first().copied())?;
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
        body: s("body", ""),
        watches,
        open,
        actions,
    })
}

/// What a shown notification's buttons act on.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Pending {
    pub watches: Vec<i64>,
    pub open: i64,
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

/// org.freedesktop.Notifications.Notify's arguments for [p].
pub fn notify_args(p: &Payload) -> (String, u32, String, String, String, Vec<String>, HashMap<&'static str, Value<'static>>, i32) {
    let actions = p.actions.iter().flat_map(|(k, l)| [k.clone(), l.clone()]).collect();
    let mut hints = HashMap::new();
    hints.insert("desktop-entry", Value::from(p.desktop_entry.clone()));
    hints.insert("category", Value::from("x-maprisma.price-drop"));
    hints.insert("urgency", Value::U8(1));
    (p.app_name.clone(), 0, p.icon.clone(), p.summary.clone(), p.body.clone(), actions, hints, -1)
}

struct Relay {
    shown: Shown,
}

#[zbus::interface(name = "com.maprisma.PriceWatch.Tray")]
impl Relay {
    /// Shows the core's notification with its buttons; returns the notification server's id.
    async fn notify(&self, #[zbus(connection)] connection: &Connection, payload: String) -> zbus::fdo::Result<u32> {
        let p = parse_payload(&payload).ok_or_else(|| zbus::fdo::Error::InvalidArgs("not a Price Watch notification".into()))?;
        let reply = connection
            .call_method(Some(NOTIFICATIONS), NOTIFICATIONS_PATH, Some(NOTIFICATIONS), "Notify", &notify_args(&p))
            .await
            .map_err(|e| zbus::fdo::Error::Failed(e.to_string()))?;
        let id: u32 = reply.body().deserialize().map_err(|e| zbus::fdo::Error::Failed(e.to_string()))?;
        let mut shown = self.shown.lock().unwrap();
        if shown.len() >= KEEP {
            shown.clear();
        }
        shown.insert(id, Pending { watches: p.watches, open: p.open });
        Ok(id)
    }
}

/// Puts the relay on [connection] and claims its name. Ok(false): another bar process has it.
pub async fn serve(connection: &Connection, shown: Shown) -> zbus::Result<bool> {
    connection.object_server().at(PATH, Relay { shown }).await?;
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

/// Acts on the clicks of the notifications this relay showed (others' are ignored); returns
/// only when the bus fails.
pub async fn listen(connection: &Connection, shown: Shown, programs: Programs, spawn: impl Fn(Command)) -> zbus::Result<()> {
    use zbus::{MatchRule, MessageStream, message::Type};
    let mut streams = vec![];
    for member in ["ActionInvoked", "NotificationClosed"] {
        let rule = MatchRule::builder().msg_type(Type::Signal).interface(NOTIFICATIONS)?.path(NOTIFICATIONS_PATH)?.member(member)?.build();
        streams.push(MessageStream::for_match_rule(rule, connection, Some(32)).await?);
    }
    let mut messages = futures_util::stream::select_all(streams);
    while let Some(message) = messages.next().await {
        let Some((id, key)) = decode(&message?) else { continue };
        let pending = shown.lock().unwrap().get(&id).cloned();
        let Some(pending) = pending else { continue };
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
    if let Err(e) = c.spawn() {
        eprintln!("maprisma-price-watch: could not start {}: {e}", c.program.display());
    }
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
    fn buttons_to_commands() {
        let programs = Programs { window: "w".into(), core: "c".into() };
        let pending = Pending { watches: vec![4, 2], open: 4 };
        assert_eq!(action_command("open", &pending, &programs), Some(programs.show_watch(4)));
        assert_eq!(action_command("default", &pending, &programs), Some(programs.show_watch(4)));
        assert_eq!(action_command("snooze", &pending, &programs), Some(programs.snooze(&[4, 2])));
        assert_eq!(action_command("snooze", &Pending { watches: vec![], open: 1 }, &programs), None);
        assert_eq!(action_command("inline-reply", &pending, &programs), None);
    }
}
