//! The store demo's camera: an illustrated person on a soft gradient, who blinks, sways a little
//! and talks when the synthetic voice does.

use std::f32::consts::PI;

use super::paint::{Pix, Rgb, hex};

#[derive(Debug, Clone, Copy)]
pub enum Hair {
    Short,
    Long,
    Curly,
}

#[derive(Debug, Clone, Copy)]
pub struct Avatar {
    pub bg: (Rgb, Rgb),
    pub skin: Rgb,
    pub hair: Rgb,
    pub style: Hair,
    pub shirt: Rgb,
}

pub const AVATARS: [Avatar; 4] = [
    Avatar {
        bg: (hex(0xd9f2e6), hex(0x9fd8bd)),
        skin: hex(0xe9b48f),
        hair: hex(0x3b2a22),
        style: Hair::Short,
        shirt: hex(0x176b4b),
    },
    Avatar {
        bg: (hex(0xe6e4fb), hex(0xb9b4f0)),
        skin: hex(0xa86f4c),
        hair: hex(0x1d1a1f),
        style: Hair::Curly,
        shirt: hex(0x4f46e5),
    },
    Avatar {
        bg: (hex(0xfdeedd), hex(0xf6c89c)),
        skin: hex(0xf3cfb3),
        hair: hex(0x9a4a25),
        style: Hair::Long,
        shirt: hex(0x0e7490),
    },
    Avatar {
        bg: (hex(0xdff1f7), hex(0xa7d6e8)),
        skin: hex(0x6f4630),
        hair: hex(0x15120f),
        style: Hair::Short,
        shirt: hex(0xd97706),
    },
];

impl Avatar {
    /// The gradient alone; every frame starts from a copy.
    pub fn backdrop(&self, size: usize) -> Pix {
        let mut p = Pix::new(size, size, self.bg.0);
        p.linear(self.bg.0, self.bg.1, 60.0);
        p.soft_circle(
            size as f32 * 0.22,
            size as f32 * 0.18,
            size as f32 * 0.2,
            size as f32 * 0.2,
            hex(0xffffff),
            0.35,
        );
        p
    }

    /// The person at `t` seconds; `talk` (0..1) opens the mouth.
    pub fn draw(&self, p: &mut Pix, t: f32, talk: f32) {
        let s = p.w as f32 / 540.0;
        let sway = (2.0 * PI * t / 4.7).sin() * 4.0 * s;
        let bob = (2.0 * PI * t / 3.1).sin() * 3.0 * s;
        let (hx, hy) = (270.0 * s + sway, 250.0 * s + bob);
        let shade = self.skin.mix(hex(0x000000), 0.14);

        p.ellipse(
            270.0 * s + sway * 0.3,
            610.0 * s,
            235.0 * s,
            200.0 * s,
            self.shirt,
            1.0,
        );
        p.ellipse(
            270.0 * s + sway * 0.3,
            430.0 * s,
            70.0 * s,
            34.0 * s,
            self.shirt.mix(hex(0x000000), 0.18),
            1.0,
        );
        p.rrect(
            hx - 34.0 * s,
            hy + 90.0 * s,
            68.0 * s,
            95.0 * s,
            30.0 * s,
            shade,
            1.0,
        );

        match self.style {
            Hair::Long => {
                p.ellipse(hx, hy - 40.0 * s, 136.0 * s, 124.0 * s, self.hair, 1.0);
                for side in [-1.0, 1.0] {
                    let x = hx + side * 100.0 * s - 48.0 * s;
                    p.rrect(
                        x,
                        hy - 60.0 * s,
                        96.0 * s,
                        270.0 * s,
                        48.0 * s,
                        self.hair,
                        1.0,
                    );
                }
            }
            Hair::Curly => {
                for (dx, dy, r) in [
                    (-110.0, -40.0, 52.0),
                    (110.0, -40.0, 52.0),
                    (-80.0, -105.0, 60.0),
                    (80.0, -105.0, 60.0),
                    (0.0, -130.0, 66.0),
                    (-120.0, 20.0, 40.0),
                    (120.0, 20.0, 40.0),
                ] {
                    p.circle(hx + dx * s, hy + dy * s, r * s, self.hair, 1.0);
                }
            }
            Hair::Short => {
                p.ellipse(hx, hy - 30.0 * s, 128.0 * s, 128.0 * s, self.hair, 1.0);
            }
        }

        for side in [-1.0, 1.0] {
            p.ellipse(
                hx + side * 114.0 * s,
                hy + 10.0 * s,
                22.0 * s,
                30.0 * s,
                shade,
                1.0,
            );
        }
        p.ellipse(hx, hy, 114.0 * s, 132.0 * s, self.skin, 1.0);

        match self.style {
            Hair::Short => {
                p.ellipse(
                    hx + 8.0 * s,
                    hy - 98.0 * s,
                    108.0 * s,
                    52.0 * s,
                    self.hair,
                    1.0,
                );
                p.ellipse(
                    hx - 78.0 * s,
                    hy - 62.0 * s,
                    34.0 * s,
                    50.0 * s,
                    self.hair,
                    1.0,
                );
            }
            Hair::Long => {
                p.ellipse(
                    hx - 30.0 * s,
                    hy - 100.0 * s,
                    100.0 * s,
                    50.0 * s,
                    self.hair,
                    1.0,
                );
                p.ellipse(
                    hx + 70.0 * s,
                    hy - 90.0 * s,
                    60.0 * s,
                    46.0 * s,
                    self.hair,
                    1.0,
                );
            }
            Hair::Curly => {
                for (dx, dy, r) in [
                    (-60.0, -112.0, 34.0),
                    (0.0, -122.0, 36.0),
                    (60.0, -112.0, 34.0),
                ] {
                    p.circle(hx + dx * s, hy + dy * s, r * s, self.hair, 1.0);
                }
            }
        }

        for side in [-1.0, 1.0] {
            p.soft_circle(
                hx + side * 62.0 * s,
                hy + 52.0 * s,
                14.0 * s,
                12.0 * s,
                hex(0xff7a7a),
                0.28,
            );
        }

        let blink = (t % 3.7) < 0.13;
        let ink = hex(0x2a2430);
        for side in [-1.0, 1.0] {
            let ex = hx + side * 44.0 * s;
            let ey = hy + 8.0 * s;
            if blink {
                p.line(ex - 13.0 * s, ey, ex + 13.0 * s, ey, 5.0 * s, ink, 1.0);
            } else {
                p.ellipse(ex, ey, 12.0 * s, 16.0 * s, ink, 1.0);
                p.circle(ex + 4.0 * s, ey - 5.0 * s, 4.0 * s, hex(0xffffff), 0.9);
            }
            let lift = if talk > 0.5 { 3.0 * s } else { 0.0 };
            p.arc(
                ex,
                ey - 12.0 * s - lift,
                26.0 * s,
                1.25 * PI,
                1.75 * PI,
                7.0 * s,
                self.hair.mix(ink, 0.4),
            );
        }

        p.ellipse(hx, hy + 40.0 * s, 10.0 * s, 7.0 * s, shade, 0.8);
        let my = hy + 78.0 * s;
        if talk > 0.08 {
            let open = (10.0 + 14.0 * talk.min(1.0)) * s;
            p.ellipse(hx, my - 4.0 * s, 30.0 * s, open, hex(0x6b2f35), 1.0);
            p.ellipse(
                hx,
                my + open * 0.45,
                15.0 * s,
                open * 0.32,
                hex(0xe0707a),
                1.0,
            );
            p.ellipse(
                hx,
                my - 4.0 * s - open * 0.8,
                36.0 * s,
                open * 0.62,
                self.skin,
                1.0,
            );
        } else {
            p.arc(
                hx,
                my - 26.0 * s,
                34.0 * s,
                0.22 * PI,
                0.78 * PI,
                6.0 * s,
                hex(0x7a3b3b),
            );
        }
    }
}
