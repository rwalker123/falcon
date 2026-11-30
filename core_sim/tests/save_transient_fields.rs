//! **A field derived on every pass is not in the save.** `LaborAllocation` is saved whole
//! (`BandRecord::labor`), so a derived field added to it WITHOUT `#[serde(skip)]` changes the payload
//! layout and breaks every existing save with no `SAVE_FORMAT_VERSION` bump (the `keep_build_sites`
//! regression). Each name here is recomputed by the managing pass before any staffing reads it.

use core_sim::LaborAllocation;

/// Fields the managing pass rewrites every pass and that must never ride the save.
const TRANSIENT_FIELDS: [&str; 1] = ["keep_build_sites"];

#[test]
fn a_field_the_managing_pass_derives_every_pass_is_not_in_the_save() {
    let encoded = serde_json::to_value(LaborAllocation::default()).expect("serializes");
    let keys = encoded.as_object().expect("a struct is an object");
    for field in TRANSIENT_FIELDS {
        assert!(
            !keys.contains_key(field),
            "`{field}` is derived each pass and must be `#[serde(skip)]`, or the save layout changes"
        );
    }
    // Liveness: the encoding does carry saved intent, so an empty object cannot pass.
    assert!(keys.contains_key("assignments"));
}
