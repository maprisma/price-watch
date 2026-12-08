//! maprisma-price-watch-applet: Price Watch's icon in the COSMIC panel (KDE and Hyprland have the
//! tray). Minimal on purpose: the icon shows the state (idle, a run going on, new drops with their
//! count, attention, paused) and a click toggles the window (`maprisma-price-watch --toggle`).
//! Like the tray it owns `com.maprisma.PriceWatch.Tray`, the relay that shows the core's
//! notifications with the buttons Open and Snooze 1 day and acts on them.
use price_watch_bar::paths::Paths;
use price_watch_bar::programs::Programs;
use price_watch_bar::state::{self, Look, Poller, Status};
use price_watch_bar::{APP_ID, relay};
use std::sync::LazyLock;
use std::time::Duration;

use cosmic::app::{Core, Task};
use cosmic::applet::cosmic_panel_config::PanelAnchor;
use cosmic::iced::widget::svg as iced_svg;
use cosmic::iced::{Alignment, Subscription};
use cosmic::widget::{Id, autosize, button, icon, row, text};
use cosmic::{Element, theme};

static AUTOSIZE_ID: LazyLock<Id> = LazyLock::new(|| Id::new("price-watch-autosize"));

fn main() -> cosmic::iced::Result {
    cosmic::applet::run::<Applet>(())
}

#[derive(Default)]
struct Applet {
    core: Core,
    status: Status,
}

#[derive(Debug, Clone)]
enum Message {
    Toggle,
    Status(Status),
}

/// The state every 3 s (the core asked only when its files changed), and the notification relay
/// on the session bus for as long as the applet runs.
fn watch() -> Subscription<Message> {
    Subscription::run(|| {
        cosmic::iced::stream::channel(8, |mut output: cosmic::iced::futures::channel::mpsc::Sender<Message>| async move {
            let paths = Paths::session();
            let programs = Programs::session();
            // the relay (kept while the applet runs; retried when the bus went away)
            let relay_programs = programs.clone();
            tokio::spawn(async move {
                loop {
                    if let Ok(connection) = zbus::Connection::session().await {
                        let shown = relay::Shown::default();
                        if let Ok(true) = relay::serve(&connection, shown.clone(), relay::Policy::session(&relay_programs)).await {
                            let _ = relay::listen(&connection, shown, relay_programs.clone(), relay::spawn_logged).await;
                        } else {
                            // another bar process has it: keep the connection, look again later
                            tokio::time::sleep(Duration::from_secs(60)).await;
                        }
                    }
                    tokio::time::sleep(Duration::from_secs(5)).await;
                }
            });
            let mut poller = Poller::new(paths.clone());
            let mut known = Status::default();
            let mut delivered = None;
            let mut settings = price_watch_bar::stamp::Watch::default();
            let mut last: Option<Status> = None;
            loop {
                let language_changed = settings.changed(&paths.settings());
                if language_changed {
                    price_watch_bar::i18n::set_language(&paths.language());
                }
                if poller.due(std::time::Instant::now()) {
                    known = state::read_status(&programs).await.unwrap_or_default();
                }
                let mut status = known.clone();
                status.running = poller.running();
                if state::should_deliver(&status, delivered, std::time::Instant::now()) {
                    delivered = Some(std::time::Instant::now());
                    relay::spawn_logged(programs.deliver());
                }
                // sent on only when it changed (or the language did)
                if (language_changed || last.as_ref() != Some(&status)) && output.try_send(Message::Status(status.clone())).is_ok() {
                    last = Some(status);
                }
                tokio::time::sleep(Duration::from_secs(3)).await;
            }
        })
    })
}

impl cosmic::Application for Applet {
    type Executor = cosmic::SingleThreadExecutor;
    type Flags = ();
    type Message = Message;
    const APP_ID: &'static str = APP_ID;

    fn core(&self) -> &Core {
        &self.core
    }

    fn core_mut(&mut self) -> &mut Core {
        &mut self.core
    }

    fn init(core: Core, _flags: ()) -> (Self, Task<Message>) {
        (Self { core, ..Default::default() }, Task::none())
    }

    fn subscription(&self) -> Subscription<Message> {
        watch()
    }

    fn update(&mut self, message: Message) -> Task<Message> {
        match message {
            Message::Toggle => relay::spawn_logged(Programs::session().toggle()),
            Message::Status(status) => self.status = status,
        }
        Task::none()
    }

    fn view(&self) -> Element<'_, Message> {
        let horizontal = matches!(self.core.applet.anchor, PanelAnchor::Top | PanelAnchor::Bottom);
        let padding = self.core.applet.suggested_padding(true).0;
        let size = self.core.applet.suggested_size(true).0;
        let look = state::look(&self.status);
        let mut bar_icon = icon::from_name(state::icon(look)).size(size).symbolic(true).icon();
        if look == Look::Running {
            // in the accent while a run goes on, as every Maprisma bar icon that is on
            bar_icon = bar_icon.class(theme::Svg::custom(|theme: &cosmic::Theme| iced_svg::Style { color: Some(theme.cosmic().accent_color().into()) }));
        }
        let content: Element<Message> = if look == Look::Drops {
            row![bar_icon, text::caption(self.status.unread.to_string())].spacing(2).align_y(Alignment::Center).into()
        } else {
            bar_icon.into()
        };
        let button = button::custom(content)
            .padding(if horizontal { [0, padding] } else { [padding, 0] })
            .on_press_down(Message::Toggle)
            .class(theme::Button::AppletIcon);
        autosize::autosize(cosmic::widget::tooltip(button, text::body(state::status_lines(&self.status).join("\n")), cosmic::widget::tooltip::Position::Bottom), AUTOSIZE_ID.clone()).into()
    }

    fn style(&self) -> Option<cosmic::iced::theme::Style> {
        Some(cosmic::applet::style())
    }
}
