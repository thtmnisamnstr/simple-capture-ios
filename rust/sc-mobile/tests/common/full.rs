//! Values with every field set away from its default, written as exhaustive struct literals so an
//! engine bump that adds a field stops compiling here (docs/PLAN.md G.4).

use std::path::PathBuf;

use sc_core::captions::Word;
use sc_core::cutout::{Behind, Cutout};
use sc_core::effects::{Crop, Effects};
use sc_core::films::Film;
use sc_core::look::{Adjust, Look};
use sc_core::motion::MotionKey;
use sc_core::pictures::Picture;
use sc_core::project::{
    Anim, Annotation, AnnotationKind, Background, CameraBorder, CameraKey, CameraShadow,
    CameraShape, Canvas, Cover, Easing, Emphasis, EmphasisKind, Extra, Fit, FrameStyle,
    GradientStop, Marker, RectNorm, RedactStyle, Redaction, Rgba, SegmentFraming, Speed,
    SpokenKind, SpokenWord, TextAlign, TextAnim, TextBackground, TextBackgroundKind, TextFill,
    TextGlow, TextItem, TextLinearFill, TextOutline, TextShadow, TextStyle, TextTransform,
    Transition, Zoom,
};
use sc_core::ramp::{Ramp, RampPoint};
use sc_core::sounds::Sound;
use sc_core::speech::{SPEECH_VERSION, SayAs, Speech, SpeechLine};
use sc_export::settings::{
    AudioCodec, Encoder, ExportSettings, Format, GifMode, GifSettings, Loop, Quality, SizeChoice,
    VideoCodec,
};
use sc_geometry::{Aspect, PointF, Ratio, SizePx};
use serde_json::json;

fn none() -> Extra {
    Extra::new()
}

fn rgba(r: f64, g: f64, b: f64, a: f64) -> Rgba {
    Rgba([r, g, b, a])
}

fn p(x: f64, y: f64) -> PointF {
    PointF { x, y }
}

/// The `caption` key a generated caption carries (docs/PLAN.md G.7).
fn caption() -> Extra {
    let mut e = Extra::new();
    e.insert(
        "caption".into(),
        json!({"v": 1, "track": "mic", "locale": "en-US",
               "words": [[0, 400_000_000, "Hello"], [450_000_000, 900_000_000, "there"]]}),
    );
    e
}

pub fn text_item(fill: TextFill) -> TextItem {
    TextItem {
        id: "text-1".into(),
        start_tl_ns: 250_000_000,
        end_tl_ns: 1_750_000_000,
        layer: 2,
        content: "Hello there".into(),
        style: TextStyle {
            font_family: "Montserrat".into(),
            size_1080: 96.5,
            weight: 700,
            italic: true,
            uppercase: true,
            align: TextAlign::Right,
            line_height: 1.4,
            letter_spacing: 0.05,
            opacity: 0.9,
            fill,
            outline: Some(TextOutline {
                width_1080: 4.0,
                color: rgba(0.0, 0.0, 0.0, 0.8),
                extra: none(),
            }),
            shadow: Some(TextShadow {
                blur_1080: 12.0,
                offset_1080: p(3.0, 5.0),
                color: rgba(0.1, 0.1, 0.1, 0.5),
                extra: none(),
            }),
            glow: Some(TextGlow {
                radius_1080: 18.0,
                color: rgba(1.0, 0.9, 0.2, 0.7),
                extra: none(),
            }),
            background: Some(TextBackground {
                kind: TextBackgroundKind::PerLine,
                color: rgba(0.2, 0.3, 0.4, 0.6),
                radius_1080: 10.0,
                padding_1080: p(14.0, 8.0),
                extra: none(),
            }),
            spoken: Some(SpokenWord {
                kind: SpokenKind::Box,
                color: rgba(0.4, 0.3, 0.9, 1.0),
                ink: Some(rgba(1.0, 1.0, 1.0, 1.0)),
                extra: none(),
            }),
            extra: none(),
        },
        transform: TextTransform {
            center_norm: p(0.3, 0.8),
            scale: 1.25,
            rotation_deg: -7.5,
            extra: none(),
        },
        anim: TextAnim {
            in_: Some(Anim {
                kind: "words".into(),
                duration_s: 0.6,
                easing: "ease_out".into(),
                extra: none(),
            }),
            out: Some(Anim {
                kind: "fade".into(),
                duration_s: 0.4,
                easing: "linear".into(),
                extra: none(),
            }),
            emphasis: Some(Emphasis {
                kind: EmphasisKind::Wiggle,
                period_s: 1.5,
                extra: none(),
            }),
            extra: none(),
        },
        motion: motion(),
        extra: caption(),
    }
}

pub fn motion() -> Vec<MotionKey> {
    vec![
        MotionKey {
            at_ns: 0,
            center_norm: p(0.2, 0.3),
            scale: 0.5,
            rotation_deg: 15.0,
            opacity: 0.25,
            easing: Easing::Linear,
            extra: none(),
        },
        MotionKey {
            at_ns: 900_000_000,
            center_norm: p(0.7, 0.6),
            scale: 1.5,
            rotation_deg: -30.0,
            opacity: 0.75,
            easing: Easing::Step,
            extra: none(),
        },
    ]
}

pub fn crop() -> Crop {
    Crop {
        rect_norm: RectNorm {
            x: 0.1,
            y: 0.05,
            w: 0.6,
            h: 0.8,
        },
        quarter_turns: 1,
        flip: true,
        angle_deg: -3.5,
        extra: none(),
    }
}

pub fn look() -> Look {
    Look {
        filter: Some("golden".into()),
        strength: 0.6,
        adjust: Adjust {
            brightness: 0.1,
            contrast: -0.2,
            saturation: 0.3,
            warmth: -0.4,
            tint: 0.5,
            highlights: -0.6,
            shadows: 0.7,
            fade: 0.2,
            vignette: 0.9,
        },
        extra: none(),
    }
}

pub fn cutout(behind: Behind) -> Cutout {
    Cutout {
        by: Cutout::COLOR.into(),
        color: rgba(0.1, 0.8, 0.3, 1.0),
        reach: 0.35,
        soft: 0.2,
        behind,
        extra: none(),
    }
}

pub fn behinds() -> Vec<(&'static str, Behind)> {
    vec![
        ("nothing", Behind::Nothing),
        ("blur", Behind::Blur { amount: 0.6 }),
        (
            "color",
            Behind::Color {
                color: rgba(0.1, 0.2, 0.3, 1.0),
            },
        ),
        (
            "picture",
            Behind::Picture {
                file: picture_file(),
            },
        ),
    ]
}

pub fn ramp() -> Ramp {
    let point = |at, speed| RampPoint { at, speed };
    Ramp {
        points: vec![point(0.0, 1.0), point(0.4, 4.0), point(1.0, 0.5)],
        extra: none(),
    }
}

pub fn effects() -> Effects {
    Effects {
        reversed: true,
        ramp: Some(ramp()),
        crop: Some(crop()),
        look: Some(look()),
        cutout: Some(cutout(Behind::Blur { amount: 0.6 })),
    }
}

pub fn cover() -> Cover {
    Cover {
        at_tl_ns: Some(700_000_000),
        file: None,
        extra: none(),
    }
}

pub fn linear_fill() -> TextFill {
    TextFill::Linear(TextLinearFill {
        stops: [rgba(1.0, 0.2, 0.3, 1.0), rgba(0.1, 0.4, 1.0, 0.9)],
        angle_deg: 45.0,
        extra: none(),
    })
}

pub fn solid_fill() -> TextFill {
    TextFill::Solid(rgba(0.95, 0.85, 0.1, 1.0))
}

pub fn zoom() -> Zoom {
    Zoom {
        id: "zoom-1".into(),
        start_rec_ns: 200_000_000,
        end_rec_ns: 1_400_000_000,
        scale: 1.8,
        focus_norm: PointF { x: 0.25, y: 0.75 },
        auto: false,
        extra: none(),
    }
}

pub fn annotation() -> Annotation {
    Annotation {
        id: "draw-1".into(),
        start_rec_ns: 300_000_000,
        end_rec_ns: 1_300_000_000,
        kind: AnnotationKind::Arrow,
        from_norm: PointF { x: 0.2, y: 0.3 },
        to_norm: PointF { x: 0.6, y: 0.5 },
        color: rgba(1.0, 0.25, 0.2, 1.0),
        width_1080: 8.0,
        extra: none(),
    }
}

pub fn marker() -> Marker {
    Marker {
        id: "marker-1".into(),
        t_rec_ns: 700_000_000,
        label: Some("Setup".into()),
        source_device_id: Some("phone-1".into()),
        extra: none(),
    }
}

pub fn redaction() -> Redaction {
    Redaction {
        id: "blur-1".into(),
        start_rec_ns: 300_000_000,
        end_rec_ns: 1_300_000_000,
        rect_norm: RectNorm {
            x: 0.1,
            y: 0.2,
            w: 0.3,
            h: 0.25,
        },
        style: RedactStyle::Black,
        extra: none(),
    }
}

fn stop(at: f64, color: Rgba) -> GradientStop {
    GradientStop {
        at,
        color,
        extra: none(),
    }
}

pub fn backgrounds() -> Vec<(&'static str, Background)> {
    vec![
        (
            "solid",
            Background::Solid {
                color: rgba(0.2, 0.4, 0.6, 1.0),
            },
        ),
        (
            "linear",
            Background::Linear {
                stops: vec![
                    stop(0.0, rgba(1.0, 0.2, 0.1, 1.0)),
                    stop(1.0, rgba(0.1, 0.2, 1.0, 1.0)),
                ],
                angle_deg: 135.0,
            },
        ),
        (
            "radial",
            Background::Radial {
                stops: vec![
                    stop(0.0, rgba(1.0, 1.0, 0.8, 1.0)),
                    stop(1.0, rgba(0.1, 0.0, 0.3, 1.0)),
                ],
                center_norm: p(0.4, 0.6),
                radius_norm: 0.7,
            },
        ),
        (
            "image",
            Background::Image {
                asset: "assets/background-0123456789ab.png".into(),
                sha256: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef".into(),
                fit: Fit::Contain,
                focus_norm: p(0.25, 0.75),
            },
        ),
    ]
}

pub fn canvas(background: Background) -> Canvas {
    Canvas {
        aspect: Aspect::R9x16,
        ratio: Ratio { num: 9, den: 16 },
        fit: Fit::Cover,
        background,
        frame: Some(FrameStyle {
            padding_1080: 80.0,
            radius_1080: 24.0,
            shadow: 0.5,
            extra: none(),
        }),
        screen_above: Some(0.4),
        extra: none(),
    }
}

pub fn camera_key() -> CameraKey {
    CameraKey {
        t_rec_ns: 1_500_000_000,
        visible: false,
        shape: CameraShape::Rect4x3,
        corner_radius: 0.2,
        center_norm: p(0.2, 0.3),
        size_norm: 0.33,
        zoom: 1.5,
        pan_norm: p(0.1, -0.1),
        mirror: true,
        border: Some(CameraBorder {
            width_px_1080: 6.0,
            color: rgba(1.0, 1.0, 1.0, 0.9),
            extra: none(),
        }),
        shadow: Some(CameraShadow {
            strength: 0.6,
            extra: none(),
        }),
        easing: Easing::EaseInOut,
        extra: none(),
    }
}

pub fn segment_framing() -> SegmentFraming {
    SegmentFraming {
        fit: Fit::Cover,
        focus_norm: p(0.25, 0.75),
        extra: none(),
    }
}

fn picture_file() -> String {
    "assets/picture-0123456789ab.png".into()
}

/// A picture that plays a video, which no project has the files of.
pub fn film() -> Picture {
    Picture {
        id: "film-1".into(),
        film: Some(Film {
            track_id: "film-1".into(),
            sound_id: Some("music-2".into()),
            src_in_ns: 400_000_000,
            speed: speed(),
            extra: none(),
        }),
        look: Some(look()),
        cutout: Some(cutout(Behind::Nothing)),
        ..picture()
    }
}

pub fn picture() -> Picture {
    Picture {
        id: "picture-1".into(),
        file: picture_file(),
        px: SizePx { w: 800, h: 400 },
        start_tl_ns: 100_000_000,
        end_tl_ns: 1_900_000_000,
        layer: 3,
        center_norm: p(0.8, 0.2),
        size_norm: 0.4,
        rotation_deg: -12.5,
        opacity: 0.7,
        corner_radius: 0.25,
        fade_ns: 200_000_000,
        film: None,
        crop: Some(Crop {
            angle_deg: 0.0,
            ..crop()
        }),
        look: None,
        cutout: None,
        motion: motion(),
        extra: none(),
    }
}

/// `picture()` can only go into a project that has its file.
pub fn put_picture_file(project_dir: &std::path::Path) {
    let path = project_dir.join(picture().file);
    std::fs::create_dir_all(path.parent().expect("a folder")).expect("assets");
    let img = sc_core::image::RgbaImage {
        size: SizePx { w: 8, h: 4 },
        stride: 32,
        data: [200u8, 40, 90, 255].repeat(32),
    };
    std::fs::write(path, sc_text::encode_png(&img).expect("png")).expect("picture");
}

pub fn speech() -> Speech {
    let word = |start_ns, end_ns, text: &str| Word {
        start_ns,
        end_ns,
        text: text.into(),
    };
    Speech {
        v: SPEECH_VERSION,
        text: "Hello there.\n\nSay SQL.".into(),
        voice: "bf_emma".into(),
        speed: 1.25,
        say_as: vec![SayAs {
            word: "SQL".into(),
            say: "sequel".into(),
        }],
        lines: vec![
            SpeechLine {
                start_ns: 0,
                end_ns: 900_000_000,
                ends_paragraph: true,
                words: vec![
                    word(50_000_000, 400_000_000, "Hello"),
                    word(420_000_000, 850_000_000, "there."),
                ],
                extra: none(),
            },
            SpeechLine {
                start_ns: 1_000_000_000,
                end_ns: 2_000_000_000,
                ends_paragraph: false,
                words: vec![
                    word(1_100_000_000, 1_400_000_000, "Say"),
                    word(1_500_000_000, 1_900_000_000, "SQL."),
                ],
                extra: none(),
            },
        ],
        extra: none(),
    }
}

pub fn sound() -> Sound {
    Sound {
        id: "sound-1".into(),
        track_id: "music-1".into(),
        start_tl_ns: 500_000_000,
        src_in_ns: 1_000_000_000,
        src_out_ns: 2_500_000_000,
        fade_in_ns: 100_000_000,
        fade_out_ns: 300_000_000,
        duck_db: 12.0,
        speed: speed(),
        extra: none(),
    }
}

pub fn transition() -> Transition {
    Transition {
        kind: Transition::SLIDE.into(),
        len_ns: 400_000_000,
        extra: none(),
    }
}

pub fn speed() -> Speed {
    Speed { num: 3, den: 2 }
}

pub fn export_settings() -> Vec<(&'static str, ExportSettings)> {
    vec![
        (
            "custom",
            ExportSettings {
                format: Format::Mov,
                video: VideoCodec::Hevc,
                audio: AudioCodec::None,
                encoder: Encoder::Fast,
                quality: Quality::Custom {
                    crf: Some(23),
                    kbps: Some(8_000),
                },
                fps: 60,
                size: SizeChoice::Long(1080),
                upscale: true,
                gif: GifSettings {
                    mode: GifMode::Palette,
                    quality: 70,
                    motion_quality: 60,
                    lossy: 50,
                    colors: 128,
                    dither: false,
                    repeat: Loop::Times(3),
                },
                out_dir: Some(PathBuf::from("/private/var/mobile/tmp/exports")),
                name: "{title} {date} {size}".into(),
                audio_kbps: Some(192),
                separate: true,
                cover_file: true,
                max_kbps: Some(18_000),
                frame: Some(Aspect::R9x16),
                made_for: Some("reels".into()),
                extra: Default::default(),
            },
        ),
        (
            "target-size",
            ExportSettings {
                format: Format::Mp4,
                video: VideoCodec::H264,
                audio: AudioCodec::Aac,
                encoder: Encoder::Best,
                quality: Quality::TargetSize { mb: 25.5 },
                fps: 24,
                size: SizeChoice::Width(1280),
                upscale: false,
                gif: GifSettings {
                    mode: GifMode::Gifski,
                    quality: 90,
                    motion_quality: 85,
                    lossy: 100,
                    colors: 64,
                    dither: true,
                    repeat: Loop::Once,
                },
                out_dir: None,
                name: "{title}".into(),
                audio_kbps: None,
                separate: false,
                cover_file: false,
                max_kbps: None,
                frame: None,
                made_for: None,
                extra: Default::default(),
            },
        ),
        (
            "gif",
            ExportSettings {
                format: Format::Gif,
                video: VideoCodec::Gif,
                audio: AudioCodec::None,
                encoder: Encoder::Best,
                quality: Quality::High,
                fps: 15,
                size: SizeChoice::Class(720),
                upscale: false,
                gif: GifSettings {
                    mode: GifMode::Palette,
                    quality: 80,
                    motion_quality: 80,
                    lossy: 100,
                    colors: 256,
                    dither: true,
                    repeat: Loop::Forever,
                },
                out_dir: None,
                name: "{title} {fps}".into(),
                audio_kbps: None,
                separate: false,
                cover_file: false,
                max_kbps: None,
                frame: None,
                made_for: None,
                extra: Default::default(),
            },
        ),
    ]
}
