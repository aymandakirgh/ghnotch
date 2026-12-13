//! Parsing and decisions for accessibility settings. Pure; `system.rs` does the reading.

/// `gsettings get` prints `true`, `false`, or `uint32 3`. Anything else is unknown.
pub fn parse_gsettings_bool(out: &str) -> Option<bool> {
    match out.trim() {
        "true" => Some(true),
        "false" => Some(false),
        _ => None,
    }
}

/// `gsettings get` prints strings as `'Adwaita'`.
pub fn parse_gsettings_string(out: &str) -> Option<String> {
    let t = out.trim();
    let inner = t.strip_prefix('\'')?.strip_suffix('\'')?;
    Some(inner.to_string())
}

/// Value of `key` in `[section]` of an INI file such as `kdeglobals`.
pub fn ini_value<'a>(text: &'a str, section: &str, key: &str) -> Option<&'a str> {
    let header = format!("[{section}]");
    let mut inside = false;
    for line in text.lines() {
        let line = line.trim();
        if line.starts_with('[') {
            inside = line == header;
        } else if inside {
            if let Some((k, v)) = line.split_once('=') {
                if k.trim() == key {
                    return Some(v.trim());
                }
            }
        }
    }
    None
}

pub fn parse_kde_animation_factor(kdeglobals: &str) -> Option<f64> {
    ini_value(kdeglobals, "KDE", "AnimationDurationFactor")?.parse().ok()
}

pub fn parse_kde_color_scheme(kdeglobals: &str) -> Option<String> {
    ini_value(kdeglobals, "General", "ColorScheme").map(str::to_string)
}

/// GNOME `enable-animations=false` or KDE `AnimationDurationFactor=0` (animations off).
pub fn reduce_motion(gnome_enable_animations: Option<bool>, kde_factor: Option<f64>) -> bool {
    gnome_enable_animations == Some(false) || kde_factor.is_some_and(|f| f <= 0.0)
}

/// GNOME `high-contrast`, a HighContrast GTK theme, or a KDE colour scheme named HighContrast.
pub fn high_contrast(gnome_flag: Option<bool>, gtk_theme: Option<&str>, kde_scheme: Option<&str>) -> bool {
    let named = |s: Option<&str>| s.is_some_and(|s| s.to_ascii_lowercase().contains("highcontrast"));
    gnome_flag == Some(true) || named(gtk_theme) || named(kde_scheme)
}

/// `$XDG_CONFIG_HOME/kdeglobals`, else `$HOME/.config/kdeglobals`.
pub fn kdeglobals_path(xdg_config_home: Option<&str>, home: Option<&str>) -> Option<String> {
    match (xdg_config_home.filter(|s| !s.is_empty()), home.filter(|s| !s.is_empty())) {
        (Some(c), _) => Some(format!("{}/kdeglobals", c.trim_end_matches('/'))),
        (None, Some(h)) => Some(format!("{}/.config/kdeglobals", h.trim_end_matches('/'))),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const KDE: &str = "[General]\nColorScheme=BreezeDark\n\n[KDE]\nAnimationDurationFactor=0\nwidgetStyle=Breeze\n";

    #[test]
    fn gsettings_values() {
        assert_eq!(parse_gsettings_bool("true\n"), Some(true));
        assert_eq!(parse_gsettings_bool(" false "), Some(false));
        assert_eq!(parse_gsettings_bool("uint32 1"), None);
        assert_eq!(parse_gsettings_bool(""), None);
        assert_eq!(parse_gsettings_string("'HighContrast'\n").as_deref(), Some("HighContrast"));
        assert_eq!(parse_gsettings_string("HighContrast"), None);
    }

    #[test]
    fn kdeglobals_values() {
        assert_eq!(parse_kde_animation_factor(KDE), Some(0.0));
        assert_eq!(parse_kde_animation_factor("[KDE]\nAnimationDurationFactor=0.5\n"), Some(0.5));
        assert_eq!(parse_kde_animation_factor("[General]\nAnimationDurationFactor=0\n"), None);
        assert_eq!(parse_kde_animation_factor("[KDE]\nAnimationDurationFactor=abc\n"), None);
        assert_eq!(parse_kde_color_scheme(KDE).as_deref(), Some("BreezeDark"));
    }

    #[test]
    fn reduce_motion_rules() {
        assert!(reduce_motion(Some(false), None));
        assert!(reduce_motion(None, Some(0.0)));
        assert!(!reduce_motion(Some(true), Some(1.0)));
        assert!(!reduce_motion(None, None));
        assert!(!reduce_motion(Some(true), Some(0.5)));
    }

    #[test]
    fn high_contrast_rules() {
        assert!(high_contrast(Some(true), None, None));
        assert!(high_contrast(None, Some("HighContrastInverse"), None));
        assert!(high_contrast(Some(false), Some("Adwaita"), Some("Breeze-HighContrast")));
        assert!(!high_contrast(Some(false), Some("Adwaita"), Some("BreezeDark")));
        assert!(!high_contrast(None, None, None));
    }

    #[test]
    fn kdeglobals_location() {
        assert_eq!(kdeglobals_path(Some("/c"), Some("/h")).as_deref(), Some("/c/kdeglobals"));
        assert_eq!(kdeglobals_path(Some(""), Some("/h/")).as_deref(), Some("/h/.config/kdeglobals"));
        assert_eq!(kdeglobals_path(None, None), None);
    }
}
