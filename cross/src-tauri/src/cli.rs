//! Debug flags CI needs (ARCHITECTURE 1.3). They only force UI state and fake data, so every
//! build accepts them. Unknown arguments are ignored: the OS and the single-instance relay
//! add some of their own.

use std::path::PathBuf;

use serde::Serialize;

/// The state `--hold` pins the island in.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "kebab-case")]
pub enum Hold {
    Collapsed,
    Expanded,
    PeekMusic,
    PeekAi,
}

impl Hold {
    fn parse(value: &str) -> Option<Hold> {
        match value {
            "collapsed" => Some(Hold::Collapsed),
            "expanded" => Some(Hold::Expanded),
            "music" | "peek-music" => Some(Hold::PeekMusic),
            "ai" | "peek-ai" => Some(Hold::PeekAi),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Cli {
    pub hold: Option<Hold>,
    pub fake_data: bool,
    pub ready_file: Option<PathBuf>,
}

impl Cli {
    /// Arguments after the program name. The error text never echoes a value beyond `--hold`'s.
    pub fn parse<I, S>(args: I) -> Result<Cli, String>
    where
        I: IntoIterator<Item = S>,
        S: Into<String>,
    {
        let mut cli = Cli::default();
        let mut args = args.into_iter().map(Into::into);
        while let Some(arg) = args.next() {
            let (flag, inline) = match arg.split_once('=') {
                Some((f, v)) => (f.to_owned(), Some(v.to_owned())),
                None => (arg, None),
            };
            match flag.as_str() {
                "--fake-data" => cli.fake_data = true,
                "--hold" => {
                    let v = inline.or_else(|| args.next()).ok_or("--hold needs a value")?;
                    cli.hold = Some(Hold::parse(&v).ok_or_else(|| {
                        format!("--hold: unknown state `{v}` (collapsed, expanded, music, ai)")
                    })?);
                }
                "--ready-file" => {
                    let v = inline.or_else(|| args.next()).ok_or("--ready-file needs a path")?;
                    if v.is_empty() {
                        return Err("--ready-file needs a path".to_owned());
                    }
                    cli.ready_file = Some(PathBuf::from(v));
                }
                _ => {}
            }
        }
        Ok(cli)
    }

    /// From the process arguments; a bad flag is a usage error, exit code 2.
    pub fn from_env() -> Cli {
        Cli::parse(std::env::args().skip(1)).unwrap_or_else(|e| {
            eprintln!("gh-notch: {e}");
            std::process::exit(2);
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(args: &[&str]) -> Result<Cli, String> {
        Cli::parse(args.iter().copied())
    }

    #[test]
    fn no_flags_is_the_normal_app() {
        assert_eq!(parse(&[]).unwrap(), Cli::default());
    }

    #[test]
    fn every_hold_state_parses_with_both_spellings() {
        for (arg, want) in [
            ("collapsed", Hold::Collapsed),
            ("expanded", Hold::Expanded),
            ("music", Hold::PeekMusic),
            ("peek-music", Hold::PeekMusic),
            ("ai", Hold::PeekAi),
            ("peek-ai", Hold::PeekAi),
        ] {
            assert_eq!(parse(&["--hold", arg]).unwrap().hold, Some(want), "{arg}");
            assert_eq!(parse(&[&format!("--hold={arg}")]).unwrap().hold, Some(want), "{arg}");
        }
    }

    #[test]
    fn full_ci_command_line() {
        let cli = parse(&["--hold", "expanded", "--fake-data", "--ready-file", "/tmp/ghn-ready"]).unwrap();
        assert_eq!(cli.hold, Some(Hold::Expanded));
        assert!(cli.fake_data);
        assert_eq!(cli.ready_file, Some(PathBuf::from("/tmp/ghn-ready")));
    }

    #[test]
    fn bad_values_are_errors_and_unknown_flags_are_ignored() {
        assert!(parse(&["--hold", "sideways"]).is_err());
        assert!(parse(&["--hold"]).is_err());
        assert!(parse(&["--ready-file"]).is_err());
        assert!(parse(&["--ready-file="]).is_err());
        assert_eq!(parse(&["-psn_0_1", "--other"]).unwrap(), Cli::default());
    }

    #[test]
    fn hold_serialises_to_the_frontend_names() {
        assert_eq!(serde_json::to_string(&Hold::PeekMusic).unwrap(), "\"peek-music\"");
        assert_eq!(serde_json::to_string(&Hold::PeekAi).unwrap(), "\"peek-ai\"");
    }
}
