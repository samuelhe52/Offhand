//! The colors of the wave, in one place, so that the preview in the settings
//! and the native pill cannot disagree.

use serde::{Deserialize, Serialize};

const FLOOR: f64 = 0.62;

#[derive(Clone, Deserialize, Serialize)]
pub struct Custom {
    pub mode: String,
    pub from: String,
    pub to: String,
}

impl Default for Custom {
    fn default() -> Self {
        Custom {
            mode: "gradient".into(),
            from: "#a78bfa".into(),
            to: "#f472b6".into(),
        }
    }
}

#[derive(Clone, Default, Serialize)]
pub struct Palette {
    pub bars: Vec<String>,
    pub timer: String,
    pub progress: String,
}

#[derive(Clone, Copy)]
struct Tone {
    light: f64,
    chroma: f64,
    hue: f64,
}

fn parse(hex: &str, fallback: &str) -> [f64; 3] {
    let value = hex.trim().trim_start_matches('#');
    let value = if value.len() == 6 && value.chars().all(|c| c.is_ascii_hexdigit()) {
        value
    } else {
        fallback.trim_start_matches('#')
    };
    [0, 2, 4].map(|i| u8::from_str_radix(&value[i..i + 2], 16).unwrap_or(0) as f64 / 255.)
}

// Standard sRGB ↔ OKLab matrices. Raising only lightness keeps the chosen hue.
fn tone(rgb: [f64; 3]) -> Tone {
    let [r, g, b] = rgb.map(|x| {
        if x <= 0.04045 {
            x / 12.92
        } else {
            ((x + 0.055) / 1.055).powf(2.4)
        }
    });
    let l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b).cbrt();
    let m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b).cbrt();
    let s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b).cbrt();
    let a = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s;
    let y = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s;
    Tone {
        light: 0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
        chroma: a.hypot(y),
        hue: y.atan2(a),
    }
}

fn hex(rgb: [f64; 3]) -> String {
    let [r, g, b] = rgb.map(|x| (x.clamp(0., 1.) * 255.).round() as u8);
    format!("#{r:02x}{g:02x}{b:02x}")
}

fn paint(tone: Tone, minimum: f64) -> String {
    let light = tone.light.max(minimum);
    let (y, x) = tone.hue.sin_cos();
    // If a brighter color no longer fits in sRGB, find the highest usable chroma.
    let (mut low, mut high, mut c) = (0., tone.chroma, tone.chroma);
    let mut result = String::from("#ffffff");
    for i in 0..13 {
        let (a, b) = (x * c, y * c);
        let l = (light + 0.3963377774 * a + 0.2158037573 * b).powi(3);
        let m = (light - 0.1055613458 * a - 0.0638541728 * b).powi(3);
        let s = (light - 0.0894841775 * a - 1.291485548 * b).powi(3);
        let rgb = [
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s,
        ];
        if rgb.iter().all(|v| (-0.0005..=1.0005).contains(v)) {
            result = hex(rgb.map(|v| {
                if v < 0.0031308 {
                    12.92 * v
                } else {
                    1.055 * v.powf(1. / 2.4) - 0.055
                }
            }));
            if i == 0 {
                break;
            }
            low = c;
        } else {
            high = c;
        }
        c = (low + high) / 2.;
    }
    result
}

fn hsl(h: f64, s: f64, l: f64) -> String {
    let f = |n: f64| {
        let k = (n + h / 30.) % 12.;
        l - s * l.min(1. - l) * (k - 3.).min(9. - k).clamp(-1., 1.)
    };
    hex([f(0.), f(8.), f(4.)])
}

pub fn palette(theme: &str, count: usize, custom: &Custom) -> Palette {
    let at = |i: usize| i as f64 / (count.max(2) - 1) as f64;
    match theme {
        "black-white" => Palette {
            bars: vec!["#f1f5f9".into(); count],
            timer: "#e5e7eb".into(),
            progress: "#e2e8f0".into(),
        },
        "custom" => {
            let start = tone(parse(&custom.from, "#a78bfa"));
            let end = tone(parse(&custom.to, "#f472b6"));
            // Gray has no meaningful hue. Borrow its neighbor's and take the short arc.
            let first = if start.chroma < 0.02 {
                end.hue
            } else {
                start.hue
            };
            let delta = if end.chroma < 0.02 {
                0.
            } else {
                end.hue - first
            };
            let arc = delta.sin().atan2(delta.cos());
            let scale = |t: f64| {
                if custom.mode == "solid" {
                    return start;
                }
                Tone {
                    light: start.light + t * (end.light - start.light),
                    chroma: start.chroma + t * (end.chroma - start.chroma),
                    hue: first + arc * t,
                }
            };
            let middle = tone(parse(&paint(scale(0.5), FLOOR), "#ffffff"));
            Palette {
                bars: (0..count).map(|i| paint(scale(at(i)), FLOOR)).collect(),
                timer: paint(
                    Tone {
                        chroma: middle.chroma * 0.45,
                        ..middle
                    },
                    0.9,
                ),
                progress: paint(middle, 0.72),
            }
        }
        _ => {
            let rainbow = theme != "black-blue";
            let bars = (0..count).map(|i| {
                let (t, d) = (at(i), (at(i) - 0.5).abs());
                if rainbow {
                    hsl(
                        140. - (110. * t).round(),
                        0.95,
                        (64. - (12. * d).round()) / 100.,
                    )
                } else {
                    hsl(
                        190. + (30. * t).round(),
                        0.90,
                        (62. - (14. * d).round()) / 100.,
                    )
                }
            });
            Palette {
                bars: bars.collect(),
                timer: if rainbow { "#fef08a" } else { "#bae6fd" }.into(),
                progress: if rainbow { "#facc15" } else { "#38bdf8" }.into(),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // Expected values come from the TypeScript that drew these waves before.
    #[test]
    fn keeps_the_colors_it_always_had() {
        let expected: Vec<Vec<String>> =
            serde_json::from_str(include_str!("../assets/palette.json")).unwrap();
        let custom = |mode: &str, from: &str, to: &str| Custom {
            mode: mode.into(),
            from: from.into(),
            to: to.into(),
        };
        let cases = [
            ("black-white", Custom::default()),
            ("custom", custom("gradient", "#a78bfa", "#f472b6")),
            ("custom", custom("gradient", "#22d3ee", "#a3e635")),
            ("custom", custom("solid", "#1e1b4b", "#f472b6")),
            ("custom", custom("gradient", "#808080", "#0000ff")),
        ];
        for ((theme, custom), expected) in cases.iter().zip(expected) {
            let p = palette(theme, 12, custom);
            let mut actual = p.bars;
            actual.extend([p.timer, p.progress]);
            assert_eq!(actual, expected, "{theme} {} {}", custom.from, custom.to);
        }
    }
}
