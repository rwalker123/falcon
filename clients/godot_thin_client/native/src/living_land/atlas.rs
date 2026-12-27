//! The painted cells: where each sprite, walk frame and ground patch sits in the two textures.
//!
//! `atlas.json` is written beside the textures by `scripts/living_land/build_atlas.py` and compiled in,
//! so the art and this table change together or not at all.

use std::collections::HashMap;

use serde::Deserialize;

const ATLAS_JSON: &str = include_str!("../../../assets/living_land/atlas.json");

/// Walk cells are numbered after this in an instance's cell index, and the wonders' large cells after the
/// next, which is how the shader tells the three grids of the texture apart.
pub const WALK_BASE: u16 = 1024;
#[cfg(test)]
const WONDER_BASE: u16 = 2048;

/// One still sprite. `w` and `h` are the painted share of its square cell; the longer is close to 1.
#[derive(Clone, Copy, Debug, Deserialize, PartialEq)]
pub struct Still {
    #[serde(rename = "i")]
    pub index: u16,
    pub w: f32,
    pub h: f32,
}

/// A loop of walk frames, or a single turning pose (`frames == 1`).
#[derive(Clone, Copy, Debug, Deserialize, PartialEq)]
pub struct Loop {
    #[serde(rename = "i")]
    pub index: u16,
    #[serde(rename = "n")]
    pub frames: u16,
    /// Ground one loop covers, in sprite sizes. The frame shown comes from the distance walked, so a
    /// planted foot stays planted.
    pub stride: f32,
    /// Cell size in sprite sizes, and the standing point as a share of the cell.
    #[serde(rename = "k")]
    pub scale: f32,
    #[serde(rename = "ax")]
    pub foot_x: f32,
    #[serde(rename = "ay")]
    pub foot_y: f32,
}

#[derive(Deserialize)]
struct Raw {
    width: u32,
    height: u32,
    cell: u32,
    cols: u32,
    walk_top: u32,
    walk_cell: u32,
    walk_cols: u32,
    wonder_top: u32,
    wonder_cell: u32,
    wonder_cols: u32,
    patch_cols: u32,
    patch_rows: u32,
    sprites: HashMap<String, Still>,
    walks: HashMap<String, Loop>,
    turn_widths: HashMap<String, HashMap<String, f32>>,
    patches: HashMap<String, u16>,
}

/// The texture geometry the shaders need.
#[derive(Clone, Copy, Debug)]
pub struct Layout {
    pub width: u32,
    pub height: u32,
    pub cell: u32,
    pub cols: u32,
    pub walk_top: u32,
    pub walk_cell: u32,
    pub walk_cols: u32,
    pub wonder_top: u32,
    pub wonder_cell: u32,
    pub wonder_cols: u32,
    pub patch_cols: u32,
    pub patch_rows: u32,
}

/// Which way a walker faces. `Side` is drawn facing right and mirrored for left.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum View {
    Side,
    /// Half way round to facing you.
    Angled,
    Front,
    /// Walking towards you / away from you (carriers only).
    Toward,
    Away,
    /// Half way round to walking away.
    AngledAway,
}

impl View {
    const ALL: [(View, &'static str); 6] = [
        (View::Side, ""),
        (View::Angled, "Q"),
        (View::Front, "N"),
        (View::Toward, "F"),
        (View::Away, "B"),
        (View::AngledAway, "R"),
    ];
}

#[derive(Clone, Copy, Debug)]
pub struct Pose {
    pub strip: Loop,
    /// Drawn width in sprite sizes: a turn eases each pose to the width of the next.
    pub width: f32,
}

/// Everything one walker can be drawn as.
#[derive(Clone, Copy, Debug)]
pub struct Walker {
    views: [Option<Pose>; 6],
    pub stand: Option<Still>,
    /// Head down. Missing for the hen and cock, which only stand and walk.
    pub graze: Option<Still>,
}

impl Walker {
    pub fn pose(&self, view: View) -> Option<Pose> {
        self.views[view as usize]
    }

    /// Ground covered by one loop at this drawn size.
    pub fn stride(&self, size: f32) -> f32 {
        self.views[View::Side as usize].map_or(0.0, |p| p.strip.stride) * size
    }
}

pub struct Atlas {
    raw: Raw,
}

impl Atlas {
    /// The table that ships with the art.
    pub fn bundled() -> Self {
        Self {
            raw: serde_json::from_str(ATLAS_JSON).expect("assets/living_land/atlas.json"),
        }
    }

    pub fn layout(&self) -> Layout {
        let r = &self.raw;
        Layout {
            width: r.width,
            height: r.height,
            cell: r.cell,
            cols: r.cols,
            walk_top: r.walk_top,
            walk_cell: r.walk_cell,
            walk_cols: r.walk_cols,
            wonder_top: r.wonder_top,
            wonder_cell: r.wonder_cell,
            wonder_cols: r.wonder_cols,
            patch_cols: r.patch_cols,
            patch_rows: r.patch_rows,
        }
    }

    #[cfg(test)]
    pub fn has_still(&self, name: &str) -> bool {
        self.raw.sprites.contains_key(name)
    }

    /// Names are compiled in beside the table, so a missing one is a build mistake: the tests ask for
    /// every name the composer can.
    pub fn still(&self, name: &str) -> Still {
        *self
            .raw
            .sprites
            .get(name)
            .unwrap_or_else(|| panic!("no living-land sprite named {name}"))
    }

    pub fn strip(&self, name: &str) -> Loop {
        *self
            .raw
            .walks
            .get(name)
            .unwrap_or_else(|| panic!("no living-land walk named {name}"))
    }

    pub fn patch(&self, name: &str) -> u16 {
        *self
            .raw
            .patches
            .get(name)
            .unwrap_or_else(|| panic!("no living-land ground patch named {name}"))
    }

    pub fn walker(&self, name: &str) -> Walker {
        let widths = self.raw.turn_widths.get(name);
        let mut views = [None; 6];
        for (view, suffix) in View::ALL {
            let strip = self.raw.walks.get(&format!("{name}{suffix}"));
            let width = widths.and_then(|w| w.get(suffix));
            if let (Some(strip), Some(width)) = (strip, width) {
                views[view as usize] = Some(Pose {
                    strip: *strip,
                    width: *width,
                });
            }
        }
        Walker {
            views,
            stand: self.raw.sprites.get(name).copied(),
            graze: self.raw.sprites.get(&format!("{name}2")).copied(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_table_fits_the_texture() {
        let a = Atlas::bundled();
        let l = a.layout();
        let still_rows = l.walk_top / l.cell;
        assert_eq!(l.cols * l.cell, l.width);
        assert_eq!(l.walk_cols * l.walk_cell, l.width);
        assert_eq!(l.wonder_cols * l.wonder_cell, l.width);
        let wonder_rows = (l.height - l.wonder_top) / l.wonder_cell;
        for (name, s) in &a.raw.sprites {
            match s.index.checked_sub(WONDER_BASE) {
                Some(i) => assert!((i as u32) < l.wonder_cols * wonder_rows, "{name}"),
                None => assert!((s.index as u32) < l.cols * still_rows, "{name}"),
            }
            assert!(s.w <= 1.0 && s.h <= 1.0, "{name}");
        }
        let walk_rows = (l.wonder_top - l.walk_top) / l.walk_cell;
        for (name, w) in &a.raw.walks {
            assert!(WALK_BASE + w.index + w.frames <= WONDER_BASE, "{name}");
            assert!(
                (w.index + w.frames) as u32 <= l.walk_cols * walk_rows,
                "{name}"
            );
        }
        assert!(a.raw.sprites.len() < WALK_BASE as usize);
        for index in a.raw.patches.values() {
            assert!((*index as u32) < l.patch_cols * l.patch_rows);
        }
    }

    #[test]
    fn carriers_can_turn_every_way_they_walk() {
        let a = Atlas::bundled();
        for name in ["porter", "porterw"] {
            let w = a.walker(name);
            for v in [
                View::Side,
                View::Angled,
                View::Toward,
                View::Away,
                View::AngledAway,
            ] {
                assert!(w.pose(v).is_some(), "{name} {v:?}");
            }
            assert!(w.stride(1.0) > 0.0);
        }
    }
}
