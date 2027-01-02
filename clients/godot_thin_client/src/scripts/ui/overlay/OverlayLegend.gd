class_name OverlayLegend
extends RefCounted

## **The words a legend and its registry row share.** `MapView` builds the legends, `OverlayKey` draws
## them.

## The legend shapes a registry row can ask for: rows of swatches, or lines of fact.
const KIND_RAMP := &"ramp"
const KIND_FACTS := &"facts"

## A key's swatch is a flat colour unless its row asks for a hatch; the hatched one takes the map
## pass's own colour.
const SWATCH_KIND_SOLID := &"solid"
const SWATCH_KIND_HATCHED := &"hatched"

## Marks a channel whose values are a stand-in.
const STUB_MARKER := "stub data"
