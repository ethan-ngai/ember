---
name: Ember
description: A small, quiet, near-monochrome instrument. Brightness is a scale of fine ticks, with ember for the light that Ember itself holds.

colors:
  brand:
    primary:
      light: "#D4561E"
      dark: "#F07A45"
  neutral:
    background:
      light: "#F4F3F1"
      dark: "#111213"
    surface:
      light: "#FFFFFF"
      dark: "#1B1C1E"
    segment:
      light: "#D3D2D0"
      dark: "#636468"
    text:
      primary: the system's label color
      secondary: label at 70%
    tile: label at 7%, 12% under the pointer
    track: label at 10%
    hairline: label at 8%

typography:
  heading:
    fontFamily: San Francisco
    readout: { fontSize: "15px", fontWeight: 400 }
    panel: { fontSize: "13px", fontWeight: 400 }
    section: { fontSize: "13px", fontWeight: 600 }
  body: { fontSize: "13px", fontWeight: 400 }
  control: { fontSize: "12px", fontWeight: 500 }
  detail: { fontSize: "12px", fontWeight: 400 }
  caption: { fontSize: "11px", fontWeight: 400 }

rounded:
  key: "6px"
  plot: "10px"
  card: "14px"

spacing:
  tight: "8px"
  panel: "14px"
  card: "16px"
  page: "20px"
---

## Overview

This is the Mac app's design; its tokens are in `apps/macos/ember/UI/Theme.swift`. People use Ember in dark rooms, so the interface stays darker and calmer than what it controls. It shares the landing page's near-black, warm white and single accent.

## Colors

- **Ember** says that Ember is at work: the flame while dimming is on, the slider's chosen tick below the macOS minimum, the present light on a curve, a switch that is on, a shortcut being recorded.
- Selection is always neutral.
- Every fill is one flat color.

## Typography

The system font with its own spacing, at the sizes above. The level's name is regular weight. Its percentage, on macOS's own scale, follows a step smaller in the secondary colour.

## Layout & Spacing

The menu bar panel is 256 wide and two rows high: the level and four symbols, then the slider. Anything rarer goes into Settings or the right-click menu. Settings are cards on the ground, 18 apart, with rows of at least 40. The sidebar is the system's. A card's title sits above it and explanations below it, aligned with its text.

## Elevation & Depth

Cards differ from the ground by color alone. Only things that slide or get dragged have a shadow.

## Shapes & Corners

Containers are rounded rectangles; controls keep the system's shapes.

## Animation

Everything that answers the user moves, briefly, with one of the timings in `Theme.swift`:

- **`touch`**, 0.15 s: hovering, pressing, focus. Custom buttons shrink a little when pressed.
- **`level`**, 0.25 s: what an action leads to. Numbers roll, symbols morph, curves bend into the next one, rows and cards make room.
- **`follow`**: a point being dragged, close behind the pointer.

Apply them with `.motion(_:value:)`, never `.animation`, so that Reduce Motion turns them off. Small things `pop` in place; rows and text fade. Native controls keep the system's animations. Nothing moves by itself.

## Components

- **Slider:** a tick for every step, after the landing page's chart. The tick at the macOS minimum is taller, the chosen one tallest, and its neighbors rise with it.
- **Everything else is the system's own:** segmented pickers for one choice of a few, switches for choices that can be on together, pop-up menus where names are long, standard buttons for actions.
- **Panel buttons:** symbols whose circle appears under the pointer or while they are on.

## Rules

- Use a color from `Theme.swift`, and check it in light and dark.
- Give selection a neutral fill and keep ember for the meanings above.
- Keep copy to what the control does not already say.
- Use a symbol alone where a tooltip can explain it.
