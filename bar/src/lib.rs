//! Maprisma Price Watch's bar icon, shared by the COSMIC applet (`maprisma-price-watch-applet`)
//! and the SNI tray for KDE Plasma and Hyprland (`maprisma-price-watch-tray`):
//!
//! - [state]: what the icon shows (idle, a run going on, new drops, attention, paused), from the
//!   core's `status` and the runner lock;
//! - [relay]: `com.maprisma.PriceWatch.Tray` on the session bus, which shows the core's
//!   notifications with the buttons Open and Snooze 1 day and acts on them (a oneshot timer run
//!   can't wait for a click);
//! - [programs]: the commands the icon starts (argv only, never a shell).
pub mod i18n;
pub mod lock;
pub mod paths;
pub mod programs;
pub mod relay;
/// Re-read a file only after it changed (maprisma-kit-applet's).
pub use maprisma_kit_applet::stamp;
pub mod state;

/// The applet's id (its desktop entry and icon names), as every Maprisma panel applet.
pub const APP_ID: &str = "io.github.ubruckhaus.CosmicMaprismaPriceWatch";
/// The tray's own name (one tray per session).
pub const TRAY_NAME: &str = "io.github.ubruckhaus.CosmicMaprismaPriceWatch.Tray";
/// The StatusNotifierItem `Id` (Maprisma Settings' `kdeId`, Maprisma Shell's `tray:<id>`).
pub const SNI_ID: &str = "maprisma-price-watch";
