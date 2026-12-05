//! The store demo's screen recordings: made-up app screens (a plan dashboard, a product page, a
//! settings form, a task board, a welcome checklist). Each has four states a few seconds apart (a
//! highlighted row, bar or card) and a pointer dot that moves to what is highlighted.

use super::paint::{Font, Ink, Pix, Rgb, hex};

const BG: Rgb = hex(0xf3f5f4);
const INK: Rgb = hex(0x17211c);
const MUTED: Rgb = hex(0x5f6b65);
const LINE: Rgb = hex(0xe1e6e3);
const WHITE: Rgb = hex(0xffffff);

type R = Result<(), String>;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Dashboard,
    Product,
    Pricing,
    Form,
    Board,
    Checklist,
}

#[derive(Debug, Clone, Copy)]
pub struct Theme {
    pub accent: Rgb,
    pub deep: Rgb,
}

impl Theme {
    fn soft(&self) -> Rgb {
        self.accent.mix(WHITE, 0.86)
    }
    fn mid(&self) -> Rgb {
        self.accent.mix(WHITE, 0.55)
    }
}

pub const GREEN: Theme = Theme {
    accent: hex(0x176b4b),
    deep: hex(0x0f3326),
};
pub const INDIGO: Theme = Theme {
    accent: hex(0x4f46e5),
    deep: hex(0x272270),
};
pub const CORAL: Theme = Theme {
    accent: hex(0xd9483b),
    deep: hex(0x6e1f18),
};
pub const AMBER: Theme = Theme {
    accent: hex(0xc76a06),
    deep: hex(0x5c3203),
};
pub const TEAL: Theme = Theme {
    accent: hex(0x0e7490),
    deep: hex(0x0b3a48),
};
pub const PINK: Theme = Theme {
    accent: hex(0xc0266d),
    deep: hex(0x5a1234),
};

pub const STATE_S: f32 = 4.0;

pub struct Screen {
    pub kind: Kind,
    pub theme: Theme,
    pub w: usize,
    pub h: usize,
}

impl Screen {
    pub fn portrait(&self) -> bool {
        self.h > self.w
    }

    /// Design units to pixels: landscape screens are drawn on 1920 × 1200, portrait on 1080 × 1920.
    fn u(&self) -> f32 {
        if self.portrait() {
            self.w as f32 / 1080.0
        } else {
            self.h as f32 / 1200.0
        }
    }

    pub fn state_at(t: f32) -> usize {
        (t / STATE_S) as usize % 4
    }

    /// The blurred "email address" line, as fractions of the picture.
    pub fn email_rect(&self) -> Option<(f64, f64, f64, f64)> {
        if self.kind != Kind::Dashboard {
            return None;
        }
        let (x, y, w, h) = if self.portrait() {
            (174.0, 1774.0, 440.0, 60.0)
        } else {
            (22.0, 1060.0, 262.0, 40.0)
        };
        let (dw, dh) = if self.portrait() {
            (1080.0, 1920.0)
        } else {
            (1920.0, 1200.0)
        };
        Some((x / dw, y / dh, w / dw, h / dh))
    }

    /// Where the pointer rests in each state, in design units.
    fn targets(&self) -> [(f32, f32); 4] {
        match (self.kind, self.portrait()) {
            (Kind::Dashboard, true) => {
                let r = |i: usize| (520.0, 1260.0 + 100.0 * i as f32 + 44.0);
                [r(0), r(1), (700.0, 760.0), r(3)]
            }
            (Kind::Dashboard, false) => {
                let r = |i: usize| (1600.0, 526.0 + 104.0 * i as f32 + 44.0);
                [r(0), r(1), (1020.0, 560.0), r(3)]
            }
            (Kind::Product | Kind::Pricing, _) => {
                let f = |i: usize| (1520.0, 440.0 + 130.0 * i as f32);
                [f(0), f(1), f(2), (1400.0, 900.0)]
            }
            (Kind::Form, _) => {
                let f = |i: usize| (900.0, 360.0 + 150.0 * i as f32 + 72.0);
                [f(0), f(1), f(2), (540.0, 1046.0)]
            }
            (Kind::Board, _) => [
                (400.0, 330.0),
                (1000.0, 520.0),
                (1600.0, 330.0),
                (1000.0, 330.0),
            ],
            (Kind::Checklist, _) => {
                let r = |i: usize| (1640.0, 290.0 + 130.0 * i as f32);
                [r(3), r(4), r(5), r(4)]
            }
        }
    }

    /// The pointer at `t` seconds, in pixels: it glides to each state's target, then drifts.
    pub fn pointer(&self, t: f32) -> (f32, f32) {
        let tg = self.targets();
        let k = Self::state_at(t);
        let prev = tg[(k + 3) % 4];
        let next = tg[k];
        let into = (t % STATE_S / 0.9).min(1.0);
        let e = into * into * (3.0 - 2.0 * into);
        let drift = (t * 1.3).sin() * 10.0;
        let u = self.u();
        (
            (prev.0 + (next.0 - prev.0) * e + drift) * u,
            (prev.1 + (next.1 - prev.1) * e + (t * 0.9).cos() * 6.0) * u,
        )
    }

    pub fn draw_pointer(&self, p: &mut Pix, (x, y): (f32, f32)) {
        let u = self.u();
        p.soft_circle(x, y + 3.0 * u, 20.0 * u, 8.0 * u, hex(0x000000), 0.18);
        p.circle(x, y, 19.0 * u, WHITE, 0.95);
        p.circle(x, y, 13.0 * u, INK, 0.75);
    }

    /// The picture without the pointer, in state `state`.
    pub fn base(&self, ink: &mut Ink, state: usize) -> Result<Pix, String> {
        let mut p = Pix::new(self.w, self.h, BG);
        let d = Draw {
            u: self.u(),
            t: self.theme,
            state,
        };
        match (self.kind, self.portrait()) {
            (Kind::Dashboard, true) => d.dashboard_portrait(&mut p, ink)?,
            (Kind::Dashboard, false) => d.dashboard(&mut p, ink)?,
            (Kind::Product, _) => d.product(
                &mut p,
                ink,
                ["Make forms people", "enjoy filling in."],
                "NEW · Version 2",
            )?,
            (Kind::Pricing, _) => d.product(
                &mut p,
                ink,
                ["Simple pricing", "for every team."],
                "Free for 14 days",
            )?,
            (Kind::Form, _) => d.form(&mut p, ink)?,
            (Kind::Board, _) => d.board(&mut p, ink)?,
            (Kind::Checklist, _) => d.checklist(&mut p, ink)?,
        }
        Ok(p)
    }
}

struct Draw {
    u: f32,
    t: Theme,
    state: usize,
}

impl Draw {
    fn f(&self, px: f32, weight: u32, c: Rgb) -> Font {
        Font::new(px * self.u, weight, c)
    }

    fn text(&self, p: &mut Pix, ink: &mut Ink, s: &str, x: f32, y: f32, f: &Font) -> R {
        ink.draw(p, s, x * self.u, y * self.u, f).map(|_| ())
    }

    #[allow(clippy::too_many_arguments)]
    fn rr(&self, p: &mut Pix, x: f32, y: f32, w: f32, h: f32, r: f32, c: Rgb) {
        let u = self.u;
        p.rrect(x * u, y * u, w * u, h * u, r * u, c, 1.0);
    }

    fn card(&self, p: &mut Pix, x: f32, y: f32, w: f32, h: f32) {
        let u = self.u;
        p.card(x * u, y * u, w * u, h * u, 24.0 * u, u);
    }

    fn circle(&self, p: &mut Pix, x: f32, y: f32, r: f32, c: Rgb) {
        p.circle(x * self.u, y * self.u, r * self.u, c, 1.0);
    }

    /// A pill with centred text.
    #[allow(clippy::too_many_arguments)]
    fn pill(
        &self,
        p: &mut Pix,
        ink: &mut Ink,
        s: &str,
        x: f32,
        y: f32,
        w: f32,
        h: f32,
        bg: Rgb,
        f: &Font,
    ) -> R {
        self.rr(p, x, y, w, h, h / 2.0, bg);
        ink.center(p, s, (x + w / 2.0) * self.u, (y + h / 2.0) * self.u, f)
    }

    fn check(&self, p: &mut Pix, x: f32, y: f32, r: f32, done: bool) {
        let u = self.u;
        if done {
            self.circle(p, x, y, r, self.t.accent);
            p.line(
                (x - r * 0.4) * u,
                y * u,
                (x - r * 0.1) * u,
                (y + r * 0.32) * u,
                3.5 * u,
                WHITE,
                1.0,
            );
            p.line(
                (x - r * 0.1) * u,
                (y + r * 0.32) * u,
                (x + r * 0.45) * u,
                (y - r * 0.35) * u,
                3.5 * u,
                WHITE,
                1.0,
            );
        } else {
            self.circle(p, x, y, r, self.t.mid());
            self.circle(p, x, y, r - 3.0, WHITE);
        }
    }

    fn avatars(&self, p: &mut Pix, x: f32, y: f32, r: f32) {
        for (i, c) in [hex(0xf0b27a), hex(0x8fb8f2), hex(0xb39ddb)]
            .iter()
            .enumerate()
        {
            let cx = x + i as f32 * r * 1.3;
            self.circle(p, cx, y, r + 3.0, WHITE);
            self.circle(p, cx, y, r, *c);
            self.circle(p, cx, y - r * 0.2, r * 0.36, WHITE.mix(*c, 0.3));
            p.ellipse(
                cx * self.u,
                (y + r * 0.62) * self.u,
                r * 0.6 * self.u,
                r * 0.36 * self.u,
                WHITE.mix(*c, 0.3),
                1.0,
            );
        }
    }

    fn logo(&self, p: &mut Pix, x: f32, y: f32, s: f32, c: Rgb) {
        self.rr(p, x, y, s, s, s * 0.28, c);
        self.circle(p, x + s * 0.5, y + s * 0.5, s * 0.22, WHITE);
        self.circle(p, x + s * 0.5, y + s * 0.5, s * 0.1, c);
    }

    #[allow(clippy::too_many_arguments)]
    fn bars(
        &self,
        p: &mut Pix,
        ink: &mut Ink,
        x0: f32,
        x1: f32,
        top: f32,
        base: f32,
        label_px: f32,
    ) -> R {
        let vals = [0.42, 0.5, 0.57, 0.55, 0.72, 0.9];
        let nums = ["840", "1,010", "1,150", "1,110", "1,460", "1,920"];
        let months = ["Mar", "Apr", "May", "Jun", "Jul", "Aug"];
        let hi = [5, 4, 5, 3][self.state];
        let u = self.u;
        for g in 0..4 {
            let y = base - (base - top) * g as f32 / 3.0;
            p.rect(x0 * u, y * u, (x1 - x0) * u, 2.0 * u, LINE);
        }
        let slot = (x1 - x0) / 6.0;
        for (i, v) in vals.iter().enumerate() {
            let bw = slot * 0.5;
            let bx = x0 + slot * i as f32 + (slot - bw) / 2.0;
            let bh = (base - top) * v;
            let c = if i == hi { self.t.accent } else { self.t.mid() };
            self.rr(p, bx, base - bh, bw, bh, 12.0, c);
            p.rect(bx * u, (base - 12.0) * u, bw * u, 12.0 * u, c);
            let lf = self.f(label_px, 500, MUTED);
            ink.center(
                p,
                months[i],
                (bx + bw / 2.0) * u,
                (base + label_px) * u,
                &lf,
            )?;
            if i == hi {
                let f = self.f(label_px, 700, WHITE);
                let tw = label_px * 3.6;
                self.pill(
                    p,
                    ink,
                    nums[i],
                    bx + bw / 2.0 - tw / 2.0,
                    base - bh - label_px * 2.6,
                    tw,
                    label_px * 1.9,
                    INK,
                    &f,
                )?;
            }
        }
        Ok(())
    }

    #[allow(clippy::too_many_arguments)]
    fn goals(&self, p: &mut Pix, ink: &mut Ink, x: f32, y0: f32, w: f32, step: f32, big: f32) -> R {
        let rows = [
            ("Launch the new onboarding", "Due Oct 3 · Priya", true),
            ("Cut setup time in half", "Due Oct 17 · Sam", true),
            ("Ship the tablet layout", "Due Nov 7 · Jordan", false),
            ("Reach 10k weekly users", "Due Nov 28 · Alex", true),
        ];
        for (i, (title, sub, done)) in rows.iter().enumerate() {
            let ry = y0 + step * i as f32;
            if i == self.state {
                self.rr(p, x + 20.0, ry, w - 40.0, step - 14.0, 18.0, self.t.soft());
            }
            self.check(p, x + 64.0, ry + (step - 14.0) / 2.0, big * 0.7, *done);
            self.text(
                p,
                ink,
                title,
                x + 104.0,
                ry + step * 0.12,
                &self.f(big, 600, INK),
            )?;
            self.text(
                p,
                ink,
                sub,
                x + 104.0,
                ry + step * 0.12 + big * 1.45,
                &self.f(big * 0.76, 400, MUTED),
            )?;
        }
        Ok(())
    }

    #[allow(clippy::too_many_arguments)]
    fn kpi(
        &self,
        p: &mut Pix,
        ink: &mut Ink,
        (x, y, w, h): (f32, f32, f32, f32),
        label: &str,
        value: &str,
        chip: &str,
        big: f32,
    ) -> R {
        self.card(p, x, y, w, h);
        self.text(
            p,
            ink,
            label,
            x + 32.0,
            y + 28.0,
            &self.f(big * 0.44, 500, MUTED),
        )?;
        self.text(
            p,
            ink,
            value,
            x + 32.0,
            y + 28.0 + big * 0.8,
            &self.f(big, 800, INK),
        )?;
        let cf = self.f(big * 0.4, 700, self.t.accent);
        let cw = big * 2.2;
        self.pill(
            p,
            ink,
            chip,
            x + w - 32.0 - cw,
            y + 30.0,
            cw,
            big * 0.8,
            self.t.soft(),
            &cf,
        )?;
        let pts = [0.2, 0.35, 0.3, 0.5, 0.45, 0.7, 0.85];
        let (sx, sw, sy, sh) = (x + w * 0.55, w * 0.45 - 32.0, y + h - 30.0, h * 0.32);
        for k in 0..pts.len() - 1 {
            let a = (sx + sw * k as f32 / 6.0, sy - sh * pts[k]);
            let b = (sx + sw * (k + 1) as f32 / 6.0, sy - sh * pts[k + 1]);
            p.line(
                a.0 * self.u,
                a.1 * self.u,
                b.0 * self.u,
                b.1 * self.u,
                4.0 * self.u,
                self.t.accent,
                1.0,
            );
        }
        Ok(())
    }

    fn contact(&self, p: &mut Pix, ink: &mut Ink, x: f32, y: f32, big: f32) -> R {
        self.circle(p, x, y + big * 1.2, big * 1.1, hex(0xf0b27a));
        self.circle(p, x, y + big * 0.95, big * 0.42, hex(0xfbe3cf));
        self.text(
            p,
            ink,
            "Questions? Write to",
            x + big * 2.0,
            y,
            &self.f(big * 0.8, 500, MUTED),
        )?;
        self.text(
            p,
            ink,
            "alex.morgan@example.com",
            x + big * 2.0,
            y + big * 1.2,
            &self.f(big, 600, INK),
        )
    }

    fn dashboard(&self, p: &mut Pix, ink: &mut Ink) -> R {
        let u = self.u;
        p.rect(0.0, 0.0, 300.0 * u, p.h as f32, self.t.deep);
        self.logo(p, 40.0, 44.0, 48.0, self.t.accent.mix(WHITE, 0.25));
        self.text(p, ink, "Planboard", 104.0, 50.0, &self.f(30.0, 700, WHITE))?;
        for (i, item) in ["Overview", "Goals", "Team", "Reports", "Settings"]
            .iter()
            .enumerate()
        {
            let y = 150.0 + 66.0 * i as f32;
            if i == 0 {
                p.rrect(24.0 * u, y * u, 252.0 * u, 54.0 * u, 14.0 * u, WHITE, 0.12);
            }
            let c = if i == 0 { WHITE } else { hex(0xb4cbc0) };
            p.rrect(
                48.0 * u,
                (y + 18.0) * u,
                18.0 * u,
                18.0 * u,
                5.0 * u,
                c,
                0.9,
            );
            self.text(p, ink, item, 84.0, y + 13.0, &self.f(24.0, 500, c))?;
        }
        self.text(
            p,
            ink,
            "Quarterly plan",
            360.0,
            52.0,
            &self.f(54.0, 800, INK),
        )?;
        self.text(
            p,
            ink,
            "Q3 · Product team · Updated today",
            362.0,
            130.0,
            &self.f(24.0, 400, MUTED),
        )?;
        self.avatars(p, 1560.0, 90.0, 24.0);
        let bf = self.f(24.0, 600, WHITE);
        self.pill(
            p,
            ink,
            "Share",
            1700.0,
            62.0,
            160.0,
            56.0,
            self.t.accent,
            &bf,
        )?;
        let kw = 480.0;
        for (i, (l, v, c)) in [
            ("Revenue", "$482k", "+12%"),
            ("Signups", "8,940", "+18%"),
            ("Churn", "1.9%", "−0.4"),
        ]
        .iter()
        .enumerate()
        {
            self.kpi(
                p,
                ink,
                (360.0 + (kw + 30.0) * i as f32, 196.0, kw, 168.0),
                l,
                v,
                c,
                50.0,
            )?;
        }
        self.card(p, 360.0, 396.0, 860.0, 764.0);
        self.text(
            p,
            ink,
            "Signups by month",
            396.0,
            428.0,
            &self.f(28.0, 700, INK),
        )?;
        self.text(
            p,
            ink,
            "New accounts, 2026",
            396.0,
            472.0,
            &self.f(20.0, 400, MUTED),
        )?;
        self.bars(p, ink, 420.0, 1180.0, 600.0, 1076.0, 20.0)?;
        self.card(p, 1250.0, 396.0, 610.0, 764.0);
        self.text(
            p,
            ink,
            "Goals for Q3",
            1286.0,
            428.0,
            &self.f(28.0, 700, INK),
        )?;
        self.text(
            p,
            ink,
            "3 of 4 on track",
            1286.0,
            472.0,
            &self.f(20.0, 400, MUTED),
        )?;
        self.goals(p, ink, 1250.0, 526.0, 610.0, 104.0, 25.0)?;
        p.rect(1286.0 * u, 958.0 * u, 538.0 * u, 2.0 * u, LINE);
        self.text(
            p,
            ink,
            "Overall progress",
            1286.0,
            990.0,
            &self.f(22.0, 600, INK),
        )?;
        self.text(
            p,
            ink,
            "68%",
            1770.0,
            990.0,
            &self.f(22.0, 700, self.t.accent),
        )?;
        self.rr(p, 1286.0, 1040.0, 538.0, 16.0, 8.0, LINE);
        self.rr(p, 1286.0, 1040.0, 538.0 * 0.68, 16.0, 8.0, self.t.accent);
        self.text(
            p,
            ink,
            "Next review Oct 31",
            1286.0,
            1078.0,
            &self.f(20.0, 400, MUTED),
        )?;
        self.text(
            p,
            ink,
            "Questions? Write to",
            30.0,
            1032.0,
            &self.f(18.0, 500, hex(0xb4cbc0)),
        )?;
        self.text(
            p,
            ink,
            "alex.morgan@example.com",
            30.0,
            1068.0,
            &self.f(18.0, 600, WHITE),
        )
    }

    fn dashboard_portrait(&self, p: &mut Pix, ink: &mut Ink) -> R {
        self.logo(p, 60.0, 72.0, 56.0, self.t.accent);
        self.avatars(p, 900.0, 100.0, 28.0);
        self.text(
            p,
            ink,
            "Quarterly plan",
            60.0,
            176.0,
            &self.f(68.0, 800, INK),
        )?;
        self.text(
            p,
            ink,
            "Q3 · Product team · Updated today",
            62.0,
            270.0,
            &self.f(30.0, 400, MUTED),
        )?;
        self.kpi(
            p,
            ink,
            (60.0, 340.0, 465.0, 210.0),
            "Revenue",
            "$482k",
            "+12%",
            58.0,
        )?;
        self.kpi(
            p,
            ink,
            (555.0, 340.0, 465.0, 210.0),
            "Signups",
            "8,940",
            "+18%",
            58.0,
        )?;
        self.card(p, 60.0, 584.0, 960.0, 500.0);
        self.text(
            p,
            ink,
            "Signups by month",
            100.0,
            616.0,
            &self.f(32.0, 700, INK),
        )?;
        self.bars(p, ink, 110.0, 980.0, 740.0, 1010.0, 24.0)?;
        self.card(p, 60.0, 1118.0, 960.0, 574.0);
        self.text(
            p,
            ink,
            "Goals for Q3",
            100.0,
            1150.0,
            &self.f(32.0, 700, INK),
        )?;
        self.text(
            p,
            ink,
            "3 of 4 on track",
            100.0,
            1198.0,
            &self.f(24.0, 400, MUTED),
        )?;
        self.goals(p, ink, 60.0, 1260.0, 960.0, 100.0, 30.0)?;
        self.card(p, 60.0, 1726.0, 960.0, 150.0);
        self.contact(p, ink, 118.0, 1748.0, 30.0)
    }

    fn product(&self, p: &mut Pix, ink: &mut Ink, head: [&str; 2], chip: &str) -> R {
        let u = self.u;
        p.linear(hex(0xfbfbfe), self.t.soft(), 20.0);
        p.rect(0.0, 0.0, p.w as f32, 100.0 * u, WHITE);
        p.rect(0.0, 100.0 * u, p.w as f32, 2.0 * u, LINE);
        self.logo(p, 120.0, 26.0, 48.0, self.t.accent);
        self.text(p, ink, "Studio", 184.0, 32.0, &self.f(30.0, 800, INK))?;
        for (l, x) in [
            ("Product", 1000.0),
            ("Pricing", 1140.0),
            ("Customers", 1270.0),
            ("Docs", 1440.0),
        ] {
            self.text(p, ink, l, x, 36.0, &self.f(23.0, 500, MUTED))?;
        }
        let bf = self.f(22.0, 700, WHITE);
        self.pill(
            p,
            ink,
            "Get started",
            1630.0,
            24.0,
            190.0,
            54.0,
            self.t.accent,
            &bf,
        )?;
        let cf = self.f(20.0, 700, self.t.accent);
        self.pill(
            p,
            ink,
            chip,
            120.0,
            250.0,
            250.0,
            44.0,
            self.t.soft().mix(self.t.accent, 0.08),
            &cf,
        )?;
        self.text(p, ink, head[0], 116.0, 320.0, &self.f(76.0, 800, INK))?;
        self.text(
            p,
            ink,
            head[1],
            116.0,
            414.0,
            &self.f(76.0, 800, self.t.accent),
        )?;
        self.text(
            p,
            ink,
            "Drag in fields, share a link and watch the",
            120.0,
            540.0,
            &self.f(28.0, 400, MUTED),
        )?;
        self.text(
            p,
            ink,
            "answers arrive. No setup, no code.",
            120.0,
            582.0,
            &self.f(28.0, 400, MUTED),
        )?;
        let bf = self.f(26.0, 700, WHITE);
        self.pill(
            p,
            ink,
            "Start free",
            120.0,
            670.0,
            230.0,
            76.0,
            self.t.accent,
            &bf,
        )?;
        self.rr(p, 372.0, 670.0, 230.0, 76.0, 38.0, LINE);
        self.rr(p, 375.0, 673.0, 224.0, 70.0, 35.0, WHITE);
        ink.center(
            p,
            "Watch demo",
            487.0 * u,
            708.0 * u,
            &self.f(26.0, 600, INK),
        )?;
        for (i, s) in ["4.9 rating", "12k teams", "SOC 2 ready"]
            .iter()
            .enumerate()
        {
            self.check(p, 136.0 + 220.0 * i as f32, 846.0, 14.0, true);
            self.text(
                p,
                ink,
                s,
                160.0 + 220.0 * i as f32,
                832.0,
                &self.f(22.0, 600, INK),
            )?;
        }
        let mut panel = Pix::new((780.0 * u) as usize, (880.0 * u) as usize, self.t.accent);
        panel.linear(self.t.accent, self.t.deep.mix(self.t.accent, 0.4), 50.0);
        p.shadow(
            1040.0 * u,
            190.0 * u,
            780.0 * u,
            880.0 * u,
            40.0 * u,
            30.0 * u,
            0.18,
        );
        let (px0, py0) = ((1040.0 * u) as usize, (190.0 * u) as usize);
        for y in 0..panel.h {
            for x in 0..panel.w {
                let (fx, fy) = (x as f32 + 0.5, y as f32 + 0.5);
                let r = 40.0 * u;
                let (hw, hh) = (panel.w as f32 / 2.0, panel.h as f32 / 2.0);
                let qx = (fx - hw).abs() - (hw - r);
                let qy = (fy - hh).abs() - (hh - r);
                let d = qx.max(0.0).hypot(qy.max(0.0)) + qx.max(qy).min(0.0) - r;
                let a = (0.5 - d).clamp(0.0, 1.0);
                let i = (py0 + y) * p.w + px0 + x;
                if i < p.px.len() {
                    p.px[i] = p.px[i].mix(panel.px[y * panel.w + x], a);
                }
            }
        }
        p.circle(1760.0 * u, 250.0 * u, 120.0 * u, WHITE, 0.12);
        p.circle(1100.0 * u, 1010.0 * u, 80.0 * u, WHITE, 0.1);
        self.card(p, 1130.0, 300.0, 600.0, 690.0);
        self.text(
            p,
            ink,
            "Event sign-up",
            1180.0,
            336.0,
            &self.f(32.0, 800, INK),
        )?;
        for (i, (l, v)) in [
            ("Name", "Riley Chen"),
            ("Team", "Design"),
            ("Dietary needs", "Vegetarian"),
        ]
        .iter()
        .enumerate()
        {
            let y = 410.0 + 130.0 * i as f32;
            self.text(p, ink, l, 1180.0, y, &self.f(20.0, 600, MUTED))?;
            let c = if i == self.state { self.t.accent } else { LINE };
            self.rr(p, 1178.0, y + 32.0, 504.0, 66.0, 14.0, c);
            self.rr(p, 1181.0, y + 35.0, 498.0, 60.0, 12.0, WHITE);
            self.text(p, ink, v, 1202.0, y + 50.0, &self.f(24.0, 500, INK))?;
        }
        let c = if self.state == 3 {
            self.t.deep
        } else {
            self.t.accent
        };
        self.pill(
            p,
            ink,
            "Send",
            1180.0,
            864.0,
            504.0,
            72.0,
            c,
            &self.f(26.0, 700, WHITE),
        )
    }

    fn form(&self, p: &mut Pix, ink: &mut Ink) -> R {
        let u = self.u;
        p.rect(0.0, 0.0, 360.0 * u, p.h as f32, hex(0xeaedeb));
        self.text(p, ink, "Settings", 48.0, 56.0, &self.f(36.0, 800, INK))?;
        for (i, l) in ["Profile", "Account", "Notifications", "Billing", "Security"]
            .iter()
            .enumerate()
        {
            let y = 150.0 + 64.0 * i as f32;
            if i == 1 {
                self.rr(p, 28.0, y, 304.0, 52.0, 14.0, WHITE);
            }
            let c = if i == 1 { INK } else { MUTED };
            self.text(
                p,
                ink,
                l,
                52.0,
                y + 12.0,
                &self.f(23.0, if i == 1 { 700 } else { 500 }, c),
            )?;
        }
        self.text(p, ink, "Account", 440.0, 56.0, &self.f(48.0, 800, INK))?;
        self.rr(p, 440.0, 150.0, 1380.0, 86.0, 18.0, self.t.soft());
        self.circle(p, 488.0, 193.0, 20.0, self.t.accent);
        ink.center(p, "!", 488.0 * u, 193.0 * u, &self.f(26.0, 800, WHITE))?;
        self.text(
            p,
            ink,
            "Couldn't save your changes. Please try again.",
            528.0,
            176.0,
            &self.f(25.0, 600, self.t.deep),
        )?;
        for (i, (l, v)) in [
            ("Display name", "Jordan Lee"),
            ("Time zone", "Pacific Time (UTC−08:00)"),
            ("Language", "English (US)"),
        ]
        .iter()
        .enumerate()
        {
            let y = 300.0 + 150.0 * i as f32;
            self.text(p, ink, l, 440.0, y + 36.0, &self.f(22.0, 600, MUTED))?;
            let c = if i == self.state { self.t.accent } else { LINE };
            self.rr(p, 440.0, y + 72.0, 900.0, 78.0, 16.0, c);
            self.rr(p, 443.0, y + 75.0, 894.0, 72.0, 14.0, WHITE);
            self.text(p, ink, v, 468.0, y + 92.0, &self.f(26.0, 500, INK))?;
        }
        self.text(
            p,
            ink,
            "Email me a weekly summary",
            440.0,
            806.0,
            &self.f(26.0, 500, INK),
        )?;
        self.rr(p, 1240.0, 798.0, 100.0, 54.0, 27.0, self.t.accent);
        self.circle(p, 1313.0, 825.0, 22.0, WHITE);
        p.rect(440.0 * u, 900.0 * u, 900.0 * u, 2.0 * u, LINE);
        let c = if self.state == 3 {
            self.t.deep
        } else {
            self.t.accent
        };
        self.pill(
            p,
            ink,
            "Save changes",
            440.0,
            1010.0,
            260.0,
            76.0,
            c,
            &self.f(26.0, 700, WHITE),
        )?;
        self.text(p, ink, "Cancel", 740.0, 1032.0, &self.f(26.0, 600, MUTED))?;
        self.card(p, 1420.0, 300.0, 400.0, 300.0);
        self.circle(p, 1620.0, 400.0, 64.0, hex(0x8fb8f2));
        self.circle(p, 1620.0, 382.0, 24.0, hex(0xdbe8fb));
        p.ellipse(
            1620.0 * u,
            432.0 * u,
            38.0 * u,
            22.0 * u,
            hex(0xdbe8fb),
            1.0,
        );
        ink.center(
            p,
            "Jordan Lee",
            1620.0 * u,
            510.0 * u,
            &self.f(26.0, 700, INK),
        )?;
        ink.center(
            p,
            "Member since 2024",
            1620.0 * u,
            552.0 * u,
            &self.f(20.0, 400, MUTED),
        )
    }

    fn board(&self, p: &mut Pix, ink: &mut Ink) -> R {
        self.text(p, ink, "Sprint 14", 80.0, 48.0, &self.f(48.0, 800, INK))?;
        self.text(
            p,
            ink,
            "Weekly update · Nov 24 – 28",
            82.0,
            118.0,
            &self.f(24.0, 400, MUTED),
        )?;
        self.avatars(p, 1620.0, 84.0, 26.0);
        let tags = [
            ("Design", INDIGO.accent),
            ("Bug", CORAL.accent),
            ("Docs", TEAL.accent),
            ("Release", self.t.accent),
        ];
        let cols: [(&str, [(&str, usize); 3]); 3] = [
            (
                "To do",
                [
                    ("Empty state for search", 0),
                    ("Retry failed uploads", 1),
                    ("Write the setup guide", 2),
                ],
            ),
            (
                "In progress",
                [
                    ("New settings layout", 0),
                    ("Faster first launch", 3),
                    ("Fix the share sheet", 1),
                ],
            ),
            (
                "Done",
                [
                    ("Dark mode icons", 0),
                    ("Release notes 2.4", 2),
                    ("Ship version 2.4", 3),
                ],
            ),
        ];
        let lifted = [(0usize, 0usize), (1, 1), (2, 0), (1, 0)][self.state];
        for (ci, (name, cards)) in cols.iter().enumerate() {
            let x = 80.0 + 600.0 * ci as f32;
            self.rr(p, x, 180.0, 560.0, 960.0, 28.0, hex(0xe8ecea));
            self.text(p, ink, name, x + 32.0, 212.0, &self.f(26.0, 700, INK))?;
            let n = format!("{}", [4, 3, 5][ci]);
            self.pill(
                p,
                ink,
                &n,
                x + 480.0,
                210.0,
                48.0,
                36.0,
                WHITE,
                &self.f(20.0, 700, MUTED),
            )?;
            for (k, (title, tag)) in cards.iter().enumerate() {
                let y = 276.0 + 196.0 * k as f32;
                let up = (ci, k) == lifted;
                let dy = if up { -8.0 } else { 0.0 };
                if up {
                    let u = self.u;
                    p.shadow(
                        (x + 20.0) * u,
                        (y + dy) * u,
                        520.0 * u,
                        172.0 * u,
                        20.0 * u,
                        30.0 * u,
                        0.22,
                    );
                    self.rr(p, x + 17.0, y + dy - 3.0, 526.0, 178.0, 22.0, self.t.accent);
                }
                self.card(p, x + 20.0, y + dy, 520.0, 172.0);
                let (tn, tc) = tags[*tag];
                self.pill(
                    p,
                    ink,
                    tn,
                    x + 44.0,
                    y + dy + 22.0,
                    120.0,
                    38.0,
                    tc.mix(WHITE, 0.85),
                    &self.f(19.0, 700, tc),
                )?;
                self.text(
                    p,
                    ink,
                    title,
                    x + 44.0,
                    y + dy + 78.0,
                    &self.f(26.0, 600, INK),
                )?;
                self.circle(
                    p,
                    x + 500.0,
                    y + dy + 42.0,
                    20.0,
                    [hex(0xf0b27a), hex(0x8fb8f2), hex(0xb39ddb)][(ci + k) % 3],
                );
                self.text(
                    p,
                    ink,
                    ["Due Fri", "Due Mon", "Done"][if ci == 2 { 2 } else { k % 2 }],
                    x + 44.0,
                    y + dy + 124.0,
                    &self.f(20.0, 500, MUTED),
                )?;
            }
        }
        Ok(())
    }

    fn checklist(&self, p: &mut Pix, ink: &mut Ink) -> R {
        let u = self.u;
        p.linear(self.t.soft(), hex(0xf7fbfc), 120.0);
        self.logo(p, 120.0, 80.0, 52.0, self.t.accent);
        self.text(
            p,
            ink,
            "Welcome aboard, Riley",
            120.0,
            170.0,
            &self.f(48.0, 800, INK),
        )?;
        self.text(
            p,
            ink,
            "Six quick steps to get the most out of it.",
            122.0,
            240.0,
            &self.f(25.0, 400, MUTED),
        )?;
        let done = 3 + self.state.min(2);
        let frac = done as f32 / 6.0;
        let (cx, cy, r) = (420.0 * u, 620.0 * u, 190.0 * u);
        p.arc(
            cx,
            cy,
            r,
            0.0,
            std::f32::consts::TAU,
            34.0 * u,
            WHITE.mix(self.t.accent, 0.15),
        );
        let a0 = -std::f32::consts::FRAC_PI_2;
        p.arc(
            cx,
            cy,
            r,
            a0,
            a0 + std::f32::consts::TAU * frac,
            34.0 * u,
            self.t.accent,
        );
        let pct = format!("{}%", (frac * 100.0).round());
        ink.center(p, &pct, cx, cy - 16.0 * u, &self.f(80.0, 800, INK))?;
        ink.center(p, "complete", cx, cy + 50.0 * u, &self.f(26.0, 500, MUTED))?;
        self.pill(
            p,
            ink,
            "Continue setup",
            270.0,
            900.0,
            300.0,
            76.0,
            self.t.accent,
            &self.f(26.0, 700, WHITE),
        )?;
        self.card(p, 860.0, 120.0, 980.0, 960.0);
        self.text(
            p,
            ink,
            "Getting started",
            912.0,
            160.0,
            &self.f(34.0, 800, INK),
        )?;
        let steps = [
            ("Create your workspace", "Name it and pick a colour"),
            ("Invite your team", "Send links to three people"),
            ("Connect your calendar", "See deadlines in one place"),
            ("Make your first board", "Start from a template"),
            ("Turn on reminders", "Get a nudge before due dates"),
            ("Install the phone app", "Check in from anywhere"),
        ];
        for (i, (t, s)) in steps.iter().enumerate() {
            let y = 240.0 + 130.0 * i as f32;
            if i == done.min(5) {
                self.rr(p, 884.0, y - 8.0, 932.0, 112.0, 18.0, self.t.soft());
            }
            self.check(p, 940.0, y + 46.0, 22.0, i < done);
            self.text(p, ink, t, 990.0, y + 6.0, &self.f(28.0, 600, INK))?;
            self.text(p, ink, s, 990.0, y + 50.0, &self.f(22.0, 400, MUTED))?;
        }
        Ok(())
    }
}
