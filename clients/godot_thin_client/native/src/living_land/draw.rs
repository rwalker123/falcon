//! Turning a placed sprite into the sixteen floats one MultiMesh instance is.

use super::atlas::{Atlas, Loop, Still, WALK_BASE};

/// Floats per instance: a 2D transform (8), a colour (4) and custom data (4).
pub const INSTANCE_FLOATS: usize = 16;
/// Where a still sprite stands in its cell, as a share of its painted height.
const STAND: f32 = 0.95;
const CENTRE: f32 = 0.5;
/// `custom.w` below zero tells the shader the instance does not sway.
const NO_SWAY: f32 = -1.0;

pub type Rgba = [f32; 4];

#[derive(Clone, Copy, Debug)]
pub struct Instance {
    /// Draw order: things further down the map stand in front.
    pub order: f32,
    pub(crate) x: f32,
    y: f32,
    w: f32,
    h: f32,
    pivot: (f32, f32),
    spin: f32,
    pub color: Rgba,
    custom: [f32; 4],
}

impl Instance {
    /// Which painting of the atlas this draws.
    #[cfg(test)]
    pub fn painting(&self) -> f32 {
        self.custom[0]
    }

    pub fn write(&self, dx: f32, out: &mut Vec<f32>) {
        let (sin, cos) = self.spin.sin_cos();
        let (ax, ay) = (self.w * cos, self.w * sin);
        let (bx, by) = (-self.h * sin, self.h * cos);
        let ox = self.x + dx - self.pivot.0 * ax - self.pivot.1 * bx;
        let oy = self.y - self.pivot.0 * ay - self.pivot.1 * by;
        out.extend_from_slice(&[ax, bx, 0.0, ox, ay, by, 0.0, oy]);
        out.extend_from_slice(&self.color);
        out.extend_from_slice(&self.custom);
    }
}

/// How a sprite is drawn, beyond where and how big.
#[derive(Clone, Copy, Debug)]
pub struct Look {
    pub flip: bool,
    pub alpha: f32,
    /// Horizontal and vertical squeeze.
    pub squeeze: (f32, f32),
    /// Phase of the sway in the wind; `None` stands still.
    pub sway: Option<f32>,
    /// Brightness, 1 as painted.
    pub shade: f32,
    pub shadow: bool,
    /// Draw order when it is not where the thing stands.
    pub order: Option<f32>,
}

impl Default for Look {
    fn default() -> Self {
        Self {
            flip: false,
            alpha: 1.0,
            squeeze: (1.0, 1.0),
            sway: None,
            shade: 1.0,
            shadow: true,
            order: None,
        }
    }
}

/// Contact shadows are thrown down and right, because the terrain art is lit from the top left.
struct Shadow;
impl Shadow {
    const RIGHT: f32 = 0.10;
    const UP: f32 = 0.04;
    const WIDTH: f32 = 1.08;
    const FLAT: f32 = 0.36;
    const DARK: f32 = 0.62;
}

/// The colour shadow under a party, as a share of the walker's width and height, and how solid it is.
struct PartyMark;
impl PartyMark {
    const WIDTH: f32 = 1.5;
    const FLAT: f32 = 0.42;
    const OPACITY: f32 = 0.78;
}

/// Collects one frame.
pub struct Canvas {
    disc: Still,
    /// Multiplied into everything drawn: white in sight, the mist's colour on remembered ground.
    pub tint: [f32; 3],
    pub shadows: Vec<Instance>,
    pub sprites: Vec<Instance>,
}

impl Canvas {
    pub fn new(atlas: &Atlas) -> Self {
        Self {
            disc: atlas.still("disc"),
            tint: [1.0; 3],
            shadows: Vec::new(),
            sprites: Vec::new(),
        }
    }

    pub fn clear(&mut self) {
        self.shadows.clear();
        self.sprites.clear();
        self.tint = [1.0; 3];
    }

    fn color(&self, rgb: [f32; 3], a: f32) -> Rgba {
        [
            rgb[0] * self.tint[0],
            rgb[1] * self.tint[1],
            rgb[2] * self.tint[2],
            a,
        ]
    }

    fn shadow(&mut self, x: f32, y: f32, width: f32, flat: f32, alpha: f32) {
        let w = width * Shadow::WIDTH;
        self.shadows.push(Instance {
            order: y,
            x: x + width * Shadow::RIGHT,
            y: y - width * Shadow::UP,
            w,
            h: w * flat,
            pivot: (CENTRE, CENTRE),
            spin: 0.0,
            color: [0.0, 0.0, 0.0, Shadow::DARK * alpha],
            custom: [self.disc.index as f32, 1.0, 1.0, NO_SWAY],
        });
    }

    /// A still sprite standing at (x, y); `size` is its longest side.
    pub fn still(&mut self, s: Still, x: f32, y: f32, size: f32, look: Look) {
        if look.alpha <= 0.0 {
            return;
        }
        let w = size * s.w * look.squeeze.0;
        if look.shadow {
            self.shadow(x, y, w, Shadow::FLAT, look.alpha);
        }
        self.sprites.push(Instance {
            order: look.order.unwrap_or(y),
            x,
            y,
            w,
            h: size * s.h * look.squeeze.1,
            pivot: (CENTRE, STAND),
            spin: 0.0,
            color: self.color([look.shade; 3], look.alpha),
            custom: [
                s.index as f32,
                if look.flip { -s.w } else { s.w },
                s.h,
                look.sway.unwrap_or(NO_SWAY),
            ],
        });
    }

    /// One frame of a walk (or a turning pose) with its feet at (x, y). `phase` counts loops.
    pub fn step(&mut self, strip: Loop, phase: f32, x: f32, y: f32, size: f32, look: Look) {
        if look.alpha <= 0.0 {
            return;
        }
        let side = size * strip.scale;
        let w = side * look.squeeze.0;
        let frame = (phase.rem_euclid(1.0) * strip.frames as f32) as u16 % strip.frames;
        let lean = (CENTRE - strip.foot_x) * w * if look.flip { -1.0 } else { 1.0 };
        self.sprites.push(Instance {
            order: look.order.unwrap_or(y),
            x: x + lean,
            y,
            w,
            h: side,
            pivot: (CENTRE, strip.foot_y),
            spin: 0.0,
            color: self.color([look.shade; 3], look.alpha),
            custom: [
                (WALK_BASE + strip.index + frame) as f32,
                if look.flip { -1.0 } else { 1.0 },
                1.0,
                NO_SWAY,
            ],
        });
    }

    /// The shadow under a walker, whose cell is wider than its body.
    pub fn walker_shadow(&mut self, x: f32, y: f32, width: f32, alpha: f32) {
        self.shadow(x, y, width, Shadow::FLAT, alpha);
    }

    /// The mark under a travelling party: a shadow in the party's own colour, wider and darker than a
    /// walker's, because it is the only thing that says whose they are.
    pub fn party_mark(&mut self, x: f32, y: f32, width: f32, rgb: [f32; 3], alpha: f32) {
        let w = width * PartyMark::WIDTH;
        self.shadows.push(Instance {
            order: y,
            x,
            y,
            w,
            h: w * PartyMark::FLAT,
            pivot: (CENTRE, CENTRE),
            spin: 0.0,
            color: self.color(rgb, PartyMark::OPACITY * alpha),
            custom: [self.disc.index as f32, 1.0, 1.0, NO_SWAY],
        });
    }

    /// A soft round puff: smoke, dust, the glow of a fire.
    pub fn puff(&mut self, x: f32, y: f32, size: f32, rgb: [f32; 3], alpha: f32, order: f32) {
        self.soft((x, y), (size, size), rgb, alpha, order);
    }

    /// The same, wide or tall: a streak of falling water, a glint, a wisp.
    pub fn soft(
        &mut self,
        (x, y): (f32, f32),
        (w, h): (f32, f32),
        rgb: [f32; 3],
        alpha: f32,
        order: f32,
    ) {
        self.sprites.push(Instance {
            order,
            x,
            y,
            w,
            h,
            pivot: (CENTRE, CENTRE),
            spin: 0.0,
            color: self.color(rgb, alpha),
            custom: [self.disc.index as f32, 1.0, 1.0, NO_SWAY],
        });
    }
}

/// A patch of ground, drawn flat under everything.
pub fn patch(index: u16, x: f32, y: f32, size: f32, spin: f32, color: Rgba) -> Instance {
    Instance {
        order: 0.0,
        x,
        y,
        w: size,
        h: size,
        pivot: (CENTRE, CENTRE),
        spin,
        color,
        custom: [index as f32, 1.0, 1.0, NO_SWAY],
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_sprite_stands_on_its_point() {
        let atlas = Atlas::bundled();
        let mut c = Canvas::new(&atlas);
        let s = atlas.still("oak");
        c.still(s, 2.0, 3.0, 0.5, Look::default());
        let mut out = Vec::new();
        c.sprites[0].write(0.0, &mut out);
        assert_eq!(out.len(), INSTANCE_FLOATS);
        let (w, h, ox, oy) = (out[0], out[5], out[3], out[7]);
        assert!((ox + w * 0.5 - 2.0).abs() < 1e-5, "centred on its point");
        assert!((oy + h * STAND - 3.0).abs() < 1e-5, "feet on its point");
        assert_eq!(c.shadows.len(), 1);
    }

    #[test]
    fn walking_backwards_through_a_loop_still_picks_a_real_frame() {
        let atlas = Atlas::bundled();
        let mut c = Canvas::new(&atlas);
        let strip = atlas.strip("deer");
        for phase in [-1.0, -0.01, 0.0, 0.999, 7.3] {
            c.step(strip, phase, 0.0, 0.0, 1.0, Look::default());
        }
        for i in &c.sprites {
            let cell = i.custom[0] as u16 - WALK_BASE;
            assert!((strip.index..strip.index + strip.frames).contains(&cell));
        }
    }
}
