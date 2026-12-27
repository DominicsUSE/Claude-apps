//! What the window shows, and where everything is. No Windows calls, so it can be tested
//! anywhere.

use crate::settings::{Appearance, Settings};
use nearglass_airplay::profile::PROFILES;

#[derive(Debug, Clone, PartialEq)]
pub enum Screen {
    /// First run. Nothing listens yet.
    Welcome,
    /// Not receiving. iPhones cannot see this computer.
    Off,
    Starting,
    Ready,
    Code(String),
    Ask(String),
    Connecting(String),
    Mirroring(String),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Tone {
    Neutral,
    Warning,
    Error,
}

/// Why iPhones may not find this computer, as far as Windows can tell.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Obstacle {
    NoNetwork,
    PublicNetwork,
    Firewall,
}

impl Obstacle {
    pub fn text(self) -> &'static str {
        match self {
            Obstacle::NoNetwork => "This computer is not connected to a network. Connect it to the same Wi-Fi network as the iPhone.",
            Obstacle::PublicNetwork => "Windows treats this network as public, so iPhones cannot see this computer. If it is your own network, set it to Private.",
            Obstacle::Firewall => "Windows Firewall is hiding this computer from iPhones. Allowing Nearglass on private networks needs an administrator's permission.",
        }
    }

    fn fix(self) -> &'static str {
        match self {
            Obstacle::NoNetwork | Obstacle::PublicNetwork => "Open network settings",
            Obstacle::Firewall => "Allow through firewall",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Section {
    General,
    Connection,
    Video,
    Appearance,
    Privacy,
}

impl Section {
    pub const ALL: [Section; 5] =
        [Section::General, Section::Connection, Section::Video, Section::Appearance, Section::Privacy];

    pub fn name(self) -> &'static str {
        match self {
            Section::General => "General",
            Section::Connection => "Connection",
            Section::Video => "Video",
            Section::Appearance => "Appearance",
            Section::Privacy => "Privacy",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Switch {
    OpenWithWindows,
    Tray,
    ReceiveOnOpen,
    Receiving,
    GraphicsCard,
    Enlarge,
    FullscreenOnConnect,
    OnTop,
    Stats,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Action {
    Start,
    Allow,
    Decline,
    Disconnect,
    ToggleFullscreen,
    Fix,
    OpenSettings,
    CloseSettings,
    Show(Section),
    Toggle(Switch),
    Profile(usize),
    Look(Appearance),
    Forget(usize),
    ForgetAll,
    ClearLog,
    CopyReport,
    Licences,
}

/// A remembered iPhone, as shown in the settings.
#[derive(Debug, Clone, PartialEq)]
pub struct PhoneRow {
    pub id: String,
    pub name: String,
    pub detail: String,
}

pub struct Model {
    pub screen: Screen,
    pub computer: String,
    pub note: Option<(Tone, String)>,
    /// `None` until Windows has been asked for the first time.
    pub network: Option<Result<(), Obstacle>>,
    /// Another device looked for AirPlay receivers a moment ago.
    pub search_heard: bool,
    pub settings: Settings,
    pub open_with_windows: bool,
    pub phones: Vec<PhoneRow>,
    /// The settings page covers whatever `screen` says while this is set.
    pub section: Option<Section>,
    pub fullscreen: bool,
    pub hover: Option<Action>,
    pub focus: Option<Action>,
}

impl Model {
    pub fn new(computer: String, settings: Settings) -> Self {
        Self {
            screen: if settings.welcomed { Screen::Off } else { Screen::Welcome },
            computer,
            note: None,
            network: None,
            search_heard: false,
            settings,
            open_with_windows: false,
            phones: Vec::new(),
            section: None,
            fullscreen: false,
            hover: None,
            focus: None,
        }
    }

    pub fn obstacle(&self) -> Option<Obstacle> {
        self.network.and_then(Result::err)
    }

    pub fn receiving(&self) -> bool {
        !matches!(self.screen, Screen::Welcome | Screen::Off)
    }

    /// The picture is on screen right now.
    pub fn showing_video(&self) -> bool {
        self.section.is_none() && matches!(self.screen, Screen::Mirroring(_))
    }

    fn is_on(&self, s: Switch) -> bool {
        let c = &self.settings;
        match s {
            Switch::OpenWithWindows => self.open_with_windows,
            Switch::Receiving => self.receiving(),
            Switch::Tray => c.tray,
            Switch::ReceiveOnOpen => c.receive_on_open,
            Switch::GraphicsCard => c.graphics_card,
            Switch::Enlarge => c.enlarge,
            Switch::FullscreenOnConnect => c.fullscreen_on_connect,
            Switch::OnTop => c.on_top,
            Switch::Stats => c.stats,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct Rect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

impl Rect {
    pub const fn new(x: f32, y: f32, w: f32, h: f32) -> Self {
        Self { x, y, w, h }
    }

    pub fn contains(&self, x: f32, y: f32) -> bool {
        x >= self.x && x < self.x + self.w && y >= self.y && y < self.y + self.h
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Icon {
    Back,
    Settings,
    Statistics,
    FullScreen,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Style {
    Primary,
    Plain,
    Choice {
        selected: bool,
    },
    Switch {
        on: bool,
    },
    Tab {
        selected: bool,
    },
    /// The label is a tooltip.
    Icon(Icon),
}

#[derive(Debug, Clone)]
pub struct Button {
    pub action: Action,
    pub rect: Rect,
    pub label: String,
    pub detail: String,
    pub style: Style,
}

impl Button {
    fn new(action: Action, rect: Rect, label: impl Into<String>, style: Style) -> Self {
        Self { action, rect, label: label.into(), detail: String::new(), style }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TextStyle {
    Heading,
    Strong,
    Quiet,
    Warning,
}

/// Fixed text on the settings page.
#[derive(Debug, Clone)]
pub struct Label {
    pub rect: Rect,
    pub text: String,
    pub style: TextStyle,
}

pub const TOOLBAR: f32 = 44.0;
pub const FOOTER: f32 = 44.0;
pub const COLUMN: f32 = 400.0;
pub const MIN_SIZE: (i32, i32) = (460, 600);

/// Where the ready screen puts its text, and the drawing beside it when there is room.
pub const DRAWING: (f32, f32) = (156.0, 316.0);
const GAP: f32 = 72.0;
const READY_BLOCK: f32 = 340.0;
pub const READY_NOTE: f32 = 216.0;

pub fn ready_layout(w: f32, h: f32) -> (f32, f32, Option<Rect>) {
    let top = ((h - FOOTER - READY_BLOCK) / 2.0).max(24.0).floor();
    let whole = COLUMN + GAP + DRAWING.0;
    if w < whole + 80.0 {
        return (left(w), top, None);
    }
    let x = ((w - whole) / 2.0).floor();
    (x, top, Some(Rect::new(x + COLUMN + GAP, top, DRAWING.0, DRAWING.1)))
}

/// Left edge of the text column on the simple screens.
pub fn left(w: f32) -> f32 {
    ((w - COLUMN) / 2.0).max(24.0).floor()
}

pub fn column_width(w: f32) -> f32 {
    COLUMN.min(w - 48.0)
}

/// Top of the short centred screens: code, question, connecting, not receiving.
pub fn message_top(h: f32) -> f32 {
    ((h - FOOTER - 220.0) / 2.0).max(24.0).floor()
}

pub fn welcome_top(h: f32) -> f32 {
    ((h - FOOTER - 440.0) / 2.0).max(20.0).floor()
}

/// Distances from `welcome_top`.
pub const WELCOME_BUTTON: f32 = 292.0;
pub const WELCOME_NOTE: f32 = 346.0;

/// The part of the window the picture may use.
pub fn video_area(model: &Model, w: f32, h: f32) -> Rect {
    let top = if model.fullscreen { 0.0 } else { TOOLBAR };
    Rect::new(0.0, top, w, (h - top).max(1.0))
}

/// Largest rectangle with the picture's shape inside `area`, centred. Never stretches or crops.
/// Without `enlarge` the picture is not shown larger than its own size.
pub fn fit(area: Rect, (w, h): (u32, u32), enlarge: bool) -> Rect {
    let (w, h) = (w.max(1) as f32, h.max(1) as f32);
    let mut scale = (area.w / w).min(area.h / h);
    if !enlarge {
        scale = scale.min(1.0);
    }
    let (w, h) = ((w * scale).round(), (h * scale).round());
    Rect::new(area.x + ((area.w - w) / 2.0).floor(), area.y + ((area.h - h) / 2.0).floor(), w, h)
}

pub fn buttons(model: &Model, w: f32, h: f32) -> Vec<Button> {
    if model.section.is_some() {
        return settings_page(model, w, h).1;
    }
    let x = left(w);
    let row = |y: f32| Rect::new(x, message_top(h) + y, 120.0, 36.0);
    let start = |r: Rect| Button::new(Action::Start, Rect { w: 160.0, ..r }, "Start mirroring", Style::Primary);
    let fix = |x: f32, y: f32| {
        model.obstacle().map(|o| Button::new(Action::Fix, Rect::new(x, y, 190.0, 34.0), o.fix(), Style::Plain))
    };
    let mut all = Vec::new();
    match &model.screen {
        Screen::Welcome => {
            let top = welcome_top(h);
            all.push(start(Rect::new(x, top + WELCOME_BUTTON, 160.0, 40.0)));
            all.extend(fix(x, top + WELCOME_NOTE + 56.0));
        }
        Screen::Off => all.push(start(row(136.0))),
        Screen::Ready => {
            let (x, top, _) = ready_layout(w, h);
            if model.note.is_none() {
                all.extend(fix(x, top + READY_NOTE + 64.0));
            }
        }
        Screen::Ask(_) => {
            all.push(Button::new(Action::Allow, row(136.0), "Allow", Style::Primary));
            let r = row(136.0);
            all.push(Button::new(Action::Decline, Rect { x: r.x + 132.0, ..r }, "Decline", Style::Plain));
        }
        Screen::Connecting(_) => all.push(Button::new(Action::Disconnect, row(136.0), "Cancel", Style::Plain)),
        Screen::Starting | Screen::Code(_) => {}
        Screen::Mirroring(_) if model.fullscreen => return all,
        Screen::Mirroring(_) => {
            let icon = |action, x: f32, label: &str, icon| {
                Button::new(action, Rect::new(x, 5.0, 38.0, 34.0), label, Style::Icon(icon))
            };
            all.push(icon(Action::Toggle(Switch::Stats), w - 252.0, "Statistics (F3)", Icon::Statistics));
            all.push(icon(Action::ToggleFullscreen, w - 210.0, "Full screen (F11)", Icon::FullScreen));
            all.push(icon(Action::OpenSettings, w - 168.0, "Settings", Icon::Settings));
            let r = Rect::new(w - 122.0, 7.0, 112.0, 30.0);
            all.push(Button::new(Action::Disconnect, r, "Disconnect", Style::Plain));
            return all;
        }
    }
    let r = Rect::new(w - 104.0, h - FOOTER + 7.0, 92.0, 30.0);
    all.push(Button::new(Action::OpenSettings, r, "Settings", Style::Plain));
    all
}

/// Everything on the settings page. It never scrolls: long lists are cut and say so.
pub fn settings_page(model: &Model, w: f32, h: f32) -> (Vec<Label>, Vec<Button>) {
    let Some(section) = model.section else { return Default::default() };
    let mut p = Page { x: 24.0, y: 112.0, w: w - 48.0, labels: vec![], buttons: vec![] };
    p.labels.push(Label {
        rect: Rect::new(58.0, 10.0, 300.0, 36.0),
        text: "Settings".into(),
        style: TextStyle::Heading,
    });
    p.buttons.push(Button::new(
        Action::CloseSettings,
        Rect::new(12.0, 10.0, 38.0, 36.0),
        "Back (Esc)",
        Style::Icon(Icon::Back),
    ));
    let wide = w >= 720.0;
    for (i, s) in Section::ALL.into_iter().enumerate() {
        let i = i as f32;
        let rect = if wide {
            Rect::new(12.0, 64.0 + i * 40.0, 172.0, 36.0)
        } else {
            let each = (w - 24.0) / Section::ALL.len() as f32;
            Rect::new(12.0 + i * each, 60.0, each - 2.0, 34.0)
        };
        p.buttons.push(Button::new(Action::Show(s), rect, s.name(), Style::Tab { selected: s == section }));
    }
    if wide {
        (p.x, p.y, p.w) = (224.0, 64.0, (w - 224.0 - 32.0).min(560.0));
    }

    match section {
        Section::General => {
            p.switch(
                model,
                Switch::OpenWithWindows,
                "Open when Windows starts",
                "Starts in the background, without a window in front",
            );
            p.switch(
                model,
                Switch::ReceiveOnOpen,
                "Be ready when Nearglass opens",
                "iPhones see this computer right away",
            );
            p.switch(
                model,
                Switch::Tray,
                "Keep running when closed",
                "Stays in the notification area next to the clock",
            );
            p.y += 12.0;
            p.row(&[(Action::CopyReport, "Copy report", 120.0), (Action::Licences, "Third-party licences", 164.0)]);
            p.note(54.0, "The report helps with problems. It holds timings and the iPhone's model and iOS version, but no names, addresses, codes or pictures.");
            p.note(20.0, &format!("Nearglass {}", env!("CARGO_PKG_VERSION")));
        }
        Section::Connection => {
            p.switch(
                model,
                Switch::Receiving,
                "Receive from iPhones",
                "When off, this computer is invisible and accepts nothing",
            );
            p.note(20.0, &format!("Shown on the iPhone as \u{201c}{}\u{201d}", model.computer));
            if let Some(o) = model.obstacle() {
                p.label(38.0, o.text(), TextStyle::Warning);
                p.row(&[(Action::Fix, o.fix(), 190.0)]);
            } else if model.network.is_some() {
                p.note(20.0, "Windows Firewall lets iPhones reach this computer.");
            }
            p.y += 8.0;
            p.label(24.0, "Connection mode", TextStyle::Strong);
            for (i, m) in PROFILES.iter().enumerate() {
                let label = format!("{}   {}", m.name, m.summary);
                p.choice(Action::Profile(i), &label, i == model.settings.profile);
            }
        }
        Section::Video => {
            p.switch(
                model,
                Switch::GraphicsCard,
                "Use the graphics card",
                "Lowers processor use. Applies to the next connection",
            );
            p.switch(model, Switch::Enlarge, "Fill the window", "When off, the picture never exceeds its own size");
            p.switch(
                model,
                Switch::FullscreenOnConnect,
                "Full screen when an iPhone connects",
                "Press Esc to leave it",
            );
            p.switch(model, Switch::OnTop, "Stay above other windows", "Only while an iPhone is shown");
            p.switch(
                model,
                Switch::Stats,
                "Show statistics over the picture",
                "Frame rate, delay and network. F3 does the same",
            );
            p.y += 8.0;
            p.note(40.0, "The iPhone chooses the resolution and frame rate, so there is no setting for them here.");
        }
        Section::Appearance => {
            for (a, label) in
                [(Appearance::System, "Same as Windows"), (Appearance::Light, "Light"), (Appearance::Dark, "Dark")]
            {
                p.choice(Action::Look(a), label, a == model.settings.appearance);
            }
        }
        Section::Privacy => {
            p.note(58.0, "The picture travels directly from the iPhone to this computer. It is never recorded, saved or sent anywhere else, and Nearglass keeps no history of connections.");
            p.label(24.0, "Remembered iPhones", TextStyle::Strong);
            if model.phones.is_empty() {
                p.note(40.0, "None. An iPhone is remembered after its code was entered, in the connection mode that asks for one.");
            }
            let room = ((h - 24.0 - 130.0 - p.y) / 44.0).max(1.0) as usize;
            for (i, phone) in model.phones.iter().take(room).enumerate() {
                let r = Rect::new(p.x, p.y, p.w - 92.0, 19.0);
                p.labels.push(Label { rect: r, text: phone.name.clone(), style: TextStyle::Strong });
                p.labels.push(Label {
                    rect: Rect { y: r.y + 19.0, h: 18.0, ..r },
                    text: phone.detail.clone(),
                    style: TextStyle::Quiet,
                });
                let r = Rect::new(p.x + p.w - 80.0, p.y + 4.0, 80.0, 30.0);
                p.buttons.push(Button::new(Action::Forget(i), r, "Forget", Style::Plain));
                p.y += 44.0;
            }
            if model.phones.len() > room {
                p.note(20.0, &format!("And {} more", model.phones.len() - room));
            }
            p.y += 4.0;
            if model.phones.is_empty() {
                p.row(&[(Action::ClearLog, "Clear log", 100.0)]);
            } else {
                p.row(&[(Action::ForgetAll, "Forget all", 100.0), (Action::ClearLog, "Clear log", 100.0)]);
            }
            p.note(
                40.0,
                "A forgotten iPhone needs a new code next time. The log holds only the technical steps of this run.",
            );
        }
    }
    if let Some((tone, text)) = &model.note {
        if section == Section::General || section == Section::Privacy {
            let style = if *tone == Tone::Neutral { TextStyle::Strong } else { TextStyle::Warning };
            p.label(24.0, text, style);
        }
    }
    (p.labels, p.buttons)
}

/// Stacks the parts of a settings section from top to bottom.
struct Page {
    x: f32,
    y: f32,
    w: f32,
    labels: Vec<Label>,
    buttons: Vec<Button>,
}

impl Page {
    fn label(&mut self, h: f32, text: &str, style: TextStyle) {
        self.labels.push(Label { rect: Rect::new(self.x, self.y, self.w, h), text: text.into(), style });
        self.y += h + 6.0;
    }

    fn note(&mut self, h: f32, text: &str) {
        self.label(h, text, TextStyle::Quiet);
    }

    fn switch(&mut self, model: &Model, s: Switch, label: &str, detail: &str) {
        let rect = Rect::new(self.x - 8.0, self.y, self.w + 8.0, 50.0);
        let b = Button::new(Action::Toggle(s), rect, label, Style::Switch { on: model.is_on(s) });
        self.buttons.push(Button { detail: detail.into(), ..b });
        self.y += 54.0;
    }

    fn choice(&mut self, action: Action, label: &str, selected: bool) {
        let rect = Rect::new(self.x - 8.0, self.y, self.w + 8.0, 36.0);
        self.buttons.push(Button::new(action, rect, label, Style::Choice { selected }));
        self.y += 38.0;
    }

    fn row(&mut self, all: &[(Action, &str, f32)]) {
        let mut x = self.x;
        for (action, label, w) in all {
            self.buttons.push(Button::new(*action, Rect::new(x, self.y, *w, 32.0), *label, Style::Plain));
            x += w + 12.0;
        }
        self.y += 42.0;
    }
}

/// The next control for the Tab key.
pub fn next_focus(model: &Model, w: f32, h: f32, back: bool) -> Option<Action> {
    let all: Vec<Action> = buttons(model, w, h).iter().map(|b| b.action).collect();
    let n = all.len();
    if n == 0 {
        return None;
    }
    let at = model.focus.and_then(|f| all.iter().position(|a| *a == f));
    Some(match (at, back) {
        (None, false) => all[0],
        (None, true) => all[n - 1],
        (Some(i), false) => all[(i + 1) % n],
        (Some(i), true) => all[(i + n - 1) % n],
    })
}

/// "Last used 3 days ago", from the age of the last session.
pub fn last_used(age: Option<std::time::Duration>) -> String {
    match age.map(|a| a.as_secs() / 86_400) {
        None => "Not used yet".into(),
        Some(0) => "Used in the last 24 hours".into(),
        Some(1) => "Last used yesterday".into(),
        Some(n) => format!("Last used {n} days ago"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The smallest window up to a 4K screen.
    const SIZES: [(f32, f32); 6] =
        [(460.0, 600.0), (719.0, 600.0), (720.0, 600.0), (900.0, 680.0), (640.0, 1000.0), (3840.0, 2160.0)];

    fn models() -> Vec<Model> {
        let n = || "Phone".to_string();
        let new = || Model::new("PC".into(), Settings::default());
        let mut all = Vec::new();
        for screen in [
            Screen::Welcome,
            Screen::Off,
            Screen::Starting,
            Screen::Ready,
            Screen::Code("1234".into()),
            Screen::Ask(n()),
            Screen::Connecting(n()),
            Screen::Mirroring(n()),
        ] {
            for network in [None, Some(Ok(())), Some(Err(Obstacle::Firewall))] {
                all.push(Model { screen: screen.clone(), network, ..new() });
            }
        }
        for section in Section::ALL {
            for phones in [0, 1, 40] {
                let row = PhoneRow { id: n(), name: n(), detail: last_used(None) };
                all.push(Model {
                    section: Some(section),
                    screen: Screen::Ready,
                    network: Some(Err(Obstacle::Firewall)),
                    phones: vec![row; phones],
                    note: Some((Tone::Neutral, "Report copied.".into())),
                    ..new()
                });
            }
        }
        all
    }

    fn apart(r: Rect, s: Rect) -> bool {
        r.x + r.w <= s.x || s.x + s.w <= r.x || r.y + r.h <= s.y || s.y + s.h <= r.y
    }

    #[test]
    fn nothing_overlaps_or_leaves_the_window() {
        for (w, h) in SIZES {
            for model in models() {
                let mut parts: Vec<(String, Rect)> =
                    buttons(&model, w, h).iter().map(|b| (format!("{:?}", b.action), b.rect)).collect();
                parts.extend(settings_page(&model, w, h).0.into_iter().map(|l| (l.text, l.rect)));
                if model.section.is_none() && model.screen == Screen::Ready {
                    parts.extend(ready_layout(w, h).2.map(|r| ("drawing".into(), r)));
                }
                for (i, (name, r)) in parts.iter().enumerate() {
                    let inside = r.x >= 0.0 && r.y >= 0.0 && r.x + r.w <= w && r.y + r.h <= h;
                    assert!(inside, "{name} leaves {w}x{h} in {:?}: {r:?}", model.section);
                    for (other, s) in &parts[i + 1..] {
                        assert!(apart(*r, *s), "{name} overlaps {other} at {w}x{h} in {:?}", model.section);
                    }
                }
            }
        }
    }

    #[test]
    fn switch_texts_fit_the_smallest_window() {
        for model in models() {
            for b in buttons(&model, 460.0, 600.0) {
                assert!(b.detail.len() <= 58, "{}", b.detail);
            }
        }
    }

    #[test]
    fn picture_keeps_its_shape() {
        for size in [(886, 1920), (1920, 886), (1, 1)] {
            for (w, h) in [(300.0, 900.0), (1900.0, 400.0), (3840.0, 2160.0)] {
                for enlarge in [true, false] {
                    let area = Rect::new(0.0, 44.0, w, h);
                    let r = fit(area, size, enlarge);
                    assert!(r.w <= w && r.h <= h && r.x >= 0.0 && r.y >= 44.0);
                    assert!(enlarge || r.w <= size.0 as f32);
                    let (want, got) = (size.0 as f32 / size.1 as f32, r.w / r.h);
                    assert!((want / got - 1.0).abs() < 0.01, "{want} {got}");
                }
            }
        }
    }

    #[test]
    fn tab_visits_every_button_both_ways() {
        for mut m in models() {
            let n = buttons(&m, 900.0, 680.0).len();
            for back in [false, true] {
                m.focus = None;
                let mut seen = Vec::new();
                for _ in 0..n {
                    m.focus = next_focus(&m, 900.0, 680.0, back);
                    assert!(!seen.contains(&m.focus));
                    seen.push(m.focus);
                }
            }
        }
    }
}
