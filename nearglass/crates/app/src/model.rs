//! What the window shows, and where its buttons are. No Windows calls, so it can be tested
//! anywhere.

use nearglass_airplay::profile::PROFILES;

#[derive(Debug, Clone, PartialEq)]
pub enum Screen {
    /// The receiver could not start, or is still starting.
    Offline,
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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Action {
    Profile(usize),
    Allow,
    Decline,
    Disconnect,
    CopyReport,
    ToggleStats,
    ToggleFullscreen,
}

pub struct Model {
    pub screen: Screen,
    pub computer: String,
    pub note: Option<(Tone, String)>,
    /// Why iPhones may not find this computer, as far as Windows can tell.
    pub obstacle: Option<String>,
    /// Another device looked for AirPlay receivers a moment ago.
    pub search_heard: bool,
    pub profile: usize,
    pub stats: bool,
    pub fullscreen: bool,
    pub hover: Option<Action>,
    pub focus: Option<Action>,
}

impl Model {
    pub fn new(computer: String) -> Self {
        Self {
            screen: Screen::Offline,
            computer,
            note: None,
            obstacle: None,
            search_heard: false,
            profile: 0,
            stats: false,
            fullscreen: false,
            hover: None,
            focus: None,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Rect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

impl Rect {
    pub fn contains(&self, x: f32, y: f32) -> bool {
        x >= self.x && x < self.x + self.w && y >= self.y && y < self.y + self.h
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Style {
    Primary,
    Plain,
    Choice { selected: bool },
}

pub struct Button {
    pub action: Action,
    pub rect: Rect,
    pub label: String,
    pub style: Style,
}

pub const TOOLBAR: f32 = 44.0;
pub const FOOTER: f32 = 40.0;
pub const COLUMN: f32 = 400.0;
pub const MIN_SIZE: (i32, i32) = (460, 600);
/// Height of the block on the ready screen, from the title to the last mode.
const READY_BLOCK: f32 = 472.0;
const MODES_TOP: f32 = 296.0;
const ROW: f32 = 36.0;

/// Left edge and top of the text column.
pub fn column(w: f32, h: f32) -> (f32, f32) {
    (((w - COLUMN) / 2.0).max(24.0).floor(), ((h - FOOTER - READY_BLOCK) / 2.0).max(24.0).floor())
}

/// Top of the short centred screens: code, question, connecting.
pub fn message_top(h: f32) -> f32 {
    ((h - FOOTER - 220.0) / 2.0).max(24.0).floor()
}

/// The part of the window the picture may use.
pub fn video_area(model: &Model, w: f32, h: f32) -> Rect {
    let top = if model.fullscreen { 0.0 } else { TOOLBAR };
    Rect { x: 0.0, y: top, w, h: (h - top).max(1.0) }
}

/// Largest rectangle with the picture's shape inside `area`, centred. Never stretches or crops.
pub fn fit(area: Rect, (w, h): (u32, u32)) -> Rect {
    let (w, h) = (w.max(1) as f32, h.max(1) as f32);
    let scale = (area.w / w).min(area.h / h);
    let (w, h) = ((w * scale).round(), (h * scale).round());
    Rect { x: area.x + ((area.w - w) / 2.0).floor(), y: area.y + ((area.h - h) / 2.0).floor(), w, h }
}

pub fn buttons(model: &Model, w: f32, h: f32) -> Vec<Button> {
    let button = |action, x, y, bw, bh, label: &str, style| Button {
        action,
        rect: Rect { x, y, w: bw, h: bh },
        label: label.into(),
        style,
    };
    let (left, top) = column(w, h);
    let copy = button(Action::CopyReport, w - 124.0, h - FOOTER + 6.0, 112.0, 28.0, "Copy report", Style::Plain);
    match &model.screen {
        Screen::Offline => vec![copy],
        Screen::Ready => PROFILES
            .iter()
            .enumerate()
            .map(|(i, p)| {
                let y = top + MODES_TOP + 24.0 + i as f32 * (ROW + 2.0);
                let label = format!("{}   {}", p.name, p.summary);
                button(
                    Action::Profile(i),
                    left,
                    y,
                    COLUMN.min(w - 48.0),
                    ROW,
                    &label,
                    Style::Choice { selected: i == model.profile },
                )
            })
            .chain([copy])
            .collect(),
        Screen::Ask(_) => {
            let y = message_top(h) + 136.0;
            vec![
                button(Action::Allow, left, y, 120.0, 36.0, "Allow", Style::Primary),
                button(Action::Decline, left + 132.0, y, 120.0, 36.0, "Decline", Style::Plain),
                copy,
            ]
        }
        Screen::Code(_) => vec![copy],
        Screen::Connecting(_) => {
            vec![button(Action::Disconnect, left, message_top(h) + 136.0, 120.0, 36.0, "Cancel", Style::Plain), copy]
        }
        Screen::Mirroring(_) if model.fullscreen => vec![],
        Screen::Mirroring(_) => vec![
            button(Action::ToggleStats, w - 332.0, 7.0, 92.0, 30.0, "Statistics", Style::Plain),
            button(Action::ToggleFullscreen, w - 232.0, 7.0, 100.0, 30.0, "Full screen", Style::Plain),
            button(Action::Disconnect, w - 124.0, 7.0, 112.0, 30.0, "Disconnect", Style::Plain),
        ],
    }
}

/// The next control for the Tab key.
pub fn next_focus(model: &Model, w: f32, h: f32, back: bool) -> Option<Action> {
    let all: Vec<Action> = buttons(model, w, h).iter().map(|b| b.action).collect();
    let n = all.len().checked_sub(1)?;
    let at = model.focus.and_then(|f| all.iter().position(|a| *a == f));
    Some(
        all[match (at, back) {
            (None, false) => 0,
            (None, true) => n,
            (Some(i), false) => {
                if i == n {
                    0
                } else {
                    i + 1
                }
            }
            (Some(i), true) => {
                if i == 0 {
                    n
                } else {
                    i - 1
                }
            }
        }],
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn screens() -> Vec<Screen> {
        let n = || "Phone".to_string();
        vec![
            Screen::Offline,
            Screen::Ready,
            Screen::Code("1234".into()),
            Screen::Ask(n()),
            Screen::Connecting(n()),
            Screen::Mirroring(n()),
        ]
    }

    #[test]
    fn buttons_stay_inside_and_never_overlap() {
        // Client area of the smallest window, less a title bar, up to a 4K screen.
        for (w, h) in [(444.0, 560.0), (900.0, 640.0), (640.0, 1000.0), (3840.0, 2160.0)] {
            for screen in screens() {
                let model = Model { screen, ..Model::new("PC".into()) };
                let all = buttons(&model, w, h);
                for (i, a) in all.iter().enumerate() {
                    let r = a.rect;
                    assert!(r.x >= 0.0 && r.y >= 0.0 && r.x + r.w <= w && r.y + r.h <= h, "{:?} at {w}x{h}", a.action);
                    for b in &all[i + 1..] {
                        let s = b.rect;
                        let apart = r.x + r.w <= s.x || s.x + s.w <= r.x || r.y + r.h <= s.y || s.y + s.h <= r.y;
                        assert!(apart, "{:?} overlaps {:?} at {w}x{h}", a.action, b.action);
                    }
                }
            }
        }
    }

    #[test]
    fn picture_keeps_its_shape() {
        for size in [(886, 1920), (1920, 886), (1, 1)] {
            for (w, h) in [(300.0, 900.0), (1900.0, 400.0)] {
                let area = Rect { x: 0.0, y: 44.0, w, h };
                let r = fit(area, size);
                assert!(r.w <= w && r.h <= h && r.x >= 0.0 && r.y >= 44.0);
                let (want, got) = (size.0 as f32 / size.1 as f32, r.w / r.h);
                assert!((want / got - 1.0).abs() < 0.01, "{want} {got}");
            }
        }
    }

    #[test]
    fn tab_visits_every_button_both_ways() {
        let mut m = Model { screen: Screen::Ready, ..Model::new("PC".into()) };
        let n = buttons(&m, 900.0, 640.0).len();
        for back in [false, true] {
            m.focus = None;
            let mut seen = Vec::new();
            for _ in 0..n {
                m.focus = next_focus(&m, 900.0, 640.0, back);
                assert!(!seen.contains(&m.focus));
                seen.push(m.focus);
            }
        }
    }
}
