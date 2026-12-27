//! Choices that are kept between runs, stored as `name=value` lines.

use std::path::Path;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Appearance {
    System,
    Light,
    Dark,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Settings {
    /// The welcome screen has been answered.
    pub welcomed: bool,
    /// Start receiving as soon as the app opens.
    pub receive_on_open: bool,
    /// Closing the window keeps the app running in the notification area.
    pub tray: bool,
    pub profile: usize,
    pub graphics_card: bool,
    /// Enlarge the picture beyond its own size when the window has room.
    pub enlarge: bool,
    pub fullscreen_on_connect: bool,
    pub on_top: bool,
    pub stats: bool,
    pub appearance: Appearance,
    /// Left, top, right, bottom of the restored window.
    pub window: Option<[i32; 4]>,
    pub maximized: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            welcomed: false,
            receive_on_open: true,
            tray: false,
            profile: 0,
            graphics_card: true,
            enlarge: true,
            fullscreen_on_connect: false,
            on_top: false,
            stats: false,
            appearance: Appearance::System,
            window: None,
            maximized: false,
        }
    }
}

impl Settings {
    /// Anything missing or unreadable keeps its default, so a damaged file never stops the app.
    pub fn parse(text: &str) -> Self {
        let mut s = Self::default();
        for (name, value) in text.lines().filter_map(|l| l.split_once('=')) {
            let flag = match value {
                "true" => Some(true),
                "false" => Some(false),
                _ => None,
            };
            let set = |field: &mut bool| *field = flag.unwrap_or(*field);
            match name {
                "welcomed" => set(&mut s.welcomed),
                "receive_on_open" => set(&mut s.receive_on_open),
                "tray" => set(&mut s.tray),
                "graphics_card" => set(&mut s.graphics_card),
                "enlarge" => set(&mut s.enlarge),
                "fullscreen_on_connect" => set(&mut s.fullscreen_on_connect),
                "on_top" => set(&mut s.on_top),
                "stats" => set(&mut s.stats),
                "maximized" => set(&mut s.maximized),
                "profile" => {
                    s.profile =
                        value.parse().ok().filter(|p| *p < nearglass_airplay::profile::PROFILES.len()).unwrap_or(0)
                }
                "appearance" => {
                    s.appearance = match value {
                        "light" => Appearance::Light,
                        "dark" => Appearance::Dark,
                        _ => Appearance::System,
                    }
                }
                "window" => {
                    let sides: Vec<i32> = value.split(',').filter_map(|v| v.parse().ok()).collect();
                    s.window = sides.try_into().ok();
                }
                _ => {}
            }
        }
        s
    }

    fn text(&self) -> String {
        let appearance = match self.appearance {
            Appearance::System => "system",
            Appearance::Light => "light",
            Appearance::Dark => "dark",
        };
        let mut out = format!(
            "welcomed={}\nreceive_on_open={}\ntray={}\nprofile={}\ngraphics_card={}\nenlarge={}\n\
             fullscreen_on_connect={}\non_top={}\nstats={}\nappearance={appearance}\nmaximized={}\n",
            self.welcomed,
            self.receive_on_open,
            self.tray,
            self.profile,
            self.graphics_card,
            self.enlarge,
            self.fullscreen_on_connect,
            self.on_top,
            self.stats,
            self.maximized,
        );
        if let Some([l, t, r, b]) = self.window {
            out.push_str(&format!("window={l},{t},{r},{b}\n"));
        }
        out
    }

    pub fn load(path: &Path) -> Self {
        Self::parse(&std::fs::read_to_string(path).unwrap_or_default())
    }

    pub fn save(&self, path: &Path) -> std::io::Result<()> {
        let temp = path.with_extension("tmp");
        std::fs::write(&temp, self.text())?;
        std::fs::rename(temp, path)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn everything_survives_saving() {
        let s = Settings {
            welcomed: true,
            receive_on_open: false,
            tray: true,
            profile: 2,
            graphics_card: false,
            enlarge: false,
            fullscreen_on_connect: true,
            on_top: true,
            stats: true,
            appearance: Appearance::Light,
            window: Some([-1200, 20, 40, 900]),
            maximized: true,
        };
        assert_eq!(Settings::parse(&s.text()), s);
        assert_eq!(Settings::parse(&Settings::default().text()), Settings::default());
    }

    #[test]
    fn damage_falls_back_to_defaults() {
        for text in ["", "tray", "tray=maybe\nprofile=99\nwindow=1,2\nappearance=pink", "\0\u{fffd}=="] {
            assert_eq!(Settings::parse(text), Settings::default(), "{text:?}");
        }
    }
}
